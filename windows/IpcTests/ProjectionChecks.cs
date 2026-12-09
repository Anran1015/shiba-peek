using System;
using System.Collections;
using System.Collections.Generic;
using System.Linq;

namespace ShibaPeek {
    internal static class ProjectionChecks {
        static readonly Guid id=Guid.Parse("00000000-0000-0000-0000-000000000001");
        const string Stream="thread-stream-state-changed", Read="thread-read-state-changed";
        static Dictionary<string,object> Map(params object[] pairs) {
            var map=new Dictionary<string,object>();
            for(int i=0;i<pairs.Length;i+=2) map[(string)pairs[i]]=pairs[i+1];
            return map;
        }
        static Dictionary<string,object> Event(object change) { return Map("conversationId",id.ToString(),"change",change,"hostId","local"); }
        static bool Snap(CodexStreamProjection p, int rev, object state) {
            return p.Apply(Stream,Event(Map("type","snapshot","revision",rev,"conversationState",state)));
        }
        static Dictionary<string,object> Patch(string op, object[] path, object value=null) { return Map("op",op,"path",path,"value",value); }
        static bool Batch(CodexStreamProjection p, int rev, int basis, params object[] patches) {
            return p.Apply(Stream,Event(Map("type","patches","revision",rev,"baseRevision",basis,"patches",patches)));
        }
        static Dictionary<string,object> Flag(bool unread) { return Map("conversationId",id.ToString(),"hasUnreadTurn",unread); }
        static Dictionary<string,object> Turn(string status, long start, long end=0) {
            return Map("status",status,"turnStartedAtMs",start,"turnCompletedAtMs",end);
        }
        static Dictionary<string,object> Snapshot(object turns, bool unread=false, params string[] flags) {
            return Map("title","Fallback title","name","  Live title  ","requests",new object[0],"hasUnreadTurn",unread,
                "threadRuntimeStatus",Map("type",flags.Length==0?"idle":"active","activeFlags",flags),
                "turnHistory",Map("history",Map("entitiesByKey",turns)));
        }
        static void Check(bool success, string detail) { if (!success) throw new InvalidOperationException(detail); }
        static State? Visible(CodexStreamProjection p) {
            var row=p.Merge(null).Entries.SingleOrDefault();return row==null ? (State?)null : row.State;
        }
        internal static void Verify() {
            PatchesAndRevisions();ReadAndScope();MergeAndReceipts();
            Console.WriteLine("Passed local snapshots, atomic patches, unread state, archive, disk supplementation and receipt deduplication.");
        }

        static void PatchesAndRevisions() {
            var p=new CodexStreamProjection(()=>1000);
            Check(!Batch(p,2,1),"Patch requires a baseline");
            var raw=Snapshot(Map("a",Turn("inProgress",500)));
            Check(Snap(p,4,raw) && Visible(p)==State.Running,"Turn snapshot without runtime flag");
            var ask=Map("method","mcpServer/elicitation/request");
            Check(Batch(p,5,4,Patch("add",new object[]{"requests","-"},ask)) && Visible(p)==State.Reply,"Array append feeds live reply");
            Check(((IList)raw["requests"]).Count==0,"Applying a patch does not mutate the source snapshot");
            Check(Batch(p,6,5,Patch("add",new object[]{"requests",0},Map("method","item/fileChange/requestApproval"))) &&
                Visible(p)==State.Approval,"Approval outranks simultaneous reply");
            Check(!Batch(p,7,6,Patch("remove",new object[]{"requests",0}),Patch("remove",new object[]{"requests",10})) &&
                Visible(p)==State.Approval,"A failed batch leaves all earlier operations unapplied");
            Check(!Batch(p,9,7),"Wrong explicit base requires resync");
            Check(!p.Apply(Stream,Event(Map("type","patches","revision",10,"patches",new object[0]))),"Gap without a base requires resync");
            Check(Batch(p,7,6,Patch("replace",new object[]{"requests",0,"method"},"question")) && Visible(p)==State.Reply,"Retry from last valid base");
            Check(Snap(p,4,Map()) && Visible(p)==State.Reply,"Ignore stale snapshot");
            var value=Map("nested",true);
            Check(Batch(p,8,7,Patch("add",new object[]{"new","array",0},value),Patch("replace",new object[]{"new","array",0L,"nested"},null)),"Missing add containers and explicit JSON null");
            Check(Batch(p,9,8,Patch("replace",new object[0],Map("threadRuntimeStatus",Map("type","idle")))) && Visible(p)==null,"Root replacement");
            Check(!Batch(p,10,9,Map("op","remove","path",new object[0])) && Visible(p)==null,"Non-object final root resyncs");
            p.Reset();Check(!Batch(p,10,9),"Reconnect invalidates old revision bases");
        }

