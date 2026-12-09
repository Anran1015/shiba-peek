using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace ShibaPeek {
    internal sealed class Database : IDisposable {
        const string Library = "winsqlite3.dll";
        IntPtr handle;
        readonly CancellationToken cancellation;
        CancellationTokenRegistration interrupt;
        [DllImport(Library, CallingConvention=CallingConvention.Cdecl)] static extern void sqlite3_interrupt(IntPtr db);
        [DllImport(Library, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_open_v2(byte[] path, out IntPtr db, int flags, IntPtr vfs);
        [DllImport(Library, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_close(IntPtr db);
        [DllImport(Library, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_busy_timeout(IntPtr db, int timeout);
        [DllImport(Library, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_prepare_v2(IntPtr db, byte[] sql, int length, out IntPtr statement, IntPtr tail);
        [DllImport(Library, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_bind_text(IntPtr stmt, int index, byte[] value, int length, IntPtr destructor);
        [DllImport(Library, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_step(IntPtr statement);
        [DllImport(Library, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_finalize(IntPtr statement);
        [DllImport(Library, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_column_count(IntPtr statement);
        [DllImport(Library, CallingConvention=CallingConvention.Cdecl)] static extern IntPtr sqlite3_column_text(IntPtr statement, int col);
        [DllImport(Library, CallingConvention=CallingConvention.Cdecl)] static extern int sqlite3_column_bytes(IntPtr statement, int col);
        public Database(string path, CancellationToken cancellation=default(CancellationToken)) {
            this.cancellation=cancellation;
            cancellation.ThrowIfCancellationRequested();
            if (!File.Exists(path)) throw new IOException("Missing Codex database");
            if (sqlite3_open_v2(Encoding.UTF8.GetBytes(path + "\0"), out handle, 1, IntPtr.Zero) != 0) {
                Dispose(); throw new IOException("Cannot open Codex database");
            }
            sqlite3_busy_timeout(handle, 100);
            if(cancellation.CanBeCanceled) interrupt=cancellation.Register(()=>sqlite3_interrupt(handle));
        }
        public void Dispose() { interrupt.Dispose(); if (handle != IntPtr.Zero) { sqlite3_close(handle); handle=IntPtr.Zero; } }
        public List<string[]> Rows(string sql, params string[] args) {
            cancellation.ThrowIfCancellationRequested();
            IntPtr stmt; var rows=new List<string[]>();
            if (sqlite3_prepare_v2(handle,Encoding.UTF8.GetBytes(sql+"\0"),-1,out stmt,IntPtr.Zero)!=0) throw new IOException("Unavailable projection");
            try {
                for(int i=0;i<args.Length;i++) {
                    var bytes=Encoding.UTF8.GetBytes(args[i]+"\0");
                    if(sqlite3_bind_text(stmt,i+1,bytes,bytes.Length-1,new IntPtr(-1))!=0) throw new IOException("Parameter error");
                }
                int result;
                while((result=sqlite3_step(stmt))==100) {
                    cancellation.ThrowIfCancellationRequested();
                    var row=new string[sqlite3_column_count(stmt)];
                    for(int i=0;i<row.Length;i++) {
                        IntPtr ptr=sqlite3_column_text(stmt,i); if(ptr==IntPtr.Zero) continue;
                        var bytes=new byte[sqlite3_column_bytes(stmt,i)]; Marshal.Copy(ptr,bytes,0,bytes.Length); row[i]=Encoding.UTF8.GetString(bytes);
                    }
                    rows.Add(row);
                }
                cancellation.ThrowIfCancellationRequested();
                if(result!=101) throw new IOException("Codex database busy or unavailable");
                return rows;
            } finally { sqlite3_finalize(stmt); }
        }
    }
    internal enum State { Approval, Reply, Review, Done, Running }
    internal sealed class Entry {
        public Guid Id;
        public string Title, HostId;
        public State State;
        public CompletionTurn Completion;
    }
    internal sealed class Activity {
        public bool Connected;
        public List<Entry> Entries = new List<Entry>();
        internal readonly Dictionary<Guid,CompletionSample> CompletionSamples = new Dictionary<Guid,CompletionSample>();
        // A remote observer supplies approvals only. Its complete latest list is combined with this local snapshot.
        internal Activity WithRemoteApprovals(IEnumerable<Entry> pending, bool ready) {
            var result=new Activity { Connected=Connected || ready };
            foreach (var sample in CompletionSamples) result.CompletionSamples.Add(sample.Key,sample.Value);
            var remote=pending.Where(row=>row.Id!=Guid.Empty && row.State==State.Approval && !string.IsNullOrEmpty(row.HostId))
                .GroupBy(row=>new { row.HostId, row.Id }).Select(group=>group.First());
            result.Entries=Entries.Concat(remote).OrderBy(row=>row.State).ToList();
            return result;
        }
        static long Milliseconds(string value) {
            double time;
            if (double.TryParse(value,System.Globalization.NumberStyles.Float,System.Globalization.CultureInfo.InvariantCulture,out time))
                return time>0 && time<=253402300800000d ? (long)(time < 100000000000d ? time*1000 : time) : 0;
            DateTimeOffset iso;
            return DateTimeOffset.TryParse(value,System.Globalization.CultureInfo.InvariantCulture,System.Globalization.DateTimeStyles.AssumeUniversal,out iso) ? iso.ToUnixTimeMilliseconds() : 0;
        }
        public int Attention { get { return Entries.Count(e=>e.State==State.Approval || e.State==State.Reply || e.State==State.Review); } }
        const string Replies = @"WITH content AS (
            SELECT trim(json_extract(CASE WHEN c.type='object' THEN c.value END,'$.text'),char(9,10,13,32)) AS body
            FROM thread_items i,json_each(i.item_json,'$.content') c WHERE i.thread_id=?1 AND i.item_type='userMessage' AND {0}),
            envelopes AS (SELECT substr(body,length(?3)+1,length(body)-length(?3)-length(?4)) AS payload FROM content
              WHERE substr(body,1,length(?3))=?3 AND substr(body,-length(?4))=?4),
            refs AS (SELECT json_extract(CASE WHEN r.type='object' THEN r.value END,'$.questionItemId') AS ref
              FROM envelopes,json_each(CASE WHEN json_valid(payload) THEN payload END) r)
            SELECT json_extract(ref,'$[1]'),json_extract(ref,'$[2]') FROM refs WHERE json_extract(CASE WHEN json_valid(ref) THEN ref END,'$[0]')='request_user_input_async'";
        static List<string[]> Answers(Database db,string thread,string selector,string key) {
            return db.Rows(string.Format(Replies,selector),thread,key,"<send_user_message_question_reply>","</send_user_message_question_reply>");
        }
        internal sealed class Questions {
            internal readonly HashSet<string> Observed;
            internal readonly bool Pending;
            internal Questions(IEnumerable<string> observed=null, bool pending=false) {
                Observed=new HashSet<string>(observed??Enumerable.Empty<string>(),StringComparer.Ordinal);Pending=pending;
            }
        }
        static Questions ReadQuestions(Database db,string thread,string turn) {
            var origins=new HashSet<string>{turn};
            foreach(var reply in Answers(db,thread,"i.turn_id=?2",turn)) {
                foreach(var row in db.Rows("SELECT i.turn_id FROM thread_items i JOIN thread_turns t ON t.thread_id=i.thread_id AND t.turn_id=i.turn_id WHERE i.thread_id=? AND i.item_id=? AND i.item_type='agentMessage' AND t.status IN ('inProgress','completed') LIMIT 1",thread,reply[0])) origins.Add(row[0]);
            }
            var asks=new Dictionary<string,int>(); long first=long.MaxValue;
            foreach(string origin in origins) foreach(var q in db.Rows("SELECT item_id,json_array_length(item_json,'$.questions'),rollout_ordinal FROM thread_items WHERE thread_id=? AND turn_id=? AND item_type='agentMessage' AND json_array_length(item_json,'$.questions')>0",thread,origin)) {
                int count;long ordinal;
                if(!String.IsNullOrEmpty(q[0]) && int.TryParse(q[1],out count) && count>0 && long.TryParse(q[2],out ordinal)) {
                    asks[q[0]]=count;first=Math.Min(first,ordinal);
                }
            }
            if(asks.Count==0) return new Questions();
            var answered=new HashSet<Tuple<string,int>>();
            foreach(var r in Answers(db,thread,"i.rollout_ordinal>CAST(?2 AS INTEGER)",first.ToString(System.Globalization.CultureInfo.InvariantCulture))) {
                int i,n; if(r[0]!=null && asks.TryGetValue(r[0],out n) && int.TryParse(r[1],out i) && i>=0 && i<n) answered.Add(Tuple.Create(r[0],i));
            }
            return new Questions(asks.Keys,answered.Count<asks.Values.Sum(value=>(long)value));
        }
        static HashSet<string> Unread(string home, CancellationToken token) {
            var set=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            string path=Path.Combine(home,".codex-global-state.sqlite"); if(!File.Exists(path)) return set;
            using(var db=new Database(path,token)) foreach(var row in db.Rows(@"SELECT v.value FROM settings s,json_each(s.value,'$.unreadByIdentity') a,json_each(a.value) groups_,json_each(groups_.value) v WHERE scope='global' AND s.key='electron-thread-read-state-v1' AND json_extract(s.value,'$.version')=1 AND groups_.key LIKE 'local:%'")) set.Add(row[0]);
            return set;
        }
        internal sealed class QuestionCache {
            internal readonly TurnRequestReader Requests=new TurnRequestReader();
            internal readonly Dictionary<string,Tuple<string,string,Questions>> Answers = new Dictionary<string,Tuple<string,string,Questions>>();
        }
        static Questions QuestionsForTurn(Database db, QuestionCache cache, string thread, string[] turn) {
            if(turn[0]!="completed" || turn[2]==null) return ReadQuestions(db,thread,turn[1]);
            Tuple<string,string,Questions> last;
            if(cache.Answers.TryGetValue(thread,out last) && last.Item1==turn[1] && last.Item2==turn[2]) return last.Item3;
            var pending=ReadQuestions(db,thread,turn[1]);cache.Answers[thread]=Tuple.Create(turn[1],turn[2],pending);return pending;
        }
        static HashSet<string> Columns(Database database,string table) {
            return new HashSet<string>(database.Rows("PRAGMA table_info("+table+")").Select(row=>row[1]),StringComparer.OrdinalIgnoreCase);
        }
        internal static string Title(string name,string title) {
            foreach(string text in new[]{name,title}) {
                if(String.IsNullOrEmpty(text))continue;
                int start=0,end=text.Length;
                while(start<end && Invisible(text[start]))start++;
                while(end>start && Invisible(text[end-1]))end--;
                if(end>start)return text.Substring(start,end-start);
            }
            return String.Empty; // Let each view localize the missing title, including saved completions.
        }
        static bool Invisible(char c) {
            return Char.IsWhiteSpace(c) || Char.IsControl(c) || Char.GetUnicodeCategory(c)==System.Globalization.UnicodeCategory.Format;
        }
        public static Activity Read(string home, QuestionCache cache=null, CancellationToken cancellation=default(CancellationToken)) {
            cancellation.ThrowIfCancellationRequested();
            if(cache==null) cache=new QuestionCache();
            try {
                var result=new Activity();
                HashSet<string> unread;
                try { unread=Unread(home,cancellation); } catch(IOException) { cancellation.ThrowIfCancellationRequested(); unread=new HashSet<string>(); }
                using(var db=new Database(Path.Combine(home,"state_5.sqlite"),cancellation))
                using(var history=new Database(Path.Combine(home,"thread_history_1.sqlite"),cancellation)) {
                    var catalogColumns=Columns(db,"threads");
                    var turnColumns=Columns(history,"thread_turns");
                    bool hasTurn=turnColumns.Contains("turn_id");
                    bool hasItems=hasTurn && Columns(history,"thread_items").Contains("item_json");
                    bool hasRollout=hasTurn && turnColumns.Contains("rollout_byte_offset") && catalogColumns.Contains("rollout_path");
                    bool hasRevision=hasItems && Columns(history,"thread_history_projection_state").Contains("next_rollout_ordinal");
                    string selector=hasRevision ? "(SELECT next_rollout_ordinal FROM thread_history_projection_state WHERE thread_id=?1)" : "NULL";
                    string turnFields="SELECT status,"+(hasTurn?"turn_id":"NULL")+","+selector+","+(turnColumns.Contains("started_at")?"started_at":"NULL")+","+(hasRollout?"rollout_byte_offset":"NULL")+
                        ",rollout_ordinal,"+(turnColumns.Contains("completed_at")?"completed_at":"NULL")+" FROM thread_turns WHERE thread_id=?1";
                    const string newest=" ORDER BY rollout_ordinal DESC LIMIT 1";
                    string turns=turnFields+newest;
                    string successful=turnFields+" AND status='completed'"+newest;
                    string catalog="SELECT id,title,"+(catalogColumns.Contains("name")?"name":"NULL")+","+(hasRollout?"rollout_path":"NULL")+
                        " FROM threads WHERE archived=0 AND attached_thread_parent_id IS NULL AND (agent_path IS NULL OR agent_path='') ORDER BY updated_at DESC LIMIT 500";
                    var visited=new HashSet<string>(StringComparer.OrdinalIgnoreCase);var active=new HashSet<string>(StringComparer.OrdinalIgnoreCase);var unique=new HashSet<Guid>();
                    foreach(var row in db.Rows(catalog)) {
                        cancellation.ThrowIfCancellationRequested();
                        Guid id; if(!Guid.TryParse(row[0],out id) || unique.Contains(id)) continue;
                        var turn=history.Rows(turns,row[0]).FirstOrDefault(); if(turn==null) continue;
                        visited.Add(row[0]);unique.Add(id);
                        State state; bool isUnread=unread.Contains(row[0]);
                        bool working=turn[0]=="inProgress", completed=turn[0]=="completed";
                        var requests=new TurnRequests();long offset;
                        if(working && !String.IsNullOrEmpty(turn[1]) && row[3]!=null && Int64.TryParse(turn[4],out offset)) {
                            active.Add(row[0]);
                            requests=cache.Requests.Read(row[0],turn[1],home,row[3],offset,cancellation);
                        }
                        var questions=(working || completed) && hasItems && turn[1]!=null ? QuestionsForTurn(history,cache,row[0],turn) : new Questions();
                        var sample=new CompletionSample { Title=Title(row[2],row[1]) };
                        result.CompletionSamples[id]=sample;
                        // A whole turn can finish and another start between polls. Look up the latest
                        // success separately; unread belongs to the current turn only at initial seeding.
                        var success=completed ? turn : history.Rows(successful,row[0]).FirstOrDefault();
                        if(success!=null) {
                            var asks=completed ? questions : (hasItems && success[1]!=null ? QuestionsForTurn(history,cache,row[0],success) : new Questions());
                            long ordinal;
                            if (!long.TryParse(success[5],out ordinal)) ordinal=-1;
                            var idText=string.IsNullOrWhiteSpace(success[1]) ? null : success[1];
                            var ended=Milliseconds(success[6]);
                            if (ended==0) ended=Milliseconds(success[3]);
                            if(idText!=null || ordinal>=0 || ended>0) {
                                sample.AwaitingAnswer=asks.Pending;
                                sample.Turn=new CompletionTurn { Id=idText, Ordinal=ordinal, EndedMs=ended };
                                sample.CurrentUnread=completed && isUnread;
                            }
                        }
                        State? hook=working ? ActivityHook.Pending(home,id,turn[1],turn[3],requests,questions,cancellation) : null;
                        if(working && (requests.Approvals.Count>0 || hook==State.Approval))state=State.Approval;
                        else if(questions.Pending || (working && (requests.Questions.Count>0 || hook==State.Reply)))state=State.Reply;
                        else if(working) state=State.Running;
                        else if(completed && isUnread) state=State.Done;
                        else if((turn[0]=="failed" || turn[0]=="interrupted") && isUnread) state=State.Review;
                        else continue;
                        result.Entries.Add(new Entry{Id=id,Title=sample.Title,State=state});
                    }
                    foreach(var expired in cache.Answers.Keys.Where(id=>!visited.Contains(id)).ToArray()) cache.Answers.Remove(expired);
                    cache.Requests.Retain(active);
                }
                cancellation.ThrowIfCancellationRequested();
                result.Entries=result.Entries.OrderBy(e=>e.State).ToList(); result.Connected=true; return result;
            } catch(IOException) { cancellation.ThrowIfCancellationRequested(); return new Activity(); } catch(UnauthorizedAccessException) { return new Activity(); }
            catch(DllNotFoundException) { return new Activity(); } catch(EntryPointNotFoundException) { return new Activity(); }
            catch(FormatException) { return new Activity(); } catch(OverflowException) { return new Activity(); }
        }
    }
}
