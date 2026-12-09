using System;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using ShibaPeek;

internal static class WireProjectionChecks {
    [DataContract] sealed class InitializeRequest {
        [DataMember] public string method { get; set; }
        [DataMember] public string requestId { get; set; }
    }

    static void Check(bool value,string name) {
        if (!value) throw new InvalidOperationException(name);
    }

    internal static async Task Run() {
        // This fixture owns both endpoints. It never uses the production pipe name or reads the user's sessions.
        string pipeName="sp-"+Guid.NewGuid().ToString("N").Substring(0,12);
        var thread=Guid.NewGuid();
        const string title="Fixture 柴犬";
        var projection=new CodexStreamProjection();
        var snapshots=new TaskCompletionSource<Activity>(TaskCreationOptions.RunContinuationsAsynchronously);
        var patches=new TaskCompletionSource<Activity>(TaskCreationOptions.RunContinuationsAsynchronously);
        var archive=new TaskCompletionSource<Activity>(TaskCreationOptions.RunContinuationsAsynchronously);
        var client=new CodexDesktopStream(pipeName,()=>new Guid[0],connected=>{},(method,parameters)=>{
            if (!projection.Apply(method,parameters)) return false;
            var view=projection.Merge(new Activity());
            if (method=="thread-archived") archive.TrySetResult(view);
            else if (!snapshots.Task.IsCompleted) snapshots.TrySetResult(view);
            else patches.TrySetResult(view);
            return true;
        });
        using (var stop=new CancellationTokenSource())
        using (var server=new NamedPipeServerStream(pipeName,PipeDirection.InOut,1,PipeTransmissionMode.Byte,PipeOptions.Asynchronous)) {
            var run=client.RunAsync(stop.Token);
            try {
                await server.WaitForConnectionAsync();
                string intro=await TransportChecks.ReadJson(server);
                InitializeRequest request;
                using (var source=new MemoryStream(Encoding.UTF8.GetBytes(intro)))
                    request=(InitializeRequest)new DataContractJsonSerializer(typeof(InitializeRequest)).ReadObject(source);
                Guid requestId;
                Check(request.method=="initialize" && Guid.TryParse(request.requestId,out requestId),"The fixture receives an initialization request");
                await TransportChecks.WriteJson(server,"{\"type\":\"response\",\"resultType\":\"success\",\"method\":\"initialize\",\"requestId\":\""+request.requestId+"\",\"result\":{\"clientId\":\"fixture-observer\"}}");
                string envelope="{\"type\":\"broadcast\",\"sourceClientId\":\"fixture-owner\",\"version\":13,\"method\":\"thread-stream-state-changed\",\"params\":{\"hostId\":\"local\",\"conversationId\":\""+thread+"\",\"change\":";
                await TransportChecks.WriteJson(server,envelope+"{\"type\":\"snapshot\",\"revision\":1,\"conversationState\":{\"title\":\""+title+"\",\"threadRuntimeStatus\":{\"type\":\"active\"},\"requests\":[]}}}}");
                var row=(await snapshots.Task).Entries.Single();
                Check(row.Id==thread && row.Title==title && row.State==State.Running,"Framed UTF-8 snapshot projects to a real running entry");
                await TransportChecks.WriteJson(server,envelope+"{\"type\":\"patches\",\"baseRevision\":1,\"revision\":2,\"patches\":[{\"op\":\"replace\",\"path\":[\"title\"],\"value\":\"Renamed fixture\"}]}}}");
                row=(await patches.Task).Entries.Single();
                Check(row.Id==thread && row.Title=="Renamed fixture" && row.State==State.Running,"A later frame patches the same entry");
                await TransportChecks.WriteJson(server,"{\"type\":\"broadcast\",\"sourceClientId\":\"fixture-owner\",\"version\":1,\"method\":\"thread-archived\",\"params\":{\"hostId\":\"local\",\"conversationId\":\""+thread+"\"}}");
                Check((await archive.Task).Entries.Count==0,"Archiving via the wire removes the entry");
            } finally {
                stop.Cancel();
                server.Dispose();
                try { await run; } catch (OperationCanceledException) when (stop.IsCancellationRequested) { }
            }
        }
        Console.WriteLine("Passed isolated named-pipe to activity projection: snapshot, patch, archive.");
    }
}
