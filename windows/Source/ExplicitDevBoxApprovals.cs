using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net.WebSockets;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Xml;

namespace ShibaPeek {
    // The caller supplies one alias explicitly chosen by the user and cancels when consent or the live connection ends.
    internal static class ExplicitDevBoxApprovals {
        static readonly Entry[] Empty = new Entry[0];
#if NETFRAMEWORK
        static readonly object ProxyStartLock = new object();
#endif
        internal static bool ValidAlias(string alias) => alias != null && Regex.IsMatch(alias, @"\A[A-Za-z0-9][A-Za-z0-9._-]{0,252}\z");

        internal static ProcessStartInfo StartInfo(string alias) {
            if (!ValidAlias(alias)) throw new ArgumentException("Invalid selected SSH alias", "alias");
            string system = Environment.Is64BitOperatingSystem && !Environment.Is64BitProcess
                ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "Sysnative")
                : Environment.SystemDirectory;
            return new ProcessStartInfo {
                FileName=Path.Combine(system,"OpenSSH","ssh.exe"), UseShellExecute=false, CreateNoWindow=true,
                RedirectStandardInput=true, RedirectStandardOutput=true, RedirectStandardError=true,
                Arguments="-T -o BatchMode=yes -o StrictHostKeyChecking=yes -o UpdateHostKeys=no -o ClearAllForwardings=yes " +
                    "-o ForwardAgent=no -o ForwardX11=no -o PermitLocalCommand=no -o ControlMaster=no -o ControlPath=none " +
                    "-o ConnectTimeout=5 -o ConnectionAttempts=1 -o ServerAliveInterval=5 -o ServerAliveCountMax=2 -- " +
                    alias + " codex app-server proxy"
            };
        }

        internal static Process StartProxy(ProcessStartInfo info) {
#if NETFRAMEWORK
            // Framework autoflushes a StreamWriter using Console.InputEncoding during
            // Process.Start, before the binary protocol can access the underlying pipe.
            lock (ProxyStartLock) {
                var previous = Console.InputEncoding;
                if (previous.CodePage != Encoding.UTF8.CodePage || previous.GetPreamble().Length == 0)
                    return Process.Start(info);
                // Same Windows code page. Restore the caller's encoding as soon as the pipe exists.
                Console.InputEncoding = new UTF8Encoding(false);
                try { return Process.Start(info); }
                finally { Console.InputEncoding = previous; }
            }
#else
            info.StandardInputEncoding = new UTF8Encoding(false);
            return Process.Start(info);
#endif
        }

        internal static Task RunAsync(string userSelectedAlias, Action<IReadOnlyList<Entry>,bool> snapshot, CancellationToken token) {
            if (snapshot==null) throw new ArgumentNullException("snapshot");
            var info=StartInfo(userSelectedAlias);
            return Task.Run(async () => {
                int delay=2;
                while (!token.IsCancellationRequested) {
                    try {
                        using (var process=StartProxy(info))
                            await ObserveProcess(userSelectedAlias,process,(rows,ready)=>{delay=2;snapshot(rows,ready);},token).ConfigureAwait(false);
                    } catch (Exception ex) when (ex is IOException || ex is Win32Exception || ex is OperationCanceledException ||
                        ex is UnauthorizedAccessException || ex is InvalidOperationException || ex is WebSocketException ||
                        ex is SerializationException || ex is XmlException || ex is ObjectDisposedException || ex is InvalidDataException) { }
                    if (token.IsCancellationRequested) break;
                    snapshot(Empty,false);
                    try { await Task.Delay(TimeSpan.FromSeconds(delay),token).ConfigureAwait(false); }
                    catch (OperationCanceledException) { break; }
                    delay=Math.Min(60,delay*2);
                }
            });
        }

