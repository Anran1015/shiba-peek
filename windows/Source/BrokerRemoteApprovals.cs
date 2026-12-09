using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;

namespace ShibaPeek {
    // Dispatcher-owned. A broker notification describes one chat, never the entire host.
    internal sealed class BrokerRemoteApprovals {
        internal const long LeaseMilliseconds=120000;
        sealed class Chat { internal long Revision, LastUpdate; internal IDictionary<string,object> Status; internal bool Archived; }
        readonly Dictionary<string,Dictionary<Guid,Chat>> hosts = new Dictionary<string,Dictionary<Guid,Chat>>(StringComparer.Ordinal);
        readonly Func<long> now;
        internal BrokerRemoteApprovals() { var clock=Stopwatch.StartNew();now=()=>clock.ElapsedMilliseconds; }
        internal BrokerRemoteApprovals(Func<long> elapsedMilliseconds) { now=elapsedMilliseconds; }
        enum Field { Ignore, State, Thread, Runtime, Flags, Requests, Request, Source, Presence, Scalar }

        static Field Child(Field parent, object key) {
            var name=key as string;
            if (parent==Field.Flags || parent==Field.Requests) {
                long index;
                if (name!="-" && (!CodexPatch.Integer(key,out index) || index<0)) return Field.Ignore;
                return parent==Field.Flags ? Field.Scalar : Field.Request;
            }
            if (parent==Field.State || parent==Field.Thread) {
                switch(name) {
                    case "source": return Field.Source;
                    case "isSubagent": case "isSubAgent": case "agentPath": case "agent_path":
                    case "attachedThreadParentId": case "attached_thread_parent_id": case "parentThreadId": return Field.Scalar;
                }
            }
            switch(parent) {
                case Field.State:
                    switch(name) {
                        case "hostId": case "name": case "title": return Field.Scalar;
                        case "threadRuntimeStatus": return Field.Runtime;
                        case "requests": return Field.Requests;
                        case "thread": return Field.Thread;
                    }
                    break;
                case Field.Runtime: return name=="activeFlags" ? Field.Flags : name=="type" ? Field.Scalar : Field.Ignore;
                case Field.Request: return name=="method" ? Field.Scalar : Field.Ignore;
                case Field.Source: return name=="subAgent" || name=="subagent" ? Field.Presence : Field.Ignore;
            }
            return Field.Ignore;
        }

