using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Runtime.InteropServices;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Security.Principal;
using System.Threading;
using System.Threading.Tasks;
using System.Xml;
using Microsoft.Win32.SafeHandles;

namespace ShibaPeek {
    // One background reader owns each pipe, its handshake and subscriptions. No command/send API is exposed.
    internal sealed class CodexDesktopStream {
        const string FollowMethod="thread-stream-following-changed";
        const int MaxFrame=256*1024*1024; // Same desktop protocol limit as macOS.
        readonly string pipeName;
        readonly Func<Guid[]> initialTargets;
        readonly Action<bool> connected;
        readonly Func<string,Dictionary<string,object>,bool> broadcast;
        readonly Action<string,Dictionary<string,object>> remoteBroadcast;
        int running;

        public CodexDesktopStream(string pipeName, Func<Guid[]> initialTargets, Action<bool> connected,
                                  Func<string,Dictionary<string,object>,bool> broadcast,
                                  Action<string,Dictionary<string,object>> remoteBroadcast=null) {
            if (string.IsNullOrWhiteSpace(pipeName) || pipeName.Length>200 || pipeName.IndexOfAny(new[]{'/', '\\', ':'})>=0 ||
                pipeName.Any(char.IsControl) || pipeName=="." || pipeName=="..") throw new ArgumentException("Expected a local pipe name", "pipeName");
            this.pipeName=pipeName; this.initialTargets=initialTargets; this.connected=connected;
            this.broadcast=broadcast ?? throw new ArgumentNullException("broadcast");
            this.remoteBroadcast=remoteBroadcast;
        }

        public Task RunAsync(CancellationToken cancellation) {
            if (Interlocked.CompareExchange(ref running,1,0)!=0) throw new InvalidOperationException("The desktop stream is already running");
            return Task.Run(async () => {
                try { await Run(cancellation).ConfigureAwait(false); }
                finally { Interlocked.Exchange(ref running,0); }
            });
        }

        async Task Run(CancellationToken stop) {
            var known=new HashSet<Guid>();
            var archived=new HashSet<Guid>();
            int failures=0;
            var online=new Stopwatch();
            bool? lastStatus=null;
            Action<bool> status=value=>{ if (value!=lastStatus && !stop.IsCancellationRequested) {
                if(value)online.Restart(); else online.Reset();
                lastStatus=value; if(connected!=null) connected(value);
            }};
            while (!stop.IsCancellationRequested) {
                bool resync=false;
                try {
                    using (var pipe=OpenPipe())
                    using (stop.Register(pipe.Dispose)) {
                        await pipe.ConnectAsync(1000,stop).ConfigureAwait(false);
                        if (Environment.OSVersion.Platform==PlatformID.Win32NT) CheckWindowsPeer(pipe);
                        resync=await ReadSession(pipe,known,archived,status,stop).ConfigureAwait(false);
                    }
                } catch (Exception ex) when (ex is IOException || ex is TimeoutException || ex is UnauthorizedAccessException ||
                           ex is ObjectDisposedException || ex is OperationCanceledException || ex is Win32Exception ||
                           ex is SerializationException || ex is XmlException || ex is InvalidDataException || ex is FormatException) {
                    // A missing server, interrupted stream, or invalid frame leaves the local fallback in charge.
                }
                if (stop.IsCancellationRequested) return;
                if (online.ElapsedMilliseconds>=30000) failures=0;
                int retry=RetryDelay(failures,resync);
                failures=Math.Min(failures+1,7);
                status(false);
                try { await Task.Delay(retry,stop).ConfigureAwait(false); } catch (OperationCanceledException) { return; }
            }
        }
        internal static int RetryDelay(int failures,bool resync) {
            return Math.Min(30000,(resync ? 300 : 1000) << Math.Min(failures,7));
        }

