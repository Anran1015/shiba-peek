using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using ShibaPeek;

// A fresh, random pipe for each run. These checks do not contact the desktop broker.
internal static class TransportChecks {
    [DataContract] sealed class Message {
        [DataMember] public string type {get;set;}
        [DataMember] public string requestId {get;set;}
        [DataMember] public string sourceClientId {get;set;}
        [DataMember] public string method {get;set;}
        [DataMember] public int? version {get;set;}
        [DataMember(Name="params")] public Parameters parameters {get;set;}
        [DataMember] public Discovery response {get;set;}
    }
    [DataContract] sealed class Parameters {
        [DataMember] public string conversationId {get;set;}
        [DataMember] public string hostId {get;set;}
        [DataMember] public string clientType {get;set;}
        [DataMember] public bool following {get;set;}
    }
    [DataContract] sealed class Discovery { [DataMember] public bool canHandle {get;set;} }
    static void Check(bool ok,string detail) { if(!ok) throw new InvalidOperationException("Desktop IPC: "+detail); }
    static async Task<T> Within<T>(Task<T> task) {
        if(await Task.WhenAny(task,Task.Delay(6000))!=task) throw new TimeoutException("Timed out waiting for isolated pipe");
        return await task;
    }
    static async Task Within(Task task) {
        if(await Task.WhenAny(task,Task.Delay(6000))!=task) throw new TimeoutException("Timed out waiting for isolated pipe");
        await task;
    }
    internal static byte[] Frame(string json) {
        var payload=Encoding.UTF8.GetBytes(json);int n=payload.Length;var frame=new byte[4+n];
        for(int i=0;i<4;i++)frame[i]=(byte)(n>>(8*i));Array.Copy(payload,0,frame,4,n);return frame;
    }
    internal static Task WriteJson(Stream pipe,string json) { var bytes=Frame(json);return pipe.WriteAsync(bytes,0,bytes.Length); }
    static async Task ReadFull(Stream stream,byte[] buffer) {
        int n=0;while(n<buffer.Length) {int read=await stream.ReadAsync(buffer,n,buffer.Length-n);if(read==0) throw new EndOfStreamException();n+=read;}
    }
    internal static async Task<string> ReadJson(Stream stream) {
        var header=new byte[4];await Within(ReadFull(stream,header));int n=header[0]|header[1]<<8|header[2]<<16|header[3]<<24;
        Check(n>0 && n<=1024*1024,"bounded fixture frame length");var payload=new byte[n];await Within(ReadFull(stream,payload));return Encoding.UTF8.GetString(payload);
    }
    static async Task<Message> Read(Stream pipe) {
        using(var bytes=new MemoryStream(Encoding.UTF8.GetBytes(await ReadJson(pipe))))
            return (Message)new DataContractJsonSerializer(typeof(Message)).ReadObject(bytes);
    }
    static NamedPipeServerStream Server(string name) { return new NamedPipeServerStream(name,PipeDirection.InOut,1,PipeTransmissionMode.Byte,PipeOptions.Asynchronous); }
    static async Task<Message> Accept(NamedPipeServerStream server) {
        await Within(server.WaitForConnectionAsync());var request=await Read(server);Guid id;
        Check(request.type=="request" && request.method=="initialize" && request.version==0 && request.sourceClientId=="initializing-client" &&
              Guid.TryParse(request.requestId,out id) && request.parameters.clientType=="shiba-peek","only initialize opens the session with our own identity");return request;
    }
    static string Response(string request,string client) { return "{\"type\":\"response\",\"resultType\":\"success\",\"method\":\"initialize\",\"requestId\":\""+request+"\",\"result\":{\"clientId\":\""+client+"\"}}"; }
    static string Event(string method,Guid id,string extra) { return "{\"type\":\"broadcast\",\"method\":\""+method+"\",\"params\":{\"conversationId\":\""+id.ToString("D")+"\""+extra+"}}"; }
    static string Follow(Guid id,bool enabled=true) {return Event("thread-stream-following-changed",id,",\"hostId\":\"local\",\"following\":"+(enabled?"true":"false"));}
    static async Task<Guid> Followed(Stream pipe,string session) {
        var message=await Read(pipe);
        Check(message.type=="broadcast" && message.method=="thread-stream-following-changed" && message.version==1 &&
            message.sourceClientId==session && message.parameters.following && message.parameters.hostId=="local","read-only follow uses the assigned session identity");return Guid.Parse(message.parameters.conversationId);
    }
    static string UniqueName(){return "shiba-test-"+Guid.NewGuid().ToString("N").Substring(0,16);}

