using System;
using System.Collections;
using System.Collections.Generic;
using System.Linq;

namespace ShibaPeek {
    // Owned by the UI dispatcher. Each live snapshot is authoritative for its chat;
    // SQLite supplies other chats, missing titles, and successes missed between broadcasts.
    internal sealed class CodexStreamProjection {
        readonly Dictionary<Guid,StreamState> streams=new Dictionary<Guid,StreamState>();
        readonly Dictionary<Guid,bool> unreadBeforeSnapshot=new Dictionary<Guid,bool>();
        readonly HashSet<Guid> excluded=new HashSet<Guid>();
        readonly Func<long> now;
        readonly long since;

        internal CodexStreamProjection() : this(()=>DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()) { }
        internal CodexStreamProjection(Func<long> now) { this.now=now;since=now(); }
        internal bool IsExcluded(Guid id) { return excluded.Contains(id); }
        internal void Reset() { streams.Clear();unreadBeforeSnapshot.Clear();excluded.Clear(); }

        static object Get(object obj, string key) {
            var map=obj as IDictionary<string,object>;
            object value;
            return map!=null && map.TryGetValue(key,out value) ? value : null;
        }
        static string Text(object obj, string key) { return Get(obj,key) as string; }
        static IEnumerable<object> Items(object array) {
            var list=array as IList;
            return list==null ? Enumerable.Empty<object>() : list.Cast<object>();
        }
        static bool Remote(object map) { string host=Text(map,"hostId");return host!=null && host!="local"; }
        static bool Agent(object map) {
            var source=Get(map,"source");
            var sourceMap=source as IDictionary<string,object>;
            return Equals(Get(map,"isSubagent"),true) || Equals(Get(map,"isSubAgent"),true) ||
                !String.IsNullOrEmpty(Text(map,"agentPath") ?? Text(map,"agent_path")) ||
                !String.IsNullOrEmpty(Text(map,"attachedThreadParentId") ?? Text(map,"attached_thread_parent_id") ?? Text(map,"parentThreadId")) ||
                String.Equals(source as string,"subagent",StringComparison.OrdinalIgnoreCase) ||
                (sourceMap!=null && (sourceMap.ContainsKey("subAgent") || sourceMap.ContainsKey("subagent")));
        }
        void Exclude(Guid id) { streams.Remove(id);unreadBeforeSnapshot.Remove(id);excluded.Add(id); }

        // False asks the transport to reconnect and obtain fresh revision bases.
        internal bool Apply(string method, IDictionary<string,object> parameters) {
            Guid id;
            if (Remote(parameters) || !Guid.TryParse(Text(parameters,"conversationId"),out id) || id==Guid.Empty) return true;
            if (Agent(parameters)) { Exclude(id);return true; }
            if (method=="thread-archived") { Exclude(id);return true; }
            if (method=="thread-unarchived") { excluded.Remove(id);return true; }
            if (excluded.Contains(id)) return true;
            StreamState stream;
            streams.TryGetValue(id,out stream);
            if (method=="thread-read-state-changed") {
                var flag=Get(parameters,"hasUnreadTurn");
                if (!(flag is bool)) return true;
                if (stream==null) unreadBeforeSnapshot[id]=(bool)flag;
                else {
                    var copy=new Dictionary<string,object>(stream.Raw);
                    copy["hasUnreadTurn"]=flag;
                    stream.Update(copy,stream.Revision,since,now());
                }
                return true;
            }
            if (method!="thread-stream-state-changed") return true;
            var change=Get(parameters,"change");
            long revision;
            if (!CodexPatch.Integer(Get(change,"revision"),out revision) || revision<0 || (stream!=null && revision<=stream.Revision)) return true;
            IDictionary<string,object> state;
            switch(Text(change,"type")) {
                case "snapshot":
                    state=Get(change,"conversationState") as IDictionary<string,object>;
                    if (state==null) return false;
                    break;
                case "patches":
                    if (stream==null) return false;
                    object rawBase=Get(change,"baseRevision");long basis;
                    if (rawBase==null ? revision-stream.Revision!=1 : !CodexPatch.Integer(rawBase,out basis) || basis!=stream.Revision) return false;
                    var patches=Get(change,"patches") as IList;
                    if (patches==null) return false;
                    object root=stream.Raw;
                    foreach (var patch in patches) {
                        if (!CodexPatch.Apply(root,patch as IDictionary<string,object>,out root)) return false;
                    }
                    state=root as IDictionary<string,object>;
                    if (state==null) return false;
                    break;
                default: return true;
            }
            if (Remote(state) || Agent(state) || Agent(Get(state,"thread"))) { Exclude(id);return true; }
            bool unread;
            if (unreadBeforeSnapshot.TryGetValue(id,out unread)) {
                state=new Dictionary<string,object>(state) { ["hasUnreadTurn"]=unread };
                unreadBeforeSnapshot.Remove(id);
            }
            if (stream==null) streams[id]=stream=new StreamState();
            stream.Update(state,revision,since,now());
            return true;
        }