        NamedPipeClientStream OpenPipe() {
            if (Environment.OSVersion.Platform==PlatformID.Win32NT) return new NamedPipeClientStream(".",pipeName,
                PipeDirection.InOut,PipeOptions.Asynchronous,TokenImpersonationLevel.Identification);
#if NETCOREAPP
            // .NET's Unix named-pipe transport checks the connected socket's UID for this option.
            return new NamedPipeClientStream(".",pipeName,PipeDirection.InOut,PipeOptions.Asynchronous|PipeOptions.CurrentUserOnly);
#else
            throw new PlatformNotSupportedException();
#endif
        }

        [DllImport("kernel32.dll",SetLastError=true)] static extern bool GetNamedPipeServerProcessId(SafePipeHandle pipe,out uint id);
        [DllImport("kernel32.dll",SetLastError=true)] static extern bool ProcessIdToSessionId(uint process,out uint session);
        [DllImport("kernel32.dll",SetLastError=true)] static extern SafeFileHandle OpenProcess(uint access,bool inherit,uint process);
        [DllImport("advapi32.dll",SetLastError=true)] static extern bool OpenProcessToken(SafeFileHandle process,uint access,out SafeFileHandle token);
        static void CheckWindowsPeer(NamedPipeClientStream pipe) {
#if NET5_0_OR_GREATER
            if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException();
#endif
            uint peer,peerSession,selfSession;
            using(var self=Process.GetCurrentProcess()) {
                if (!GetNamedPipeServerProcessId(pipe.SafePipeHandle,out peer) || !ProcessIdToSessionId(peer,out peerSession) ||
                    !ProcessIdToSessionId((uint)self.Id,out selfSession)) throw new Win32Exception();
            }
            if(peerSession!=selfSession) throw new UnauthorizedAccessException();
            using (var process=OpenProcess(0x1000,false,peer)) { // PROCESS_QUERY_LIMITED_INFORMATION
                SafeFileHandle token;
                if(process.IsInvalid || !OpenProcessToken(process,0x0008,out token)) throw new Win32Exception(); // TOKEN_QUERY
                using(token) using(var server=new WindowsIdentity(token.DangerousGetHandle())) using(var client=WindowsIdentity.GetCurrent()) {
                    if (client.User==null || !client.User.Equals(server.User)) throw new UnauthorizedAccessException();
                }
            }
        }