    internal static async Task Run() {
        foreach(var bad in new[]{"../other",@"\\other\pipe\name","",@"sub\other",".."}) {
            bool rejected=false;try {new CodexDesktopStream(bad,null,null,(m,p)=>true);}catch(ArgumentException){rejected=true;}
            Check(rejected,"remote and path-like names rejected");
        }
        Check(CodexDesktopStream.RetryDelay(0,false)==1000 && CodexDesktopStream.RetryDelay(2,false)==4000 &&
              CodexDesktopStream.RetryDelay(40,false)==30000 && CodexDesktopStream.RetryDelay(0,true)==300,
              "bounded backoff for missing/incompatible endpoints");
        string name=UniqueName();var seed=Guid.NewGuid();var early=Guid.NewGuid();var later=Guid.NewGuid();var offline=Guid.NewGuid();
        var states=new List<bool>();var events=new List<string>();var payloadSeen=new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        int reads=0;
        var remoteEvents=new List<string>();
        var stream=new CodexDesktopStream(name,()=>Interlocked.Increment(ref reads)==1 ? new[]{seed,seed} : new[]{seed,offline},on=>{lock(states)states.Add(on);},(method,p)=>{
            lock(events)events.Add(method);
            if(method=="thread-stream-state-changed") {
                var change=(Dictionary<string,object>)p["change"];var values=(object[])change["a key"];
                payloadSeen.TrySetResult(values.Length==5 && (string)values[0]=="雪🐕" && values[1]==null && Equals(values[2],true) &&
                    Equals(values[3],5000000000L) && Equals(values[4],0.125m));
            }
            return method!="thread-read-state-changed";
        },(method,parameters)=>remoteEvents.Add(method+"@"+parameters["hostId"]));
        using(var stop=new CancellationTokenSource()) {
            var loop=stream.RunAsync(stop.Token);
            try {
                using(var bad=Server(name)) {
                    var first=await Accept(bad);
                    await WriteJson(bad,"{\"type\":\"response\",\"requestId\":\""+first.requestId+"\",\"method\":\"initialize\",\"resultType\":\"error\"}");
                    Check(await Within(bad.ReadAsync(new byte[1],0,1))==0,"failed initialize closes the connection");
                }
                using(var server=Server(name)) {
                    var first=await Accept(server);
                    var combined=Frame(Follow(early)).Concat(Frame(Response("wrong-request","wrong-client"))).Concat(Frame(Response(first.requestId,"one"))).ToArray();
                    await server.WriteAsync(combined,0,1);await server.WriteAsync(combined,1,2);await server.WriteAsync(combined,3,combined.Length-3);
                    var sent=new HashSet<Guid>{await Followed(server,"one"),await Followed(server,"one")};
                    Check(sent.SetEquals(new[]{seed,early}),"seed and pre-init discoveries replay only after matching initialize");
                    const string remoteHost=",\"hostId\":\"remote-ssh-discovered:fixture\"";
                    await WriteJson(server,Event("thread-stream-following-changed",later,remoteHost+",\"following\":true"));
                    await WriteJson(server,Event("thread-stream-state-changed",later,remoteHost));
                    await WriteJson(server,Event("thread-archived",later,remoteHost));
                    await WriteJson(server,Event("thread-stream-following-changed",later,",\"hostId\":\"remote\",\"following\":true"));
                    await WriteJson(server,Event("thread-archived",seed,",\"hostId\":\"remote\""));
                    await WriteJson(server,Event("thread-unarchived",seed,",\"hostId\":\"remote\""));
                    await WriteJson(server,Event("thread-archived",seed,""));
                    await WriteJson(server,Event("thread-unarchived",seed,",\"hostId\":\"local\""));
                    await WriteJson(server,Follow(early));await WriteJson(server,Follow(later,false));await WriteJson(server,Follow(later));
                    Check(await Followed(server,"one")==later,"duplicate and false follows generate no traffic");
                    await WriteJson(server,"{\"type\":\"request\",\"method\":\"not-a-subscription\",\"requestId\":\"ignored\"}");
                    await WriteJson(server,"{\"type\":\"client-discovery-request\",\"requestId\":\"d\"}");
                    var discovery=await Read(server);Check(discovery.type=="client-discovery-response" && discovery.requestId=="d" && !discovery.response.canHandle,"declines command handling");
                    var unicode=Frame(Event("thread-stream-state-changed",seed,",\"change\":{\"a key\":[\"雪🐕\",null,true,5000000000,0.125]}"));
                    for(int i=0;i<unicode.Length;i+=7)await server.WriteAsync(unicode,i,Math.Min(7,unicode.Length-i));
                    Check(await Within(payloadSeen.Task),"fragmented UTF-8 snapshot and nested patches retain JSON values");
                    await WriteJson(server,Event("thread-archived",seed,",\"hostId\":\"local\""));await WriteJson(server,Event("thread-read-state-changed",later,""));
                    Check(await Within(server.ReadAsync(new byte[1],0,1))==0,"projection can request a fresh handshake");
                }
                using(var server=Server(name)) {
                    var next=await Accept(server);await WriteJson(server,Response(next.requestId,"two"));
                    var sent=new HashSet<Guid>{await Followed(server,"two"),await Followed(server,"two"),await Followed(server,"two")};
                    Check(sent.SetEquals(new[]{early,later,offline}),"new identity, newly read catalog, no archived seed");
                    await server.WriteAsync(new byte[]{1,0,0,16},0,4); // 256 MiB + 1, no payload.
                    Check(await Within(server.ReadAsync(new byte[1],0,1))==0,"oversized frames close without allocation");
                }
                using(var server=Server(name)) {
                    var final=await Accept(server);await WriteJson(server,Response(final.requestId,"three"));await Followed(server,"three");await Followed(server,"three");await Followed(server,"three");
                    await server.WriteAsync(new byte[]{32,0},0,2); // cancel with a partial inbound header.
                    stop.Cancel();await Within(loop);
                    Check(await Within(server.ReadAsync(new byte[1],0,1))==0,"cancellation closes active pipe");
                }
            } finally { stop.Cancel();await Within(loop); }
        }
        Check(reads==3,"catalog sampled after each successful handshake");
        Check(remoteEvents.SequenceEqual(new[]{"thread-stream-state-changed@remote-ssh-discovered:fixture","thread-archived@remote-ssh-discovered:fixture"}),
            "existing remote broadcasts stay on the separate observer; a remote follow generates no subscription");
        lock(states)Check(states.SequenceEqual(new[]{false,true,false,true,false,true}),"connected/disconnected transitions are sequential");
        lock(events)Check(events.SequenceEqual(new[]{"thread-unarchived","thread-stream-state-changed","thread-archived","thread-read-state-changed"}),"only supported post-initialize broadcasts reach projection");
        using(var stop=new CancellationTokenSource()) {
            var missing=new CodexDesktopStream(UniqueName(),null,null,(m,p)=>true).RunAsync(stop.Token);
            stop.CancelAfter(50);await Within(missing);
        }
        Console.WriteLine("PASS: isolated named-pipe handshake, identities, frame splitting, read-only follow/discovery, archive, resync, invalid frames and cancellation");
    }
}