        // Call only while the desktop IPC connection is established. The caller uses
        // disk directly after disconnect so an old active flag can never mask fallback.
        internal Activity Merge(Activity disk) {
            var result=new Activity { Connected=true };
            var rows=new Dictionary<Guid,Entry>();
            if (disk!=null) {
                foreach (var entry in disk.Entries) if (!IsExcluded(entry.Id)) rows[entry.Id]=entry;
                foreach (var sample in disk.CompletionSamples) if (!IsExcluded(sample.Key)) result.CompletionSamples[sample.Key]=sample.Value;
            }
            foreach (var pair in streams) {
                var id=pair.Key;var stream=pair.Value;
                Entry local;rows.TryGetValue(id,out local);
                CompletionSample native;result.CompletionSamples.TryGetValue(id,out native);
                string title=Activity.Title(stream.Title,local==null ? null : local.Title);
                if (title.Length==0 && native!=null) title=native.Title;
                var completion=stream.Completion(native,title);
                if (completion==null) result.CompletionSamples.Remove(id);
                else result.CompletionSamples[id]=completion;
                if (stream.Current.HasValue) rows[id]=new Entry { Id=id,Title=title,State=stream.Current.Value };
                else rows.Remove(id);
            }
            result.Entries=rows.Values.OrderBy(e=>e.State).ThenByDescending(e=>streams.ContainsKey(e.Id)?streams[e.Id].LatestTime:0).ToList();
            return result;
        }

        sealed class Turn {
            internal string Id, Status;
            internal long Start, End;
            internal long Order { get { return Start>0 ? Start : End; } }
        }
        sealed class StreamState {
            internal long Revision, LatestTime;
            internal IDictionary<string,object> Raw;
            internal string Title;
            internal State? Current;
            readonly Dictionary<string,Turn> turns=new Dictionary<string,Turn>(StringComparer.Ordinal);
            readonly HashSet<string> observedRunning=new HashSet<string>(StringComparer.Ordinal);
            readonly Dictionary<string,Turn> successes=new Dictionary<string,Turn>(StringComparer.Ordinal);
            Turn latest, success;
            bool unread;

