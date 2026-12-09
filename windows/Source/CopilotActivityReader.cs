using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Threading;
using System.Xml;

namespace ShibaPeek {
    // The desktop app owns data.db. A CLI-only session directory is not evidence of an app chat.
    internal sealed class CopilotActivityReader {
        readonly long since;
        readonly Dictionary<Guid,EventCursor> cursors = new Dictionary<Guid,EventCursor>();
        internal CopilotActivityReader() : this(DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()) { }
        internal CopilotActivityReader(long completedSince) { since=completedSince; }

        const string Sessions = @"SELECT id,title,is_running,was_interrupted,updated_at FROM sessions
            WHERE execution_location='local' AND archived_at IS NULL ORDER BY is_running DESC,updated_at DESC";
        sealed class AppActivity {
            internal string Kind;
            internal long At;
            internal readonly List<long> Idles=new List<long>();
        }
        Dictionary<Guid,AppActivity> ReadActivities(Database db) {
            var recent=new Dictionary<Guid,AppActivity>();
            foreach (var row in db.Rows(@"SELECT a.session_id,a.activity_type,a.created_at FROM activity_items a
                    JOIN sessions s ON s.id=a.session_id WHERE s.execution_location='local' AND s.archived_at IS NULL
                    AND a.activity_type IN ('agent_idle','agent_asking','agent_error') ORDER BY a.created_at,a.rowid")) {
                Guid id;
                if (!Guid.TryParseExact(row[0],"D",out id)) continue;
                AppActivity activity;
                if (!recent.TryGetValue(id,out activity)) recent[id]=activity=new AppActivity();
                activity.Kind=row[1]; activity.At=Millis(row[2]);
                if (activity.Kind=="agent_idle" && activity.At>=since) activity.Idles.Add(activity.At);
            }
            return recent;
        }
        static long Millis(string value) {
            DateTimeOffset instant;
            return DateTimeOffset.TryParse(value,CultureInfo.InvariantCulture,DateTimeStyles.AssumeUniversal,out instant)
                ? instant.ToUnixTimeMilliseconds() : 0;
        }
        internal Activity Read(string home,CancellationToken cancel) {
            cancel.ThrowIfCancellationRequested();
            try {
                var result=new Activity();
                var indexed=new HashSet<Guid>();
                List<string[]> sessions;
                Dictionary<Guid,AppActivity> activities;
                using (var db=new Database(Path.Combine(home,"data.db"),cancel)) {
                    db.Rows("BEGIN");
                    activities=ReadActivities(db);
                    sessions=db.Rows(Sessions);
                }
                foreach (var row in sessions) {
                    cancel.ThrowIfCancellationRequested();
                    Guid id;
                    if (!Guid.TryParseExact(row[0],"D",out id) || id==Guid.Empty || !indexed.Add(id)) continue;
                    bool running=row[2]=="1";
                    if (row[3]=="1") { cursors.Remove(id); continue; }
                    AppActivity activity;
                    if (!activities.TryGetValue(id,out activity)) activity=new AppActivity();
                    string kind=activity.Kind;
                    long activityAt=activity.At;
                    if (!running && kind!="agent_asking" && activityAt<since && Millis(row[4])<since && !cursors.ContainsKey(id)) continue;
                    EventCursor cursor;
                    if (!cursors.TryGetValue(id,out cursor)) cursors[id]=cursor=new EventCursor(since);
                    var turn=cursor.Read(home,id,cancel);
                    string title=Activity.Title(null,row[1]);
                    var sample=new CompletionSample { Title=title };
                    result.CompletionSamples.Add(id,sample);
                    sample.Turn=turn==null ? null : cursor.Completed(activity.Idles, !running && kind=="agent_idle");
                    sample.CurrentUnread=sample.Turn!=null;
                    bool sameTurn=turn!=null && turn.StartedAt>0 && activityAt>=turn.StartedAt;
                    if (turn!=null && turn.Stopped) {
                        if (!running && turn.FailedAt>=since && sameTurn && kind=="agent_error" && Math.Abs(activityAt-turn.FailedAt)<=5000)
                            result.Entries.Add(new Entry {Id=id,Title=title,State=State.Review});
                        continue;
                    }
                    bool eligible=running || (sameTurn && kind=="agent_asking");
                    State? state=null;
                    if (turn!=null && eligible && turn.Approvals.Count>0) state=State.Approval;
                    else if (turn!=null && eligible && turn.Questions.Count>0) state=State.Reply;
                    else if (running) state=State.Running;
                    else if (sample.Turn!=null) state=State.Done;
                    if (state.HasValue) result.Entries.Add(new Entry {Id=id,Title=title,State=state.Value});
                }
                foreach (var removed in cursors.Keys.Where(key=>!indexed.Contains(key)).ToArray()) cursors.Remove(removed);
                result.Connected=true;
                result.Entries=result.Entries.OrderBy(e=>e.State).ToList();
                return result;
            } catch (Exception e) when (TurnRequestReader.OptionalFileError(e) || e is DllNotFoundException || e is EntryPointNotFoundException) {
                cancel.ThrowIfCancellationRequested();
                return new Activity();
            }
        }

        [DataContract] sealed class Record {
            [DataMember(Name="type")] public string Kind { get; set; }
            [DataMember(Name="agentId")] public string Agent { get; set; }
            [DataMember(Name="id")] public string Id { get; set; }
            [DataMember(Name="timestamp")] public string Time { get; set; }
            [DataMember(Name="data")] public Metadata Data { get; set; }
        }
        [DataContract] sealed class ToolRequest { }
        [DataContract] sealed class Metadata {
            [DataMember(Name="requestId")] public string Request { get; set; }
            [DataMember(Name="toolCallId")] public string Call { get; set; }
            [DataMember(Name="toolName")] public string Tool { get; set; }
            [DataMember(Name="turnId")] public string Turn { get; set; }
            [DataMember(Name="phase")] public string Phase { get; set; }
            [DataMember(Name="toolRequests")] public ToolRequest[] Requests { get; set; }
            [DataMember(Name="success")] public bool? Success { get; set; }
            [DataMember(Name="interactionId")] public string Interaction { get; set; }
        }
        sealed class Signals {
            internal readonly HashSet<string> Approvals=new HashSet<string>(StringComparer.Ordinal);
            internal readonly HashSet<string> Questions=new HashSet<string>(StringComparer.Ordinal);
            internal string UserId, AnswerTurn;
            internal long StartedAt, AnswerEnded, ExplicitEnd, FailedAt, Until=long.MaxValue;
            internal bool Stopped;
        }

        sealed class EventCursor {
            const int MaxLine=8*1024*1024, PollBudget=8*1024*1024, Block=64*1024;
            readonly DataContractJsonSerializer decoder=new DataContractJsonSerializer(typeof(Record));
            readonly long since;
            readonly List<Signals> previous=new List<Signals>();
            internal EventCursor(long since) { this.since=since; }
            internal CompletionTurn Completed(List<long> idles,bool idle) {
                // A new turn can start before the next poll. Match its predecessor's idle
                // strictly between that answer and the next user message.
                Signals winner=null;
                long latest=0;
                for (int i=previous.Count;i>=0;i--) {
                    var candidate=i==previous.Count ? turn : previous[i];
                    if (candidate==null || candidate.Stopped || candidate.UserId==null) continue;
                    long ended=candidate.ExplicitEnd;
                    if (ended==0 && (i<previous.Count || idle) && candidate.AnswerEnded>=since &&
                        idles.Any(at=>at>=candidate.AnswerEnded && at<candidate.Until)) ended=candidate.AnswerEnded;
                    if (ended>0 && ended>=since && candidate.Approvals.Count==0 && candidate.Questions.Count==0) {
                        winner=candidate; latest=ended; break;
                    }
                }
                return winner==null ? null : new CompletionTurn {Id=winner.UserId, EndedMs=latest, Ordinal=-1};
            }
            long position,created,written;
            bool skip;
            Signals turn;
            readonly MemoryStream fragment=new MemoryStream();

            internal Signals Read(string home, Guid id, CancellationToken cancel) {
                var directory=Path.Combine(home,"session-state");
                var chat=Path.Combine(directory,id.ToString("D"));
                var path=Path.Combine(chat,"events.jsonl");
                try {
                    if (((File.GetAttributes(directory)|File.GetAttributes(chat)|File.GetAttributes(path))&FileAttributes.ReparsePoint)!=0) return null;
                    var info=new FileInfo(path);
                    long length=info.Length, mtime=info.LastWriteTimeUtc.Ticks;
                    if (created!=info.CreationTimeUtc.Ticks || position>length || (position==length && written!=mtime)) {
                        created=info.CreationTimeUtc.Ticks;
                        position=0;
                        previous.Clear();
                        skip=false;
                        turn=null;
                        ClearFragment();
                    }
                    written=mtime;
                    if (position==length) return turn;
                    using (var input=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.ReadWrite|FileShare.Delete)) {
                        input.Position=position;
                        byte[] bytes=new byte[Block];
                        long endOfPoll=Math.Min(length,position+PollBudget);
                        while (position<endOfPoll) {
                            cancel.ThrowIfCancellationRequested();
                            int count=input.Read(bytes,0,(int)Math.Min(endOfPoll-position,Block));
                            if (count==0) return null;
                            position+=count;
                            for (int start=0;start<count;) {
                                int newline=Array.IndexOf(bytes,(byte)10,start,count-start);
                                int end=newline<0 ? count : newline;
                                if (!skip) {
                                    if (fragment.Length+end-start<=MaxLine) fragment.Write(bytes,start,end-start);
                                    else { skip=true; ClearFragment(); turn=null; }
                                }
                                if (newline<0) break;
                                if (!skip) Apply();
                                ClearFragment();
                                skip=false;
                                start=newline+1;
                            }
                        }
                    }
                    return position==length ? turn : null;
                } catch (Exception e) when (TurnRequestReader.OptionalFileError(e)) { return null; }
            }
            void ClearFragment() {
                Array.Clear(fragment.GetBuffer(),0,(int)fragment.Length);
                fragment.SetLength(0);
            }
            void Apply() {
                Record e;
                try {
                    fragment.Position=0;
                    e=(Record)decoder.ReadObject(fragment);
                } catch (Exception err) when (err is SerializationException || err is XmlException || err is FormatException) { return; }
                if (e==null || !String.IsNullOrEmpty(e.Agent) || e.Data==null) return;
                var d=e.Data;
                if (Millis(e.Time)<=0) return;
                if (e.Kind=="user.message") {
                    var key=d.Interaction ?? e.Id;
                    if (turn!=null && key!=null && key==turn.UserId) return;
                    long start=Millis(e.Time);
                    if (turn!=null && !turn.Stopped && (turn.AnswerEnded>=since || turn.ExplicitEnd>=since)) {
                        turn.Until=start; previous.Add(turn);
                    }
                    turn=new Signals { UserId=key,StartedAt=start };
                    return;
                }
                if (turn==null) return;
                if (e.Kind=="abort") { turn.Stopped=true; turn.FailedAt=0; return; }
                if (turn.Stopped) return;
                switch (e.Kind) {
                case "session.error":
                    turn.FailedAt=Millis(e.Time); turn.Stopped=true;
                    break;
                case "permission.requested": if (!String.IsNullOrEmpty(d.Request)) turn.Approvals.Add(d.Request); break;
                case "permission.completed": if (d.Request!=null) turn.Approvals.Remove(d.Request); break;
                case "tool.execution_start":
                    if (d.Tool=="ask_user" && !String.IsNullOrEmpty(d.Call)) turn.Questions.Add(d.Call);
                    break;
                case "tool.execution_complete": if (d.Call!=null) turn.Questions.Remove(d.Call); break;
                case "assistant.turn_start":
                    turn.AnswerTurn=null; turn.AnswerEnded=0;
                    break;
                case "assistant.message":
                    bool final=d.Phase=="final_answer" || String.IsNullOrEmpty(d.Phase);
                    turn.AnswerTurn=final && d.Requests!=null && d.Requests.Length==0 ? d.Turn : null;
                    turn.AnswerEnded=0;
                    break;
                case "assistant.turn_end":
                    if (!String.IsNullOrEmpty(turn.AnswerTurn) && d.Turn==turn.AnswerTurn) turn.AnswerEnded=Millis(e.Time);
                    break;
                case "session.task_complete":
                    if (d.Success==false) turn.Stopped=true;
                    if (d.Success==true) {
                        turn.ExplicitEnd=Millis(e.Time);
                        turn.Approvals.Clear(); turn.Questions.Clear();
                    }
                    break;
                }
            }
        }
    }
}