        static void ReadAndScope() {
            var p=new CodexStreamProjection(()=>2000);
            Check(p.Apply(Read,Flag(true)) && Visible(p)==null,"Unread can arrive before first snapshot");
            Snap(p,1,Snapshot(Map("old",Turn("failed",20))));Check(Visible(p)==State.Review,"Unread failure is review, never a successful completion");
            p.Apply(Read,Flag(false));Check(Visible(p)==null,"Read clears the failure flag");
            Snap(p,2,Snapshot(Map(),false,"waitingOnUserInput"));Check(Visible(p)==State.Reply,"Runtime input flag");
            Snap(p,3,Snapshot(Map(),false,"waitingOnApproval","waitingOnUserInput"));Check(Visible(p)==State.Approval,"Runtime approval flag wins");
            var remote=Event(Map("type","snapshot","revision",44,"conversationState",Map()));remote["hostId"]="remote-machine";
            p.Apply(Stream,remote);Check(Visible(p)==State.Approval,"Remote snapshot cannot replace local chat");
            var arch=Map("conversationId",id.ToString(),"hostId","local");
            var disk=new Activity();disk.Entries.Add(new Entry{Id=id,State=State.Running});
            p.Apply("thread-archived",arch);Check(p.IsExcluded(id) && !p.Merge(disk).Entries.Any(),"Archive suppresses stale SQLite rows");
            Check(Batch(p,5,4),"Late patch to archived chat cannot cause reconnect loops");
            p.Apply("thread-unarchived",arch);Check(!p.IsExcluded(id),"Unarchived local chat can be followed again");
            var agent=Snapshot(Map(),false,"waitingOnApproval");agent["source"]=Map("subAgent",Map("thread_spawn",Map()));
            Snap(p,1,agent);Check(p.IsExcluded(id) && !p.Merge(disk).Entries.Any(),"Native subagent source is excluded");
            p.Reset();Check(!p.IsExcluded(id) && p.Merge(disk).Entries.Count==1,"Reset removes prior session exclusions");
            var legacy=Map("hasUnreadTurn",true);Snap(p,1,legacy);Check(Visible(p)==State.Done,"Legacy unread status");
            var ledger=CompletionLedger.Restore(null);
            var bare=p.Merge(null);ledger.Observe(bare,3000);
            var shown=ledger.Display(bare).Entries.Single();
            Check(shown.Completion.Id==null && shown.Completion.EndedMs==0 && ledger.Acknowledge(new[]{shown}),"Acknowledge bare unread without manufacturing turn identity or time");
            ledger=CompletionLedger.Restore(ledger.Serialize());ledger.Observe(p.Merge(null),4000);
            Check(ledger.PendingCount==0,"Bare unread stays dismissed after restart");
            p.Apply(Read,Flag(false));Check(Visible(p)==null,"Legacy read removes transient done row");
            Snap(p,2,Snapshot(Map("real-turn",Map("status","completed")),true));ledger.Observe(p.Merge(null),5000);
            Check(ledger.PendingCount==1,"Next identified turn notifies even without timing metadata");
        }