        // Drop chat text, tool arguments and turn history before retaining any state between messages.
        static object SelectFields(Field field, object value) {
            if(field==Field.Presence) return true;
            var map=value as IDictionary<string,object>;
            if(map!=null) {
                if(field==Field.Scalar) return null;
                var result=new Dictionary<string,object>(StringComparer.Ordinal);
                foreach(var pair in map) {
                    var child=Child(field,pair.Key);
                    if(child!=Field.Ignore) result[pair.Key]=SelectFields(child,pair.Value);
                }
                return result;
            }
            var items=value as IList;
            if(items!=null && (field==Field.Flags || field==Field.Requests)) {
                var result=new object[items.Count];
                for(int i=0;i<items.Count;i++) result[i]=SelectFields(Child(field,i),items[i]);
                return result;
            }
            if(field==Field.Scalar || field==Field.Source) return value is string || value is bool ? value : null;
            return null;
        }
        static object Value(object obj,string key) {
            var fields=obj as IDictionary<string,object>;object value;
            return fields!=null && fields.TryGetValue(key,out value) ? value : null;
        }
        static bool Agent(object state) {
            var source=Value(state,"source");
            var sourceFields=source as IDictionary<string,object>;
            return Equals(Value(state,"isSubagent"),true) || Equals(Value(state,"isSubAgent"),true) ||
                string.Equals(source as string,"subagent",StringComparison.OrdinalIgnoreCase) ||
                (sourceFields!=null && (sourceFields.ContainsKey("subAgent") || sourceFields.ContainsKey("subagent"))) ||
                new[]{"agentPath","agent_path","attachedThreadParentId","attached_thread_parent_id","parentThreadId"}
                    .Any(k=>!String.IsNullOrEmpty(Value(state,k) as string));
        }
        static bool Pending(object state) {
            if(state==null || Agent(state) || Agent(Value(state,"thread"))) return false;
            var runtime=Value(state,"threadRuntimeStatus");var flags=Value(runtime,"activeFlags") as IList;
            if(Equals(Value(runtime,"type"),"active") && flags!=null && flags.Contains("waitingOnApproval")) return true;
            var requests=Value(state,"requests") as IList;
            if(requests!=null) foreach(var request in requests) {
                var method=Value(request,"method") as string;
                if(method=="execCommandApproval" || method=="applyPatchApproval" || (method!=null && method.EndsWith("/requestApproval",StringComparison.Ordinal))) return true;
            }
            return false;
        }
        static IDictionary<string,object> Update(Chat chat,object change,long revision) {
            if(Equals(Value(change,"type"),"snapshot")) return SelectFields(Field.State,Value(change,"conversationState")) as IDictionary<string,object>;
            object basis=Value(change,"baseRevision");long number;
            if(!Equals(Value(change,"type"),"patches") || chat.Status==null || (basis==null ? revision-chat.Revision!=1 : !CodexPatch.Integer(basis,out number) || number!=chat.Revision)) return null;
            var patches=Value(change,"patches") as IList;if(patches==null) return null;
            object root=chat.Status;
            foreach(var patch in patches) {
                var path=Value(patch,"path") as IList;
                if(path==null || path.Count>128) return null;
                var field=Field.State;
                foreach(var key in path) { field=Child(field,key);if(field==Field.Ignore) break; }
                if(field==Field.Ignore) continue;
                var edit=new Dictionary<string,object>{{"path",path},{"op",Value(patch,"op")}};
                var fields=patch as IDictionary<string,object>;object value;
                if(fields!=null && fields.TryGetValue("value",out value)) edit["value"]=SelectFields(field,value);
                if(!CodexPatch.Apply(root,edit,out root)) return null;
            }
            return root as IDictionary<string,object>;
        }
        internal void Apply(string method, IDictionary<string,object> parameters) {
            if(method!="thread-stream-state-changed" && method!="thread-archived" && method!="thread-unarchived") return;
            Guid id;string host=Value(parameters,"hostId") as string;
            if(String.IsNullOrEmpty(host) || !Guid.TryParse(Value(parameters,"conversationId") as string,out id) || TaskSource.Codex.SessionLink(id,host)==null) return;
            Dictionary<Guid,Chat> chats;
            if(!hosts.TryGetValue(host,out chats)) hosts[host]=chats=new Dictionary<Guid,Chat>();
            Chat chat;
            long time=now();
            if(!chats.TryGetValue(id,out chat) || Expired(chat,time)) chats[id]=chat=new Chat{Revision=-1, LastUpdate=time};
            if(method=="thread-archived" || Agent(parameters)) {chat.Archived=true;chat.Status=null;return;}
            if(method=="thread-unarchived") {if(chat.Archived) chats.Remove(id);return;}
            if(method!="thread-stream-state-changed" || chat.Archived) return;
            var change=Value(parameters,"change");long revision;
            if(!CodexPatch.Integer(Value(change,"revision"),out revision) || revision<0 || revision<chat.Revision || (revision==chat.Revision && chat.Status!=null)) return;
            var status=Update(chat,change,revision);
            string inner=Value(status,"hostId") as string;
            chat.Status=inner==null || inner==host ? status : null;
            chat.Revision=revision;
            chat.LastUpdate=time;
        }
        static bool Expired(Chat chat,long time) { return !chat.Archived && time-chat.LastUpdate>=LeaseMilliseconds; }
        internal IReadOnlyList<Entry> Rows() {
            var result=new List<Entry>();
            long time=now();
            foreach(var host in hosts) {
                // Expiry means the state is unknown, not approved. A new complete snapshot can re-establish it.
                foreach(var id in host.Value.Where(pair=>Expired(pair.Value,time)).Select(pair=>pair.Key).ToArray()) host.Value.Remove(id);
                foreach(var pair in host.Value) {
                    var state=pair.Value.Status;
                    if(Pending(state)) result.Add(new Entry{Id=pair.Key,HostId=host.Key,State=State.Approval,
                        Title=Activity.Title(Value(state,"name") as string,Value(state,"title") as string)});
                }
            }
            foreach(var empty in hosts.Where(h=>h.Value.Count==0).Select(h=>h.Key).ToArray()) hosts.Remove(empty);
            return result.OrderBy(e=>e.HostId,StringComparer.Ordinal).ThenBy(e=>e.Id).ToArray();
        }
        internal void Reset() { hosts.Clear(); }
        internal void ForgetHost(string hostId) { hosts.Remove(hostId); }
        internal void RetainHosts(IEnumerable<string> activeAliases) {
            var active=new HashSet<string>((activeAliases??Enumerable.Empty<string>()).Select(alias=>"remote-ssh-discovered:"+alias),StringComparer.Ordinal);
            foreach(var stale in hosts.Keys.Where(h=>!active.Contains(h)).ToArray()) hosts.Remove(stale);
        }
    }
}
