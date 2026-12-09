using System;
using System.Linq;

namespace ShibaPeek {
    internal static class RemoteActivityChecks {
        static void Check(bool ok, string detail) { if (!ok) throw new InvalidOperationException(detail); }
        static Entry Approval(Guid id, string host, string title) {
            return new Entry { Id=id, HostId=host, Title=title, State=State.Approval };
        }
        internal static void Verify() {
            var id=Guid.NewGuid();var second=Guid.NewGuid();
            const string box="remote-ssh-discovered:devbox", lab="remote-ssh-discovered:lab";
            var local=new Activity { Connected=true };
            local.Entries.Add(new Entry {Id=id,Title="Local running",State=State.Running});
            var a=Approval(id,box,"Approve on Dev Box");
            var b=Approval(id,lab,"Approve in lab");
            var c=Approval(second,lab,"Second lab task");
            var merged=local.WithRemoteApprovals(new[]{a,b,c},true);
            Check(merged.Connected && merged.Entries.Count==4 && merged.Attention==3,"Same conversation ID may be visible on local and two SSH hosts");
            Check(local.Entries.Count==1 && merged.Entries.Single(e=>e.Title=="Local running").State==State.Running,"Remote merge preserves local source");
            var remaining=local.WithRemoteApprovals(new[]{b},true);
            Check(remaining.Attention==1 && remaining.Entries.Count==2 && remaining.Entries.Any(e=>e.Id==id && e.State==State.Running) &&
                remaining.Entries.Any(e=>e.HostId==lab && e.Id==id),"Removing one host and one task leaves the same local ID and other host");
            Check(!new Activity().WithRemoteApprovals(new Entry[0],false).Connected && new Activity().WithRemoteApprovals(new Entry[0],true).Connected &&
                local.WithRemoteApprovals(new Entry[0],false).Connected,"Empty successful SSH snapshot and local connection are independently connected");

            var turn=new CompletionTurn {Id="finished-local-turn",Ordinal=3,EndedMs=1000};
            local.CompletionSamples[id]=new CompletionSample {Title="Local result",Turn=turn,CurrentUnread=true};
            var ledger=CompletionLedger.Restore(null);
            var combined=local.WithRemoteApprovals(new[]{a,b,c},true);
            ledger.Observe(combined,2000);
            var visible=ledger.Display(combined);
            var done=visible.Entries.Single(e=>e.State==State.Done);
            Check(done.Id==id && visible.Attention==3 && ledger.PendingCount==1,"Remote approvals coexist with the local completion in the task list");
            var otherReceipt=new Entry {Id=id,HostId=box,Title="Remote",State=State.Done,Completion=turn};
            Check(!ledger.Acknowledge(new[]{otherReceipt}) && ledger.PendingCount==1,"A remote row with the same turn identity cannot acknowledge the local receipt");
            Check(ledger.Acknowledge(new[]{done}) && ledger.PendingCount==0,"Seeing the local completion acknowledges just its receipt");
            var visit=CompletionLedger.ForOpenCard(ledger.Display(combined),new[]{done});
            Check(visit.Attention==3 && visit.Entries.Count==4 && visit.Entries.Any(e=>e.Id==id && e.State==State.Done),
                "A retained completion in the open card cannot replace either remote approval");
            Check(TaskSource.Codex.SessionLink(id,box)=="codex://threads/"+id.ToString("D")+"?hostId=remote-ssh-discovered%3Adevbox",
                "Remote activity row opens its specific Codex host");
            Check(TaskSource.Codex.SessionLink(id,"remote-ssh-discovered:lab-2.dev")=="codex://threads/"+id.ToString("D")+"?hostId=remote-ssh-discovered%3Alab-2.dev" &&
                TaskSource.Codex.SessionLink(id)=="codex://threads/"+id.ToString("D"),"Qualified SSH alias and local deep link");
            Console.WriteLine("Passed host-scoped remote approvals, connection status, receipt isolation and Codex session routes.");
        }
    }
}