        internal static async Task ObserveProcess(string alias, Process process, Action<IReadOnlyList<Entry>,bool> snapshot, CancellationToken token) {
            var errors=process.StandardError.BaseStream;
            Action stop=()=> {
                try { if (!process.HasExited) process.Kill(); } catch (InvalidOperationException) {} catch (Win32Exception) {}
            };
            using (token.Register(stop)) {
                // Discard diagnostics and avoid waiting for a descendant that inherited the error handle.
                var drain=errors.CopyToAsync(Stream.Null);
                try {
                    await ObserveAsync(alias,process.StandardOutput.BaseStream,process.StandardInput.BaseStream,snapshot,stop,token).ConfigureAwait(false);
                } finally {
                    stop();
                    errors.Dispose();
                    try { if (await Task.WhenAny(drain,Task.Delay(500)).ConfigureAwait(false)==drain) await drain.ConfigureAwait(false); }
                    catch (IOException) {} catch (ObjectDisposedException) {}
                }
            }
        }

        internal static async Task ObserveAsync(string alias, Stream input, Stream output, Action<IReadOnlyList<Entry>,bool> snapshot,
                                                 Action interrupt, CancellationToken stop) {
            if (!ValidAlias(alias)) throw new ArgumentException("Invalid selected SSH alias", "alias");
            var transport=new DevBoxProxyStream(input,output);
            using (var timeout=CancellationTokenSource.CreateLinkedTokenSource(stop))
            using (timeout.Token.Register(interrupt)) {
                timeout.CancelAfter(12000);
                using (var wire=await transport.OpenAsync(timeout.Token).ConfigureAwait(false)) {
                    var api=new ProxyCatalog(wire);
                    await api.Initialize(timeout.Token).ConfigureAwait(false);
                    while (!stop.IsCancellationRequested) {
                        timeout.CancelAfter(12000);
                        var rows=await api.LoadedApprovals(alias,timeout.Token).ConfigureAwait(false);
                        timeout.CancelAfter(Timeout.Infinite);
                        stop.ThrowIfCancellationRequested();
                        snapshot(rows,true);
                        await Task.Delay(2000,stop).ConfigureAwait(false);
                    }
                }
            }
        }

        [DataContract] sealed class Client {
            [DataMember] public string name="shiba-peek-status";
            [DataMember] public string version="1";
        }
        [DataContract] sealed class Capabilities { [DataMember] public bool experimentalApi=true; }
        [DataContract] sealed class Params {
            [DataMember(EmitDefaultValue=false)] public Client clientInfo;
            [DataMember(EmitDefaultValue=false)] public Capabilities capabilities;
            [DataMember(EmitDefaultValue=false)] public string cursor;
            [DataMember(EmitDefaultValue=false)] public int limit;
            [DataMember(EmitDefaultValue=false)] public string[] includedThreadIds;
            [DataMember(EmitDefaultValue=false)] public bool? archived,currentAccountOnly,useStateDbOnly;
        }
        [DataContract] sealed class Request {
            [DataMember] public string method;
            [DataMember(EmitDefaultValue=false)] public int? id;
            [DataMember(Name="params",EmitDefaultValue=false)] public Params parameters;
        }
        [DataContract] sealed class Response<T> where T:class {
            [DataMember] public string method {get;set;}
            [DataMember] public string id {get;set;}
            [DataMember] public T result {get;set;}
        }
        [DataContract] sealed class Page<T> {
            [DataMember] public T[] data {get;set;}
            [DataMember] public string nextCursor {get;set;}
        }
        [DataContract] sealed class RemoteStatus {
            [DataMember] public string type {get;set;}
            [DataMember] public string[] activeFlags {get;set;}
        }
        [DataContract] sealed class RemoteThread {
            [DataMember] public string id {get;set;}
            [DataMember] public string name {get;set;}
            [DataMember] public RemoteStatus status {get;set;}
        }
        [DataContract] sealed class Initialized { }

        sealed class ProxyCatalog {
            readonly WebSocket wire;
            readonly byte[] chunk=new byte[8192];
            int sequence;
            internal ProxyCatalog(WebSocket wire) { this.wire=wire; }