        static void MergeAndReceipts() {
            long clock=10000;
            var p=new CodexStreamProjection(()=>clock);
            var disk=new Activity{Connected=true};
            var other=Guid.NewGuid();
            disk.Entries.Add(new Entry{Id=other,Title="Disk only",State=State.Approval});
            disk.Entries.Add(new Entry{Id=id,Title="Disk title",State=State.Reply});
            var earlier=Turn("completed",1000,2000);
            Snap(p,1,Snapshot(Map("old",earlier,"t1",Turn("inProgress",7000))));
            var first=p.Merge(disk);
            Check(first.Entries.Count==2 && first.Entries[0].Id==other && first.Entries[1].State==State.Running &&
                first.Entries[1].Title=="Live title" && !first.CompletionSamples.ContainsKey(id),"Disk fills missing chat, live wins conflicts, old read history is silent");
            var ledger=CompletionLedger.Restore(null);ledger.Observe(first,clock);
            clock=14000;
            Snap(p,2,Snapshot(Map("old",earlier,"t1",Turn("completed",7000),"t2",Turn("inProgress",13000))));
            var merged=p.Merge(disk);var sample=merged.CompletionSamples[id];
            Check(sample.Turn.Id=="t1" && sample.Turn.EndedMs==clock && !sample.CurrentUnread && merged.Entries.Single(e=>e.Id==id).State==State.Running,
                "Observed completion survives a new running turn and omitted end time");
            ledger.Observe(merged,clock);var done=ledger.Display(merged).Entries.Single(e=>e.Id==id);
            Check(done.State==State.Done && ledger.Acknowledge(new[]{done}),"Observed completion is actionable once");
            disk.CompletionSamples[id]=new CompletionSample { Title="Disk title",Turn=new CompletionTurn{Id="t1",Ordinal=17,EndedMs=13900} };
            var repeat=p.Merge(disk);ledger.Observe(repeat,clock);
            Check(ledger.PendingCount==0 && repeat.CompletionSamples[id].Turn.Ordinal==17,"Matching disk turn enriches ordinal without duplicate reminders");
            disk.CompletionSamples[id]=new CompletionSample { Title="Wrong early sample",CurrentUnread=true,Turn=new CompletionTurn{Id="t2",Ordinal=18,EndedMs=15000} };
            Snap(p,3,Snapshot(Map("t2",Turn("completed",13000,15000)),true,"waitingOnUserInput"));
            var waiting=p.Merge(disk);
            Check(waiting.Entries.Single(e=>e.Id==id).State==State.Reply && waiting.CompletionSamples[id].Turn.Id=="t1","Live question suppresses premature disk completion for its turn");
            Snap(p,4,Snapshot(Map("t2",Turn("completed",13000,15000)),true));
            var newer=p.Merge(disk);ledger.Observe(newer,16000);
            Check(newer.CompletionSamples[id].CurrentUnread && newer.CompletionSamples[id].Turn.Id=="t2" && ledger.PendingCount==1,"New unread completion survives coalescing");
            p.Apply(Read,Flag(false));Check(!p.Merge(disk).CompletionSamples[id].CurrentUnread,"Live read outranks stale same-turn SQLite unread");
            var compact=Map("threadRuntimeStatus",Map("type","idle"));Snap(p,5,compact);
            var recovered=p.Merge(disk);Check(recovered.CompletionSamples[id].Turn.Id=="t2","Compact snapshots preserve a real completion");
            var nativeOnlyId=Guid.NewGuid();disk.CompletionSamples[nativeOnlyId]=new CompletionSample { Turn=new CompletionTurn{Id="disk-only",Ordinal=3,EndedMs=17000} };
            Check(p.Merge(disk).CompletionSamples.ContainsKey(nativeOnlyId),"Recover a success omitted by the stream");
        }
    }
}