        async Task<bool> ReadSession(NamedPipeClientStream pipe,HashSet<Guid> known,HashSet<Guid> archived,
                                     Action<bool> status,CancellationToken stop) {
            string request=Guid.NewGuid().ToString("D"), client=null;
            var followed=new HashSet<Guid>();
            using(var lifetime=CancellationTokenSource.CreateLinkedTokenSource(stop))
            using(lifetime.Token.Register(pipe.Dispose)) {
                var token=lifetime.Token;
                lifetime.CancelAfter(5000);
                await Send(pipe,new Envelope {type="request",requestId=request,sourceClientId="initializing-client",version=0,
                    method="initialize",parameters=new Parameters{clientType="shiba-peek"}},token).ConfigureAwait(false);
                while (!token.IsCancellationRequested) {
                    var message=await Receive(pipe,token).ConfigureAwait(false);
                    string type=StringField(message,"type"), method=StringField(message,"method");
                    if (client==null && type=="response" && StringField(message,"requestId")==request) {
                        client=StringField(ObjectField(message,"result"),"clientId");
                        if (method!="initialize" || StringField(message,"resultType")!="success" || string.IsNullOrEmpty(client))
                            throw new InvalidDataException("Invalid initialization response");
                        lifetime.CancelAfter(Timeout.Infinite);
                        status(true);
                        // The native fallback can discover chats while IPC is down. Re-read it at each handshake.
                        var seeds=initialTargets==null ? new Guid[0] : initialTargets() ?? new Guid[0];
                        archived.IntersectWith(seeds);
                        foreach(var seed in seeds) if(seed!=Guid.Empty && !archived.Contains(seed))
                            await Follow(pipe,client,seed,followed,token).ConfigureAwait(false);
                        foreach(var target in known) await Follow(pipe,client,target,followed,token).ConfigureAwait(false);
                    } else if (type=="client-discovery-request") {
                        string id=StringField(message,"requestId");
                        if (!string.IsNullOrEmpty(id)) await Send(pipe,new Envelope{type="client-discovery-response",requestId=id,
                            response=new Discovery{canHandle=false}},token).ConfigureAwait(false);
                    } else if (type=="broadcast") {
                        var values=ObjectField(message,"params");
                        Guid id;
                        if (values==null || !Guid.TryParse(StringField(values,"conversationId"),out id) || id==Guid.Empty) continue;
                        string host=StringField(values,"hostId");
                        if(host!=null && host!="local") {
                            // Only relay what the connected desktop already broadcasts; never follow a remote chat.
                            if(client!=null && remoteBroadcast!=null && host.StartsWith("remote-ssh-discovered:",StringComparison.Ordinal) &&
                               (method=="thread-stream-state-changed" || method=="thread-archived" || method=="thread-unarchived")) {
                                token.ThrowIfCancellationRequested();
                                remoteBroadcast(method,values);
                            }
                            continue;
                        }
                        if (method==FollowMethod) {
                            object following;
                            if (host!="local" || archived.Contains(id) || !values.TryGetValue("following",out following) || !Equals(following,true)) continue;
                            known.Add(id);
                            if(client!=null) await Follow(pipe,client,id,followed,token).ConfigureAwait(false);
                        } else if (client!=null) {
                            switch(method) {
                                case "thread-archived":
                                    if(host!="local")continue;
                                    archived.Add(id);known.Remove(id);followed.Remove(id);break;
                                case "thread-unarchived":
                                    if(host!="local")continue;
                                    archived.Remove(id);break;
                                case "thread-stream-state-changed": case "thread-read-state-changed":
                                    if(host==null && !followed.Contains(id))continue;
                                    break;
                                default: continue;
                            }
                            token.ThrowIfCancellationRequested();
                            if (!broadcast(method,values)) return true;
                        }
                    }
                }
                return false;
            }
        }

        static Task Follow(Stream pipe,string client,Guid target,HashSet<Guid> followed,CancellationToken token) {
            if (!followed.Add(target)) return Task.CompletedTask;
            return Send(pipe,new Envelope{type="broadcast",sourceClientId=client,version=1,method=FollowMethod,
                parameters=new Parameters{conversationId=target.ToString("D"),hostId="local",following=true}},token);
        }

        [DataContract] sealed class Envelope {
            [DataMember] public string type;
            [DataMember(EmitDefaultValue=false)] public string requestId,sourceClientId,method;
            [DataMember(EmitDefaultValue=false)] public int? version;
            [DataMember(Name="params",EmitDefaultValue=false)] public Parameters parameters;
            [DataMember(EmitDefaultValue=false)] public Discovery response;
        }
        [DataContract] sealed class Parameters {
            [DataMember(EmitDefaultValue=false)] public string clientType,conversationId,hostId;
            [DataMember(EmitDefaultValue=false)] public bool following;
        }
        [DataContract] sealed class Discovery { [DataMember] public bool canHandle; }

