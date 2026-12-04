using System;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Threading;
using ShibaPeek;

internal static class Fixture {
    static void Main(string[] args) {
        if(!RuntimeInformation.IsOSPlatform(OSPlatform.Windows)) {
            NativeLibrary.SetDllImportResolver(typeof(Activity).Assembly,(name,asm,paths)=>name=="winsqlite3.dll"
                ? NativeLibrary.Load(RuntimeInformation.IsOSPlatform(OSPlatform.OSX)?"/usr/lib/libsqlite3.dylib":"libsqlite3.so.0") : IntPtr.Zero);
        }
        var cache=new Activity.QuestionCache();string command;
        while((command=Console.ReadLine())!=null) {
            using(var cancel=new CancellationTokenSource()) {
                if(command=="cancel")cancel.Cancel();
                if(command=="cancel-during")cancel.CancelAfter(1);
                try {
                    var data=Activity.Read(args[0],cache,cancel.Token);
                    Console.WriteLine(JsonSerializer.Serialize(new{data.Connected,data.Attention, Entries=data.Entries.Select(e=>new {Id=e.Id.ToString("D"),e.Title,State=e.State.ToString()})}));
                } catch(OperationCanceledException) { Console.WriteLine("{\"canceled\":true}"); }
            }
        }
    }
}