            async Task Send(Request request,CancellationToken stop) {
                using (var payload=new MemoryStream()) {
                    new DataContractJsonSerializer(typeof(Request)).WriteObject(payload,request);
                    await wire.SendAsync(new ArraySegment<byte>(payload.GetBuffer(),0,(int)payload.Length),WebSocketMessageType.Text,true,stop).ConfigureAwait(false);
                }
            }
            async Task<T> Call<T>(string method,Params parameters,CancellationToken stop) where T:class {
                int id=++sequence;
                await Send(new Request { method=method,id=id,parameters=parameters },stop).ConfigureAwait(false);
                var serializer=new DataContractJsonSerializer(typeof(Response<T>));
                while (true) {
                    using (var payload=new MemoryStream()) {
                        WebSocketReceiveResult part;
                        do {
                            part=await wire.ReceiveAsync(new ArraySegment<byte>(chunk),stop).ConfigureAwait(false);
                            if (part.MessageType!=WebSocketMessageType.Text || payload.Length+part.Count>2*1024*1024) throw new InvalidDataException();
                            payload.Write(chunk,0,part.Count);
                        } while (!part.EndOfMessage);
                        payload.Position=0;
                        var response=(Response<T>)serializer.ReadObject(payload);
                        if (response==null) throw new InvalidDataException();
                        if (response.method!=null || response.id!=id.ToString(System.Globalization.CultureInfo.InvariantCulture)) continue;
                        return response.result ?? throw new InvalidDataException("Status request unavailable");
                    }
                }
            }
            internal async Task Initialize(CancellationToken stop) {
                await Call<Initialized>("initialize",new Params { clientInfo=new Client(), capabilities=new Capabilities() },stop).ConfigureAwait(false);
                await Send(new Request { method="initialized" },stop).ConfigureAwait(false);
            }
            internal async Task<IReadOnlyList<Entry>> LoadedApprovals(string alias,CancellationToken stop) {
                var cursors=new HashSet<string>();
                var rows=new Dictionary<Guid,Entry>();
                string cursor=null;
                do {
                    var page=await Call<Page<string>>("thread/loaded/list",new Params {limit=50,cursor=cursor},stop).ConfigureAwait(false);
                    if (page.data==null || page.data.Length>50) throw new InvalidDataException();
                    var ids=new HashSet<Guid>();
                    foreach (var value in page.data) {
                        Guid id;
                        if (!Guid.TryParseExact(value,"D",out id) || id==Guid.Empty) throw new InvalidDataException();
                        ids.Add(id);
                    }
                    if (ids.Count>0) {
                        var filter=new Params { includedThreadIds=ids.Select(i=>i.ToString("D")).ToArray(),limit=100,archived=false,currentAccountOnly=true,useStateDbOnly=true };
                        var details=await Call<Page<RemoteThread>>("thread/list",filter,stop).ConfigureAwait(false);
                        if (details.data==null || details.data.Length>ids.Count || !string.IsNullOrEmpty(details.nextCursor)) throw new InvalidDataException();
                        foreach (var item in details.data) {
                            Guid id;
                            if (item==null || !Guid.TryParseExact(item.id,"D",out id) || !ids.Contains(id)) throw new InvalidDataException();
                            if (item.status?.type!="active" || item.status.activeFlags==null || !item.status.activeFlags.Contains("waitingOnApproval")) continue;
                            string title=Activity.Title(item.name,alias);
                            if (title.Length>160) title=title.Substring(0,char.IsHighSurrogate(title[159])?159:160);
                            rows[id]=new Entry { Id=id,State=State.Approval,Title=title.Length>0?title:alias,HostId="remote-ssh-discovered:"+alias };
                        }
                    }
                    cursor=page.nextCursor;
                    if (!string.IsNullOrEmpty(cursor) && (cursor.Length>4096 || cursors.Count>=100 || !cursors.Add(cursor))) throw new InvalidDataException();
                } while (!string.IsNullOrEmpty(cursor));
                return rows.Values.ToArray();
            }
        }
    }
}
