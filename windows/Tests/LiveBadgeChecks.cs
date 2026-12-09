using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using Microsoft.Win32;

internal static class LiveBadgeChecks {
    const BindingFlags Members=BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic;
    static void Until(Window pet, Func<bool> test, string condition) {
        Console.WriteLine("Live badge: " + condition);
        var timer=Stopwatch.StartNew();
        while (!test()) {
            if (timer.ElapsedMilliseconds > 7000) throw new Exception("Codex live badge: " + condition);
            pet.Dispatcher.Invoke(new Action(() => {}), DispatcherPriority.ApplicationIdle);
            Thread.Sleep(10);
        }
    }
    internal static void Verify(Assembly app) {
        string name="shiba-badge-" + Guid.NewGuid().ToString("N");
        string root=Directory.CreateDirectory(Path.Combine(Path.GetTempPath(), name)).FullName;
        string prefs=@"Software\ShibaPeek\Tests\" + name;
        string oldCodex=Environment.GetEnvironmentVariable("CODEX_HOME");
        string oldCopilot=Environment.GetEnvironmentVariable("COPILOT_HOME");
        Window pet=null;
        try {
            Environment.SetEnvironmentVariable("CODEX_HOME",root);
            Environment.SetEnvironmentVariable("COPILOT_HOME",root);
            using (var key=Registry.CurrentUser.CreateSubKey(prefs)) key.SetValue("releaseLastCheckUtc", DateTime.UtcNow.ToString("O"));
            using (var server=new NamedPipeServerStream(name,PipeDirection.InOut,1,PipeTransmissionMode.Byte,PipeOptions.Asynchronous,32768,32768)) {
                var type=app.GetType("ShibaPeek.PetWindow",true);
                pet=(Window)Activator.CreateInstance(type,Members,null,new object[]{prefs,null,name},null);
                var sign=(TextBlock)type.GetField("sign",Members).GetValue(pet);
                var select=type.GetMethod("SetTaskSource",Members);
                Action<string> source=value=>select.Invoke(pet,new[]{Enum.Parse(select.GetParameters()[0].ParameterType,value)});
                var json=new JavaScriptSerializer();
                pet.Show();
                var handshake=Task.Run(async ()=> {
                    await server.WaitForConnectionAsync();
                    using (var reader=new BinaryReader(server,Encoding.UTF8,true)) {
                        int length=reader.ReadInt32();
                        if (length<=0 || length>8192) throw new IOException("Invalid fixture handshake");
                        return json.Deserialize<Dictionary<string,object>>(Encoding.UTF8.GetString(reader.ReadBytes(length)));
                    }
                });
                source("Codex");
                Until(pet,()=>handshake.IsCompleted,"waiting for initialized WPF subscription");
                handshake.GetAwaiter().GetResult();
                // The client also writes subscription messages after the handshake. Keep the
                // server reading so neither direction can block while WPF dispatches a callback.
                var drain=server.CopyToAsync(Stream.Null);
                Action<object> send=value=>{
                    var data=Encoding.UTF8.GetBytes(json.Serialize(value));
                    var write=Task.Run(()=>{
                        using (var writer=new BinaryWriter(server,Encoding.UTF8,true)) {writer.Write(data.Length);writer.Write(data);}
                    });
                    Until(pet,()=>write.IsCompleted,"delivering a fixture frame");
                    write.GetAwaiter().GetResult();
                };
                send(new {type="response",requestId=handshake.Result["requestId"],method="initialize",resultType="success",result=new{clientId="fixture"}});
                Action<Guid,int,object> publish=(id,revision,state)=>send(new {type="broadcast",method="thread-stream-state-changed",
                    @params=new {hostId="local",conversationId=id,change=new {type="snapshot",revision,conversationState=state}}});
                var first=Guid.NewGuid();var second=Guid.NewGuid();
                publish(first,1,new {title="Approval fixture",threadRuntimeStatus=new {type="active",activeFlags=new[]{"waitingOnApproval"}}});
                Until(pet,()=>sign.Text=="1","an approval arrives without a database");
                publish(second,1,new {title="Running fixture",threadRuntimeStatus=new {type="active"}});
                publish(first,2,new {title="Approved fixture",hasUnreadTurn=true,threadRuntimeStatus=new {type="idle"},turnHistory=new {
                    history=new {entitiesByKey=new {one=new {turnId="one",status="completed",turnCompletedAtMs=DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()}}}}});
                Until(pet,()=>sign.Text=="✓","a completion takes priority over another running task");
                type.GetMethod("OpenCard",Members).Invoke(pet,null);
                Until(pet,()=>sign.Text=="···","viewing the completed task restores the running badge");
                // The selected host emits full snapshots independently of the local desktop stream.
                var entryType=app.GetType("ShibaPeek.Entry",true);
                Action<Guid[]> remote=ids=>{
                    var array=Array.CreateInstance(entryType, ids.Length);
                    for (int i=0;i<ids.Length;i++) {
                        var entry=Activator.CreateInstance(entryType,true);
                        entryType.GetField("Id").SetValue(entry,ids[i]);
                        entryType.GetField("HostId").SetValue(entry,"remote-ssh-discovered:devbox");
                        entryType.GetField("Title").SetValue(entry,"Remote fixture");
                        var status=entryType.GetField("State");status.SetValue(entry,Enum.Parse(status.FieldType,"Approval"));
                        array.SetValue(entry,i);
                    }
                    type.GetMethod("OnRemoteApprovals",Members).Invoke(pet,new object[]{array,true});
                };
                remote(new[]{first}); Until(pet,()=>sign.Text=="1","pending remote approval when observer starts late");
                remote(new[]{first,second}); Until(pet,()=>sign.Text=="2","two remote approvals");
                remote(new[]{second}); Until(pet,()=>sign.Text=="1","only the resolved remote task disappears");
                remote(new Guid[0]); Until(pet,()=>sign.Text=="···","empty host snapshot leaves local running task visible");
                remote(new[]{first});
                Console.WriteLine("Live badge: switching to Copilot");
                source("Copilot");
                Until(pet,()=>sign.Text=="–","switching sources drops the Codex subscription");
                Until(pet,()=>drain.IsCompleted,"the source switch closes the desktop pipe");
                try { drain.GetAwaiter().GetResult(); } catch (IOException) { /* closed by the client */ }
                source("Off");
                if (sign.Text!="") throw new Exception("Turning off task status must hide the badge");
            }
        } finally {
            if (pet!=null) pet.Close();
            Environment.SetEnvironmentVariable("CODEX_HOME",oldCodex);
            Environment.SetEnvironmentVariable("COPILOT_HOME",oldCopilot);
            Registry.CurrentUser.DeleteSubKeyTree(prefs,false);
            Directory.Delete(root,true);
        }
    }
}
