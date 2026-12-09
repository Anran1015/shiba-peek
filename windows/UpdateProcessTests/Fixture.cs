using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Threading;
using ShibaPeek;

// A real locked EXE stands in for the portable pet in a disposable Windows folder.
internal static class Fixture {
    static int Main(string[] args) {
        string exe=Assembly.GetExecutingAssembly().Location, root=Path.GetDirectoryName(exe);
        if (args.Length != 0 && args[0] == "--apply-release") {
            ReleaseInstaller.ApplyAsHelper(args, text => Console.Error.WriteLine(text)); return 0;
        }
        using (var app = new Mutex(false,ReleaseInstaller.AppMutex)) {
            try { if (!app.WaitOne(0)) return 1; } catch (AbandonedMutexException) { }
            try {
                if (ReleaseInstaller.IsRestart(args)) {
                    if (args[0] == "--update-started" && File.Exists(Path.Combine(root,"simulate-failed-launch"))) return 10;
                    ReleaseInstaller.WindowReady(args);
                    File.WriteAllText(Path.Combine(root,"result.txt"),args[0] + " " + ReleaseFeed.InstalledProductVersion);
                    // Keep the new app around while it acknowledges startup and cleans up the old helper.
                    for (int i=0;i<100 && Directory.Exists(Path.Combine(root,".shiba-update-"+args[1]));i++) Thread.Sleep(100);
                    return 0;
                }
                string id=Guid.NewGuid().ToString("N"), work=Path.Combine(root,".shiba-update-"+id);
                Directory.CreateDirectory(work);
                File.Copy(exe,Path.Combine(work,"update-helper.exe"));
                foreach (var name in new[]{ReleaseFeed.WindowsZip,ReleaseFeed.Checksums}) File.Copy(Path.Combine(root,"incoming",name),Path.Combine(work,name));
                using (var ready = new EventWaitHandle(false,EventResetMode.ManualReset,@"Local\ShibaPeek.Update."+id+".ready"))
                using (var go = new EventWaitHandle(false,EventResetMode.ManualReset,@"Local\ShibaPeek.Update."+id+".go"))
                using (var self=Process.GetCurrentProcess())
                using (var helper=Process.Start(new ProcessStartInfo(Path.Combine(work,"update-helper.exe"),"--apply-release "+id+" 2.0.0 "+self.Id) {UseShellExecute=false})) {
                    if (!ready.WaitOne(TimeSpan.FromSeconds(30))) return 2;
                    go.Set(); Thread.Sleep(200);
                    if (ReleasePackage.VersionOf(exe)!=new Version(1,0,0)) return 3;
                    return 0;
                }
            } finally {app.ReleaseMutex();}
        }
    }
}