        static Dictionary<string,object> ObjectField(Dictionary<string,object> row,string key) {
            object value;return row!=null && row.TryGetValue(key,out value)?value as Dictionary<string,object>:null;
        }
        static string StringField(Dictionary<string,object> row,string key) {
            object value;return row!=null && row.TryGetValue(key,out value)?value as string:null;
        }
        static async Task Send(Stream stream,Envelope value,CancellationToken token) {
            using(var frame=new MemoryStream()) {
                frame.Position=4;
                new DataContractJsonSerializer(typeof(Envelope)).WriteObject(frame,value);
                var bytes=frame.GetBuffer();int length=checked((int)frame.Length)-4;
                for(int i=0;i<4;i++)bytes[i]=(byte)(length>>(8*i));
                await stream.WriteAsync(bytes,0,length+4,token).ConfigureAwait(false);
            }
        }
        static async Task ReadFully(Stream stream,byte[] buffer,CancellationToken token) {
            for(int offset=0;offset<buffer.Length;) {
                int count=await stream.ReadAsync(buffer,offset,buffer.Length-offset,token).ConfigureAwait(false);
                if(count==0) throw new EndOfStreamException();
                offset+=count;
            }
        }
        static async Task<Dictionary<string,object>> Receive(Stream stream,CancellationToken token) {
            var header=new byte[4]; await ReadFully(stream,header,token).ConfigureAwait(false);
            int length=header[0]|header[1]<<8|header[2]<<16|header[3]<<24;
            if(length<1 || length>MaxFrame) throw new InvalidDataException("Invalid desktop frame length");
            // A partial frame must only allocate for bytes actually delivered, not its advertised size.
            var chunk=new byte[Math.Min(length,64*1024)];
            using (var payload=new MemoryStream(chunk.Length)) {
                for(int left=length;left>0;) {
                    int count=await stream.ReadAsync(chunk,0,Math.Min(left,chunk.Length),token).ConfigureAwait(false);
                    if(count==0) throw new EndOfStreamException();
                    payload.Write(chunk,0,count);left-=count;
                }
                payload.Position=0;
                var quota=new XmlDictionaryReaderQuotas{MaxDepth=256,MaxStringContentLength=MaxFrame,MaxArrayLength=MaxFrame};
                using(var reader=JsonReaderWriterFactory.CreateJsonReader(payload,quota)) {
                    reader.MoveToContent();
                    var message=ReadValue(reader) as Dictionary<string,object>;
                    if(message==null || reader.MoveToContent()!=XmlNodeType.None) throw new InvalidDataException("Expected one desktop message");
                    return message;
                }
            }
        }
        // Both targets use the framework JSON reader. Preserve nested IPC patches as ordinary CLR objects and arrays.
        static object ReadValue(XmlDictionaryReader reader) {
            string kind=reader.GetAttribute("type");
            if(kind=="object" || kind=="array") {
                var fields=kind=="object" ? new Dictionary<string,object>(StringComparer.Ordinal):null;
                var items=fields==null ? new List<object>():null;
                bool empty=reader.IsEmptyElement;reader.ReadStartElement();
                if(!empty) {
                    while(reader.MoveToContent()==XmlNodeType.Element) {
                        string key=reader.NamespaceURI=="item" ? reader.GetAttribute("item") : reader.LocalName;
                        var value=ReadValue(reader);
                        if(fields!=null) fields[key]=value; else items.Add(value);
                    }
                    reader.ReadEndElement();
                }
                return fields!=null ? (object)fields : items.ToArray();
            }
            string text=reader.ReadElementContentAsString();
            if(kind=="null")return null;
            if(kind=="string")return text;
            if(kind=="boolean")return bool.Parse(text);
            if(kind!="number")throw new InvalidDataException("Invalid desktop JSON value");
            long integer; decimal fixedPoint; double floating;
            if(long.TryParse(text,NumberStyles.AllowLeadingSign,CultureInfo.InvariantCulture,out integer))
                return integer>=int.MinValue && integer<=int.MaxValue ? (object)(int)integer : integer;
            if(decimal.TryParse(text,NumberStyles.Float,CultureInfo.InvariantCulture,out fixedPoint))return fixedPoint;
            if(double.TryParse(text,NumberStyles.Float,CultureInfo.InvariantCulture,out floating) && !double.IsInfinity(floating) && !double.IsNaN(floating))return floating;
            throw new InvalidDataException("Invalid desktop JSON number");
        }
    }
}
