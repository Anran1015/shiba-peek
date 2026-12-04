using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Security;
using System.Threading;
using System.Text;
using System.Xml;

namespace ShibaPeek {
    // Only the active turn's request/result IDs influence the badge. No command, tool arguments,
    // or model output enters the status model. The cursor buffers at most one unfinished JSONL line.
    internal sealed class TurnRequests {
        internal bool Ended, CatchingUp;
        internal readonly HashSet<string> Approvals = new HashSet<string>(StringComparer.Ordinal);
        internal readonly HashSet<string> Questions = new HashSet<string>(StringComparer.Ordinal);
        internal readonly HashSet<string> Finished = new HashSet<string>(StringComparer.Ordinal);
    }

    internal sealed class TurnRequestReader {
        const int Chunk = 64 * 1024, MaximumLine = 2 * 1024 * 1024, MaximumRead = 16 * 1024 * 1024;
        readonly Dictionary<string,Cursor> cursors = new Dictionary<string,Cursor>(StringComparer.OrdinalIgnoreCase);
        static readonly StringComparison PathComparison = Path.DirectorySeparatorChar == '\\' ? StringComparison.OrdinalIgnoreCase : StringComparison.Ordinal;
        sealed class Cursor {
            internal string Turn, Path; internal long Start, Position, Created, Modified;
            internal bool Skipping, OtherTurn;
            internal readonly MemoryStream Fragment = new MemoryStream();
            internal readonly TurnRequests Signals = new TurnRequests();
        }
        [DataContract] sealed class Record {
            [DataMember(Name="type")] public string Type { get; set; }
            [DataMember(Name="payload")] public Meta Payload { get; set; }
        }
        [DataContract] sealed class Meta {
            [DataMember(Name="type")] public string Type { get; set; }
            [DataMember(Name="name")] public string Name { get; set; }
            [DataMember(Name="call_id")] public string Call { get; set; }
            [DataMember(Name="turn_id")] public string Turn { get; set; }
        }
        internal static bool OptionalFileError(Exception e) {
            return e is IOException || e is UnauthorizedAccessException || e is SecurityException || e is ArgumentException || e is NotSupportedException;
        }
        static string NormalPath(string path) {
            if (Path.DirectorySeparatorChar == '\\' && path.StartsWith(@"\\?\UNC\", StringComparison.OrdinalIgnoreCase)) path = @"\\" + path.Substring(8);
            else if (Path.DirectorySeparatorChar == '\\' && path.StartsWith(@"\\?\", StringComparison.Ordinal)) path = path.Substring(4);
            return Path.GetFullPath(path);
        }
        static string LocalRollout(string home, string path) {
            if (String.IsNullOrWhiteSpace(path)) return null;
            string root = NormalPath(Path.Combine(home,"sessions"));
            string file = NormalPath(Path.IsPathRooted(path) ? path : Path.Combine(home,path));
            if (!file.StartsWith(root+Path.DirectorySeparatorChar,PathComparison) || !String.Equals(Path.GetExtension(file),".jsonl",StringComparison.OrdinalIgnoreCase)) return null;
            // Framework 4.8 has no ResolveLinkTarget: exclude reparse points inside the Codex session tree.
            for (string at=file; at!=null; at=Path.GetDirectoryName(at)) {
                if ((File.GetAttributes(at)&FileAttributes.ReparsePoint)!=0) return null;
                if (String.Equals(at,root,PathComparison)) return file;
            }
            return null;
        }
        internal void Retain(HashSet<string> active) {
            foreach (string key in cursors.Keys.Where(key=>!active.Contains(key)).ToArray()) cursors.Remove(key);
        }
        internal TurnRequests Read(string thread, string turn, string home, string candidate, long start, CancellationToken token) {
            token.ThrowIfCancellationRequested();
            try {
                string path=LocalRollout(home,candidate);
                if (path==null || start<0) return new TurnRequests();
                var info=new FileInfo(path);
                if ((info.Attributes&FileAttributes.Directory)!=0 || start>info.Length) return new TurnRequests();
                Cursor cursor;
                long size=info.Length, created=info.CreationTimeUtc.Ticks, modified=info.LastWriteTimeUtc.Ticks;
                if (!cursors.TryGetValue(thread,out cursor) || cursor.Turn!=turn || !String.Equals(cursor.Path,path,PathComparison) || cursor.Start!=start
                    || cursor.Created!=created || cursor.Position>size || (cursor.Position==size && cursor.Modified!=modified)) {
                    cursor=new Cursor {Turn=turn,Path=path,Created=created,Start=start,Position=start};
                    cursors[thread]=cursor;
                }
                cursor.Modified=modified;
                if(cursor.Position==size) return cursor.Signals;
                using (var input=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.ReadWrite|FileShare.Delete)) {
                    input.Position=cursor.Position;
                    long remaining=Math.Min(size-cursor.Position,MaximumRead);
                    var buffer=new byte[Chunk];
                    while(remaining>0) {
                        token.ThrowIfCancellationRequested();
                        int n=input.Read(buffer,0,(int)Math.Min(buffer.Length,remaining)); if(n==0) break;
                        remaining-=n;cursor.Position+=n;
                        for(int first=0;first<n;) {
                            int nl=Array.IndexOf(buffer,(byte)10,first,n-first),stop=nl<0?n:nl;
                            if(!cursor.Skipping) {
                                if(cursor.Fragment.Length+stop-first<=MaximumLine) cursor.Fragment.Write(buffer,first,stop-first);
                                else { ClearFragment(cursor);cursor.Skipping=true; }
                            }
                            if(nl<0)break;
                            if(!cursor.Skipping)Apply(cursor);
                            ClearFragment(cursor);cursor.Skipping=false;first=nl+1;
                        }
                    }
                }
                return cursor.Position==size ? cursor.Signals : new TurnRequests { CatchingUp=true };
            } catch(Exception e) when (OptionalFileError(e)) { return new TurnRequests(); }
        }
        static void ClearFragment(Cursor cursor) {
            Array.Clear(cursor.Fragment.GetBuffer(),0,(int)cursor.Fragment.Length);
            cursor.Fragment.SetLength(0);
        }
        static readonly byte[][] Markers = new[]{ "function_call", "custom_tool_call", "turn_context", "task_started" }.Select(Encoding.ASCII.GetBytes).ToArray();
        static bool Contains(byte[] line, int count, byte[] marker) {
            int last=count-marker.Length;
            for(int at=0; at<=last;) {
                at=Array.IndexOf(line,marker[0],at,last-at+1);if(at<0)return false;
                int next=1;while(next<marker.Length && line[at+next]==marker[next])next++;
                if(next==marker.Length)return true;
                at++;
            }
            return false;
        }
        static void Apply(Cursor cursor) {
            var line=cursor.Fragment.GetBuffer();int length=(int)cursor.Fragment.Length;
            if(!Markers.Any(marker=>Contains(line,length,marker)))return;
            Record record;
            try { cursor.Fragment.Position=0; record=(Record)new DataContractJsonSerializer(typeof(Record)).ReadObject(cursor.Fragment); }
            catch(SerializationException){return;} catch(XmlException){return;} catch(FormatException){return;}
            if(record==null || record.Payload==null)return;
            Meta m=record.Payload;
            if(record.Type=="turn_context" || (record.Type=="event_msg" && m.Type=="task_started")) {
                if(!String.IsNullOrEmpty(m.Turn)) {
                    cursor.OtherTurn=m.Turn!=cursor.Turn;
                    if(cursor.OtherTurn) {
                        cursor.Signals.Ended=true;
                        cursor.Signals.Approvals.Clear();cursor.Signals.Questions.Clear();
                    }
                }
                return;
            }
            if(cursor.OtherTurn || cursor.Signals.Ended || record.Type!="response_item" || String.IsNullOrWhiteSpace(m.Call))return;
            var signals=cursor.Signals;
            if(m.Type=="function_call_output" || m.Type=="custom_tool_call_output") {
                signals.Approvals.Remove(m.Call);signals.Questions.Remove(m.Call);signals.Finished.Add(m.Call);return;
            }
            if((m.Type!="function_call" && m.Type!="custom_tool_call") || signals.Finished.Contains(m.Call))return;
            string name=m.Name??"";
            if(name.StartsWith("functions.",StringComparison.Ordinal))name=name.Substring(10);
            if(name=="request_permissions" || name=="requestPermissions")signals.Approvals.Add(m.Call);
            else if(name=="request_user_input" || name=="requestUserInput")signals.Questions.Add(m.Call);
        }
    }

    internal static class ActivityHook {
        [DataContract] sealed class Notice {
            [DataMember(Name="session_id")] public string Session {get;set;}
            [DataMember(Name="turn_id")] public string Turn {get;set;}
            [DataMember(Name="updated_at")] public double Updated {get;set;}
            [DataMember(Name="approval_calls")] public string[] Calls {get;set;}
            [DataMember(Name="pending")] public Dictionary<string,string> Pending {get;set;}
        }
        internal static State? Pending(string home, Guid thread, string turn, string startedAt, TurnRequests tools, Activity.Questions questions, CancellationToken token) {
            token.ThrowIfCancellationRequested();
            string path=Path.Combine(home,"shiba-peek","events",thread.ToString("D")+".json");
            if(tools.Ended || tools.CatchingUp || !File.Exists(path))return null;
            try {
                Notice item;
                using(var input=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.ReadWrite|FileShare.Delete)) {
                    if(input.Length>128*1024)return null;
                    var settings=new DataContractJsonSerializerSettings{UseSimpleDictionaryFormat=true};
                    item=(Notice)new DataContractJsonSerializer(typeof(Notice),settings).ReadObject(input);
                }
                if(item==null || item.Pending==null || Double.IsNaN(item.Updated) || Double.IsInfinity(item.Updated))return null;
                Guid sid;
                if(!String.IsNullOrEmpty(item.Session) && (!Guid.TryParse(item.Session,out sid) || sid!=thread))return null;
                var now=DateTimeOffset.UtcNow.ToUnixTimeSeconds();double started;
                if(item.Updated<=0 || item.Updated>now+120)return null;
                if(Double.TryParse(startedAt,NumberStyles.Float,CultureInfo.InvariantCulture,out started)
                    && item.Updated<(started>100000000000.0 ? started/1000 : started)-2)return null;
                if(!String.IsNullOrEmpty(turn) && !String.IsNullOrEmpty(item.Turn)) {
                    if(turn!=item.Turn)return null;
                } else if(now-item.Updated>=21600)return null;
                var correlated=new HashSet<string>(item.Calls??new string[0],StringComparer.Ordinal);
                bool reply=false;
                foreach(var pair in item.Pending) {
                    token.ThrowIfCancellationRequested();Guid id;string key=pair.Key;
                    if(String.IsNullOrWhiteSpace(key))continue;
                    bool stable=key.StartsWith("call_",StringComparison.Ordinal) || key.StartsWith("call-",StringComparison.Ordinal) || Guid.TryParseExact(key,"D",out id);
                    if(pair.Value=="approval" && (correlated.Contains(key) || stable) && !tools.Finished.Contains(key))return State.Approval;
                    if(stable && ((pair.Value=="input" && !tools.Finished.Contains(key)) ||
                        (pair.Value=="inputAsync" && !questions.Observed.Contains(key))))reply=true;
                }
                return reply ? (State?)State.Reply : null;
            } catch(Exception e) when (TurnRequestReader.OptionalFileError(e) || e is SerializationException || e is XmlException || e is FormatException) { }
            return null;
        }
    }
}
