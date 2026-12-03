using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;

namespace ShibaPeek {
    internal sealed class Database : IDisposable {
        const string Library = "winsqlite3.dll";
        IntPtr handle;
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
        public Database(string path) {
            if (!File.Exists(path)) throw new IOException("Missing Codex database");
            if (sqlite3_open_v2(Encoding.UTF8.GetBytes(path + "\0"), out handle, 1, IntPtr.Zero) != 0) {
                Dispose(); throw new IOException("Cannot open Codex database");
            }
            sqlite3_busy_timeout(handle, 100);
        }
        public void Dispose() { if (handle != IntPtr.Zero) { sqlite3_close(handle); handle=IntPtr.Zero; } }
        public List<string[]> Rows(string sql, params string[] args) {
            IntPtr stmt; var rows=new List<string[]>();
            if (sqlite3_prepare_v2(handle,Encoding.UTF8.GetBytes(sql+"\0"),-1,out stmt,IntPtr.Zero)!=0) throw new IOException("Unavailable projection");
            try {
                for(int i=0;i<args.Length;i++) {
                    var bytes=Encoding.UTF8.GetBytes(args[i]+"\0");
                    if(sqlite3_bind_text(stmt,i+1,bytes,bytes.Length-1,new IntPtr(-1))!=0) throw new IOException("Parameter error");
                }
                int result;
                while((result=sqlite3_step(stmt))==100) {
                    var row=new string[sqlite3_column_count(stmt)];
                    for(int i=0;i<row.Length;i++) {
                        IntPtr ptr=sqlite3_column_text(stmt,i); if(ptr==IntPtr.Zero) continue;
                        var bytes=new byte[sqlite3_column_bytes(stmt,i)]; Marshal.Copy(ptr,bytes,0,bytes.Length); row[i]=Encoding.UTF8.GetString(bytes);
                    }
                    rows.Add(row);
                }
                if(result!=101) throw new IOException("Codex database busy or unavailable");
                return rows;
            } finally { sqlite3_finalize(stmt); }
        }
    }
    internal enum State { Reply, Review, Done, Running }
    internal sealed class Entry { public Guid Id; public string Title; public State State; }
    internal sealed class Activity {
        public bool Connected;
        public List<Entry> Entries = new List<Entry>();
        public int Attention { get { return Entries.Count(e=>e.State==State.Reply || e.State==State.Review); } }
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
        static bool NeedsReply(Database db,string thread,string turn) {
            var origins=new HashSet<string>{turn};
            foreach(var reply in Answers(db,thread,"i.turn_id=?2",turn)) {
                foreach(var row in db.Rows("SELECT i.turn_id FROM thread_items i JOIN thread_turns t ON t.thread_id=i.thread_id AND t.turn_id=i.turn_id WHERE i.thread_id=? AND i.item_id=? AND i.item_type='agentMessage' AND t.status IN ('inProgress','completed') LIMIT 1",thread,reply[0])) origins.Add(row[0]);
            }
            var asks=new Dictionary<string,int>(); long first=long.MaxValue;
            foreach(string origin in origins) foreach(var q in db.Rows("SELECT item_id,json_array_length(item_json,'$.questions'),rollout_ordinal FROM thread_items WHERE thread_id=? AND turn_id=? AND item_type='agentMessage' AND json_array_length(item_json,'$.questions')>0",thread,origin)) {
                asks[q[0]]=int.Parse(q[1]); first=Math.Min(first,long.Parse(q[2]));
            }
            if(asks.Count==0) return false;
            var answered=new HashSet<Tuple<string,int>>();
            foreach(var r in Answers(db,thread,"i.rollout_ordinal>CAST(?2 AS INTEGER)",first.ToString(System.Globalization.CultureInfo.InvariantCulture))) {
                int i,n; if(r[0]!=null && asks.TryGetValue(r[0],out n) && int.TryParse(r[1],out i) && i>=0 && i<n) answered.Add(Tuple.Create(r[0],i));
            }
            return answered.Count<asks.Values.Sum();
        }
        static HashSet<string> Unread(string home) {
            var set=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            string path=Path.Combine(home,".codex-global-state.sqlite"); if(!File.Exists(path)) return set;
            using(var db=new Database(path)) foreach(var row in db.Rows(@"SELECT v.value FROM settings s,json_each(s.value,'$.unreadByIdentity') a,json_each(a.value) groups_,json_each(groups_.value) v WHERE scope='global' AND s.key='electron-thread-read-state-v1' AND json_extract(s.value,'$.version')=1 AND groups_.key LIKE 'local:%'")) set.Add(row[0]);
            return set;
        }
        internal sealed class QuestionCache {
            internal readonly Dictionary<string,Tuple<string,string,bool>> Answers = new Dictionary<string,Tuple<string,string,bool>>();
        }
        static bool Pending(Database db, QuestionCache cache, string thread, string[] turn) {
            if(turn[0]!="completed" || turn[2]==null) return NeedsReply(db,thread,turn[1]);
            Tuple<string,string,bool> last;
            if(cache.Answers.TryGetValue(thread,out last) && last.Item1==turn[1] && last.Item2==turn[2]) return last.Item3;
            bool pending=NeedsReply(db,thread,turn[1]);cache.Answers[thread]=Tuple.Create(turn[1],turn[2],pending);return pending;
        }
        public static Activity Read(string home, QuestionCache cache=null) {
            if(cache==null) cache=new QuestionCache();
            try {
                var result=new Activity(); var unread=Unread(home);
                using(var db=new Database(Path.Combine(home,"state_5.sqlite"))) using(var history=new Database(Path.Combine(home,"thread_history_1.sqlite"))) {
                    const string revision="(SELECT next_rollout_ordinal FROM thread_history_projection_state WHERE thread_id=?1)";
                    string selector="NULL";
                    if(history.Rows("PRAGMA table_info(thread_history_projection_state)").Any(col=>col[1]=="next_rollout_ordinal")) selector=revision;
                    var visited=new HashSet<string>();
                    foreach(var row in db.Rows("SELECT id,title FROM threads WHERE archived=0 AND attached_thread_parent_id IS NULL AND (agent_path IS NULL OR agent_path='') ORDER BY updated_at DESC LIMIT 500")) {
                        Guid id; if(!Guid.TryParse(row[0],out id)) continue;
                        var turn=history.Rows("SELECT status,turn_id,"+selector+" FROM thread_turns WHERE thread_id=?1 ORDER BY rollout_ordinal DESC LIMIT 1",row[0]).FirstOrDefault(); if(turn==null) continue;
                        visited.Add(row[0]);
                        State state; bool isUnread=unread.Contains(row[0]);
                        if((turn[0]=="inProgress" || turn[0]=="completed") && Pending(history,cache,row[0],turn)) state=State.Reply;
                        else if(turn[0]=="inProgress") state=State.Running;
                        else if(turn[0]=="completed" && isUnread) state=State.Done;
                        else if((turn[0]=="failed" || turn[0]=="interrupted") && isUnread) state=State.Review;
                        else continue;
                        result.Entries.Add(new Entry{Id=id,Title=string.IsNullOrWhiteSpace(row[1])?"Codex":row[1],State=state});
                    }
                    foreach(var expired in cache.Answers.Keys.Where(id=>!visited.Contains(id)).ToArray()) cache.Answers.Remove(expired);
                }
                result.Entries=result.Entries.OrderBy(e=>e.State).ToList(); result.Connected=true; return result;
            } catch(IOException) { return new Activity(); } catch(UnauthorizedAccessException) { return new Activity(); }
            catch(DllNotFoundException) { return new Activity(); } catch(EntryPointNotFoundException) { return new Activity(); }
            catch(FormatException) { return new Activity(); } catch(OverflowException) { return new Activity(); }
        }
    }
}
