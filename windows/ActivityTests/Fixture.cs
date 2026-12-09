using System;
using System.IO;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using ShibaPeek;

internal static class Fixture {
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    delegate int Progress(IntPtr context);
    [DllImport("winsqlite3.dll",CallingConvention=CallingConvention.Cdecl)]
    static extern void sqlite3_progress_handler(IntPtr db,int instructions,Progress callback,IntPtr context);

    // Signal only after SQLite has actually executed instructions. A short query can
    // finish before Windows fires a millisecond timer, even when cancellation is correct.
    static void CancelDuringQuery(string home,CancellationTokenSource cancel) {
        using(var db=new Database(Path.Combine(home,"state_5.sqlite"),cancel.Token))
        using(var executing=new ManualResetEventSlim()) {
            var handle=(IntPtr)typeof(Database).GetField("handle",BindingFlags.Instance|BindingFlags.NonPublic).GetValue(db);
            Progress progress=_=>{executing.Set();return 0;};
            sqlite3_progress_handler(handle,100,progress,IntPtr.Zero);
            var worker=Task.Run(()=>{executing.Wait();cancel.Cancel();});
            try {
                db.Rows("WITH RECURSIVE seq(n) AS (VALUES(0) UNION ALL SELECT n+1 FROM seq WHERE n<100000000) SELECT sum(n) FROM seq");
                throw new InvalidOperationException("In-flight SQLite read returned a result after cancellation");
            } finally {
                executing.Set();worker.GetAwaiter().GetResult();
                sqlite3_progress_handler(handle,0,null,IntPtr.Zero);
                GC.KeepAlive(progress);
            }
        }
    }

    static void Main(string[] args) {
        if(!RuntimeInformation.IsOSPlatform(OSPlatform.Windows)) {
            NativeLibrary.SetDllImportResolver(typeof(Activity).Assembly,(name,asm,paths)=>name=="winsqlite3.dll"
                ? NativeLibrary.Load(RuntimeInformation.IsOSPlatform(OSPlatform.OSX)?"/usr/lib/libsqlite3.dylib":"libsqlite3.so.0") : IntPtr.Zero);
        }
        string saved=Path.Combine(args[0],"fixture-only-reminders.json");
        var ledger=new CompletionLedger();
        var retained=new Dictionary<Guid,Entry>();
        var lastPresented=new Entry[0];bool cardVisible=false;
        var cache=new Activity.QuestionCache();
        var copilot=new CopilotActivityReader();
        string command;
        while((command=Console.ReadLine())!=null) {
            using(var cancel=new CancellationTokenSource()) {
                if(command=="cancel")cancel.Cancel();
                try {
                    if(command=="copilot" || command=="copilot-cancel") {
                        if(command=="copilot-cancel")cancel.Cancel();
                        var snapshot=copilot.Read(Path.Combine(Path.GetDirectoryName(args[0]),"copilot"),cancel.Token);
                        Console.WriteLine(JsonSerializer.Serialize(new{snapshot.Connected,Entries=snapshot.Entries.Select(e=>new {
                            Id=e.Id.ToString("D"),e.Title,State=e.State.ToString(),Link=TaskSource.Copilot.SessionLink(e.Id)})}));
                        continue;
                    }
                    if(command=="sources") {
                        var id=Guid.NewGuid();
                        bool valid=TaskSources.Restore(null,1)==TaskSource.Codex && TaskSources.Restore(null,0)==TaskSource.Off &&
                            TaskSources.Restore("off",1)==TaskSource.Off && TaskSources.Restore("bogus",1)==TaskSource.Off &&
                            TaskSources.Restore("copilot",1)==TaskSource.Copilot && TaskSource.Copilot.SessionLink(id)=="ghapp://sessions/"+id &&
                            TaskSource.Codex.SessionLink(id)=="codex://threads/"+id && TaskSource.Off.SessionLink(id)==null;
                        Console.WriteLine(JsonSerializer.Serialize(new{valid}));continue;
                    }
                    if(command=="cancel-during")CancelDuringQuery(args[0],cancel);
                    if(command=="restart" || command=="offline") {
                        ledger=CompletionLedger.Restore(File.Exists(saved)?File.ReadAllText(saved):null);
                        cardVisible=false;retained.Clear();
                    }
                    var data=command=="offline" ? new Activity() : Activity.Read(args[0],cache,cancel.Token);
                    if(new[]{"visible","restart","open","card","hidden","close","offline","old-view"}.Contains(command)) {
                        bool changed=ledger.Observe(data,DateTimeOffset.UtcNow.ToUnixTimeMilliseconds());
                        if(command=="close" || command=="hidden"){cardVisible=false;retained.Clear();}
                        if(command=="open")cardVisible=true;
                        if(command=="old-view")changed=ledger.Acknowledge(lastPresented)||changed;
                        var badge=ledger.Display(data);
                        if(cardVisible){
                            var view=CompletionLedger.ForOpenCard(badge,retained.Values);
                            var shown=view.Entries.Where(row=>row.State==State.Done).ToArray();
                            if(shown.Length>0)lastPresented=shown;
                            if(ledger.Acknowledge(shown)) {
                                changed=true;foreach(var row in shown)retained[row.Id]=row;
                            }
                            data=command=="visible" ? ledger.Display(data) : view;
                        }else data=badge;
                        if(changed)File.WriteAllText(saved,ledger.Serialize());
                    }
                    Console.WriteLine(JsonSerializer.Serialize(new{data.Connected,data.Attention,Pending=ledger.PendingCount, Entries=data.Entries.Select(e=>new {Id=e.Id.ToString("D"),e.Title,State=e.State.ToString()})}));
                } catch(OperationCanceledException) { Console.WriteLine("{\"canceled\":true}"); }
            }
        }
    }
}
