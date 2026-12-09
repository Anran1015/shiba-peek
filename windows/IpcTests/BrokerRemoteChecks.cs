using System;
using System.Collections.Generic;
using System.IO.Pipes;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using ShibaPeek;

internal static class BrokerRemoteChecks {
    const string A="remote-ssh-discovered:box-a", B="remote-ssh-discovered:box-b";
    static Dictionary<string,object> Map(params object[] entries) {
        var values=new Dictionary<string,object>();
        for(int i=0;i<entries.Length;i+=2) values.Add((string)entries[i],entries[i+1]);
        return values;
    }
    static void Check(bool success,string detail) {
        if(!success) throw new InvalidOperationException("Remote broker approvals: "+detail);
    }
    static void StateChange(BrokerRemoteApprovals model,string host,Guid id,object change) {
        model.Apply("thread-stream-state-changed",Map("hostId",host,"conversationId",id.ToString(),"change",change));
    }
    static void Snapshot(BrokerRemoteApprovals model,string host,Guid id,long revision,object state) {
        StateChange(model,host,id,Map("type","snapshot","revision",revision,"conversationState",state));
    }
    static object Waiting(string title) {
        return Map("title",title,"threadRuntimeStatus",Map("type","active","activeFlags",new[]{"waitingOnApproval"}));
    }
    static object Edit(string op,object value,params object[] path) { return Map("op",op,"value",value,"path",path); }
    static void Patch(BrokerRemoteApprovals model,string host,Guid id,long revision,long basis,params object[] edits) {
        StateChange(model,host,id,Map("type","patches","revision",revision,"baseRevision",basis,"patches",edits));
    }
    internal static async Task Run() {
        var model=new BrokerRemoteApprovals();var id=Guid.NewGuid();var other=Guid.NewGuid();
        Snapshot(model,A,id,1,Waiting("Box A"));Snapshot(model,B,id,5,Waiting("Box B"));
        Snapshot(model,"local",id,2,Waiting("local"));Snapshot(model,"remote-ssh-discovered:../box-a",id,2,Waiting("invalid"));
        Check(model.Rows().Count==2 && model.Rows()[0].HostId==A && model.Rows()[1].Title=="Box B","same GUID on different hosts");
        Patch(model,A,id,2,1,Edit("remove",null,"threadRuntimeStatus","activeFlags",0));
        Check(model.Rows().Single().HostId==B,"completion of one host does not clear another");
        Snapshot(model,A,other,1,Map("requests",new object[]{Map("method","input/requestUserInput","params",Map("text","unused"))}));
        Check(model.Rows().Count==1,"ordinary questions do not add approval rows");
        Patch(model,A,other,2,1,Edit("add",Map("method","item/fileChange/requestApproval","params",Map("text","ignored")),"requests","-"));
        Patch(model,A,other,3,2,Edit("replace","Branch fixture","name"),Edit("add",Map("private","ignored"),"turnHistory"));
        Check(model.Rows().Any(e=>e.Id==other && e.Title=="Branch fixture"),"request-only approval and title patches");
        Patch(model,A,other,4,3,Edit("replace","input/requestUserInput","requests",1,"method"));
        Check(model.Rows().Count==1,"request method replacement clears the last approval");
        Patch(model,B,id,7,6,Edit("replace","Unknown revision","title"));
        Check(model.Rows().Count==0,"discontinuous deltas retire unknown status");
        Snapshot(model,B,id,4,Waiting("stale"));Check(model.Rows().Count==0,"stale snapshot cannot reinstate old approvals");
        Snapshot(model,B,id,7,Waiting("fresh"));Check(model.Rows().Single().Title=="fresh","same-revision full snapshot restores a missing base");
        Patch(model,B,id,8,7,Edit("add",Map("subAgent",Map("thread_spawn","fixture")),"source"));
        Check(model.Rows().Count==0,"subagent approval is excluded");
        Snapshot(model,B,id,9,Waiting("fresh"));
        model.Apply("thread-archived",Map("hostId",B,"conversationId",id.ToString()));
        Snapshot(model,B,id,10,Waiting("archived"));Check(model.Rows().Count==0,"archive blocks later status");
        model.Apply("thread-unarchived",Map("hostId",B,"conversationId",id.ToString()));
        Snapshot(model,B,id,1,Waiting("restored"));Snapshot(model,A,id,3,Waiting("active box"));
        model.RetainHosts(new[]{"box-a"});Check(model.Rows().Single().Title=="active box","removing a host clears its rows");
        var wrong=(Dictionary<string,object>)Waiting("wrong host");wrong["hostId"]=B;
        Snapshot(model,A,id,4,wrong);Check(model.Rows().Count==0,"nested host identity mismatch withdraws a row");
        long elapsed=0;var timed=new BrokerRemoteApprovals(()=>elapsed);
        Snapshot(timed,A,id,1,Waiting("first"));Snapshot(timed,B,id,1,Waiting("second"));
        elapsed=BrokerRemoteApprovals.LeaseMilliseconds-1;
        Patch(timed,A,id,2,1,Edit("replace","renewed","title"));
        Snapshot(timed,B,id,1,Waiting("duplicate"));
        elapsed++;
        Check(timed.Rows().Single().HostId==A,"new revisions renew only that chat; a replay cannot renew the lease");
        elapsed+=BrokerRemoteApprovals.LeaseMilliseconds;
        Patch(timed,A,id,3,2,Edit("replace","orphan delta","title"));
        Check(timed.Rows().Count==0,"a silent host becomes unknown; even a new delta cannot use its expired base");
        Snapshot(timed,A,id,3,Waiting("confirmed again"));Check(timed.Rows().Single().Title=="confirmed again","fresh snapshot after lease expiry");
        await Wire();
        Console.WriteLine("Passed passive remote broker approvals, independent hosts, deltas, archive, lease expiry and disconnect cleanup.");
    }
    static async Task Wire() {
        var model=new BrokerRemoteApprovals();
        var seen=new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var cleared=new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        string name="shiba-passive-"+Guid.NewGuid().ToString("N").Substring(0,16);
        using(var stop=new CancellationTokenSource(10000)) {
            var client=new CodexDesktopStream(name,null,connected=>{
                if(!connected) {model.Reset();if(seen.Task.IsCompleted) cleared.TrySetResult(model.Rows().Count==0);}
            },(m,p)=>{throw new InvalidOperationException("Remote event leaked into local projection");},(m,p)=>{
                model.Apply(m,p);seen.TrySetResult(model.Rows().Single().HostId==A);
            });
            Task run;
            using(var pipe=new NamedPipeServerStream(name,PipeDirection.InOut,1,PipeTransmissionMode.Byte,PipeOptions.Asynchronous)) {
                run=client.RunAsync(stop.Token);
                await pipe.WaitForConnectionAsync(stop.Token);
                string request=await TransportChecks.ReadJson(pipe);
                string requestId=System.Text.RegularExpressions.Regex.Match(request,"\"requestId\":\"([0-9a-f-]+)\"").Groups[1].Value;
                Check(Guid.TryParse(requestId,out _),"received the fixture initialize request");
                await TransportChecks.WriteJson(pipe,"{\"type\":\"response\",\"method\":\"initialize\",\"requestId\":\""+requestId+"\",\"resultType\":\"success\",\"result\":{\"clientId\":\"observer\"}}");
                await TransportChecks.WriteJson(pipe,"{\"type\":\"broadcast\",\"method\":\"thread-stream-state-changed\",\"params\":{\"hostId\":\""+A+"\",\"conversationId\":\""+Guid.NewGuid()+"\",\"change\":{\"type\":\"snapshot\",\"revision\":1,\"conversationState\":{\"requests\":[{\"method\":\"execCommandApproval\"}]}}}}");
                Check(await Task.WhenAny(seen.Task,Task.Delay(3000))==seen.Task && await seen.Task,"remote approval arrives on the existing local pipe");
            }
            Check(await Task.WhenAny(cleared.Task,Task.Delay(3000))==cleared.Task && await cleared.Task,"pipe disconnect clears remote approvals");
            stop.Cancel();await run;
        }
    }
}