            static long Millis(object obj, string key) {
                long n;return CodexPatch.Integer(Get(obj,key),out n) && n>0 ? n : 0;
            }
            static bool Approval(object request) {
                string name=Text(request,"method");
                return name=="execCommandApproval" || name=="applyPatchApproval" ||
                    (name!=null && name.EndsWith("/requestApproval",StringComparison.Ordinal));
            }
            static Turn Newer(Turn a, Turn b) {
                if (a==null || b.Order>a.Order || (a.Order==b.Order && String.CompareOrdinal(b.Id,a.Id)>0)) return b;
                return a;
            }
            internal void Update(IDictionary<string,object> state, long revision, long since, long now) {
                Raw=state;Revision=revision;
                Title=Activity.Title(Text(state,"name"),Text(state,"title"));
                unread=Equals(Get(state,"hasUnreadTurn"),true);
                turns.Clear();latest=null;
                var entities=Get(Get(Get(state,"turnHistory"),"history"),"entitiesByKey") as IDictionary<string,object>;
                if (entities!=null) foreach (var entity in entities) {
                    var row=entity.Value;
                    string id=Text(row,"turnId") ?? Text(row,"id") ?? entity.Key;
                    string status=Text(row,"status");
                    if (String.IsNullOrEmpty(id) || status==null) continue;
                    var turn=new Turn { Id=id, Status=status, Start=Millis(row,"turnStartedAtMs"), End=Millis(row,"turnCompletedAtMs") };
                    if (turn.End==0) turn.End=Millis(row,"completedAtMs");
                    if (turn.End==0) turn.End=Millis(row,"turnEndedAtMs");
                    turns[id]=turn;latest=Newer(latest,turn);
                }
                LatestTime=latest!=null ? latest.Order : Millis(state,"updatedAt");
                var runtime=Get(state,"threadRuntimeStatus");
                bool active=Text(runtime,"type")=="active";
                var flags=active ? Items(Get(runtime,"activeFlags")) : Enumerable.Empty<object>();
                var requests=Items(Get(state,"requests")).OfType<IDictionary<string,object>>();
                if (flags.Contains("waitingOnApproval") || requests.Any(Approval)) Current=State.Approval;
                else if (flags.Contains("waitingOnUserInput") || requests.Any()) Current=State.Reply;
                else if (active || turns.Values.Any(t=>t.Status=="inProgress")) Current=State.Running;
                else if (!unread) Current=null;
                else if (latest==null || latest.Status=="completed") Current=State.Done;
                else if (latest.Status=="failed" || latest.Status=="interrupted" || latest.Status=="canceled" || latest.Status=="cancelled") Current=State.Review;
                else Current=null;

                foreach (var turn in turns.Values) {
                    if (turn.Status=="inProgress") { observedRunning.Add(turn.Id);successes.Remove(turn.Id);continue; }
                    if (turn.Status!="completed") { observedRunning.Remove(turn.Id);successes.Remove(turn.Id);continue; }
                    if (turn==latest && Waiting) { successes.Remove(turn.Id);continue; }
                    bool observed=observedRunning.Remove(turn.Id);
                    Turn prior;successes.TryGetValue(turn.Id,out prior);
                    long end=turn.End>0 ? turn.End : prior!=null && prior.End>0 ? prior.End : observed ? now : 0;
                    if (prior!=null || observed || (turn==latest && Current==State.Done) || Math.Max(end,turn.Start)>=since) {
                        successes[turn.Id]=new Turn { Id=turn.Id, Start=turn.Start, End=end };
                    }
                }
                success=null;
                foreach (var turn in successes.Values) success=Newer(success,turn);
            }
            bool Waiting { get { return Current==State.Approval || Current==State.Reply; } }

            internal CompletionSample Completion(CompletionSample disk, string title) {
                var native=disk==null ? null : disk.Turn;
                Turn matching;
                if (native!=null && native.Id!=null && turns.TryGetValue(native.Id,out matching) &&
                    (matching.Status!="completed" || (matching==latest && Waiting))) native=null;
                var chosen=native;
                bool unreadResult=native!=null && disk.CurrentUnread;
                bool question=native!=null && disk.AwaitingAnswer;
                if (native!=null && latest!=null && latest.Id==native.Id) unreadResult=Current==State.Done;
                if (success!=null) {
                    bool same=native!=null && native.Id==success.Id;
                    long end=success.End>0 ? success.End : success.Start;
                    // A matching SQLite ordinal preserves ordering across stream/disk handovers.
                    bool latestUnread=Current==State.Done && latest!=null && latest.Id==success.Id;
                    if (native==null || same || end>=native.EndedMs || (end==0 && latestUnread)) {
                        chosen=new CompletionTurn { Id=success.Id, Ordinal=same ? native.Ordinal : -1,
                            EndedMs=end>0 ? end : same ? native.EndedMs : 0 };
                        unreadResult=latestUnread;
                        question=same && disk.AwaitingAnswer;
                    }
                }
                // Legacy broadcasts carry only an unread bit. Prefer the actual turn when
                // available and never invent a timestamp or a turn ID for an unread receipt.
                if (latest==null && Raw.ContainsKey("hasUnreadTurn")) {
                    unreadResult=Current==State.Done;
                    if (unreadResult && chosen==null) chosen=new CompletionTurn { Ordinal=-1 };
                }
                return chosen==null ? null : new CompletionSample { Title=title, Turn=chosen, CurrentUnread=unreadResult, AwaitingAnswer=question };
            }
        }
    }
}
