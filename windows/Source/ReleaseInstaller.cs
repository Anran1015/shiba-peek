using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;

namespace ShibaPeek {
    // The helper is a copy of the running executable. It lives beside the staged files so that
    // Windows releases the installed EXE and DLLs before replacement. No elevated process runs.
    internal static class ReleaseInstaller {
        const string Prefix = ".shiba-update-";
        internal const string AppMutex = @"Local\ShibaPeek.Windows.Preview";
        static string Signal(string id, string kind) { return @"Local\ShibaPeek.Update." + id + "." + kind; }
        static string Folder(string root, string id) { return Path.Combine(root, Prefix + id); }
        static bool IsId(string text) { Guid id; return Guid.TryParseExact(text, "N", out id); }
        static string CurrentExe { get { return Path.GetFullPath(Assembly.GetExecutingAssembly().Location); } }
        static Process Start(string file, string args) {
            return Process.Start(new ProcessStartInfo { FileName = file, Arguments = args, WorkingDirectory = Path.GetDirectoryName(file), UseShellExecute = false });
        }
        static bool Wait(EventWaitHandle signal, Process process, int seconds, CancellationToken token) {
            var elapsed = Stopwatch.StartNew();
            do {
                token.ThrowIfCancellationRequested();
                if (signal.WaitOne(100)) return true;
                if (process.HasExited) return false;
            } while (elapsed.Elapsed < TimeSpan.FromSeconds(seconds));
            return false;
        }
        internal static async Task StageAndStart(Version version, Action<Func<string>> progress, CancellationToken cancellation) {
            ReleasePackage.RequireUpgrade(ReleaseFeed.InstalledProductVersion, version, version);
            string root = Path.GetDirectoryName(CurrentExe), id = Guid.NewGuid().ToString("N"), work = Folder(root, id);
            ReleasePackage.NoLinks(work);
            Directory.CreateDirectory(work);
            bool handedOff = false;
            try {
                using (var limit = CancellationTokenSource.CreateLinkedTokenSource(cancellation)) {
                    limit.CancelAfter(TimeSpan.FromMinutes(3));
                    var token = limit.Token;
                    progress(() => PetLanguage.Text("Downloading update…", "正在下载更新…"));
                    using (var client = ReleaseAssets.Client(TimeSpan.FromMinutes(2))) {
                        await ReleaseAssets.Download(client, version, ReleaseFeed.Checksums, Path.Combine(work, ReleaseFeed.Checksums), 128 * 1024, token);
                        await ReleaseAssets.Download(client, version, ReleaseFeed.WindowsZip, Path.Combine(work, ReleaseFeed.WindowsZip), 160L * 1024 * 1024, token);
                    }
                    progress(() => PetLanguage.Text("Verifying update…", "正在验证更新…"));
                    var helper = Path.Combine(work, "update-helper.exe");
                    File.Copy(CurrentExe, helper);
                    if (File.Exists(CurrentExe + ".config")) File.Copy(CurrentExe + ".config", helper + ".config");
                    using (var ready = new EventWaitHandle(false, EventResetMode.ManualReset, Signal(id, "ready")))
                    using (var go = new EventWaitHandle(false, EventResetMode.ManualReset, Signal(id, "go")))
                    using (var parent = Process.GetCurrentProcess())
                    using (var process = Start(helper, "--apply-release " + id + " " + version.ToString(3) + " " + parent.Id)) {
                        try {
                            if (!await Task.Run(() => Wait(ready, process, 60, token))) throw new InvalidDataException("The package could not be verified.");
                            token.ThrowIfCancellationRequested();
                            progress(() => PetLanguage.Text("Restarting…", "正在重新启动…"));
                            go.Set(); handedOff = true;
                        } finally {
                            // Before the go signal the helper can only be inspecting our staging directory.
                            if (!handedOff && !process.HasExited) { process.Kill(); await Task.Run(() => process.WaitForExit(5000)); }
                        }
                    }
                }
            } finally { if (!handedOff) TryRemove(work); }
        }
        internal static void ApplyAsHelper(string[] args, Action<string> report) {
            if (args.Length != 4 || !IsId(args[1])) return;
            string id = args[1], work = Path.GetDirectoryName(CurrentExe);
            if (!String.Equals(Path.GetFileName(CurrentExe), "update-helper.exe", StringComparison.OrdinalIgnoreCase) ||
                !String.Equals(Path.GetFileName(work), Prefix + id, StringComparison.Ordinal)) return;
            string root = Path.GetDirectoryName(work), exe = Path.Combine(root, "ShibaPeek.exe"), fresh = Path.Combine(work, "new");
            var selected = ReleaseFeed.ParseVersion(args[2]); int pid;
            if (selected == null || !Int32.TryParse(args[3], NumberStyles.None, CultureInfo.InvariantCulture, out pid)) return;
            bool stopped = false;
            try {
                ReleasePackage.NoLinks(work); ReleasePackage.NoLinks(exe);
                using (var parent = Process.GetProcessById(pid))
                using (var ready = EventWaitHandle.OpenExisting(Signal(id, "ready")))
                using (var go = EventWaitHandle.OpenExisting(Signal(id, "go"))) {
                    if (!String.Equals(parent.MainModule.FileName, exe, StringComparison.OrdinalIgnoreCase)) return;
                    string checksums = Path.Combine(work, ReleaseFeed.Checksums), zip = Path.Combine(work, ReleaseFeed.WindowsZip);
                    ReleasePackage.NoLinks(checksums); ReleasePackage.NoLinks(zip);
                    var manifest = new FileInfo(checksums);
                    if (manifest.Length > 128 * 1024 || new FileInfo(zip).Length > 160L * 1024 * 1024 || Directory.Exists(fresh)) throw new InvalidDataException();
                    using (var archive = File.OpenRead(zip)) {
                        ReleasePackage.VerifyHash(archive, File.ReadAllText(checksums));
                        var files = ReleasePackage.Extract(archive, fresh);
                        var candidate = ReleasePackage.VersionOf(Path.Combine(fresh, "ShibaPeek.exe"));
                        ReleasePackage.RequireUpgrade(ReleasePackage.VersionOf(exe), selected, candidate);
                        ready.Set();
                        if (!go.WaitOne(TimeSpan.FromSeconds(15)) || !parent.WaitForExit(30000)) return;
                        stopped = true;
                        using (var appLock = new Mutex(false, AppMutex)) {
                            // Another launch can win while the old process is exiting.
                            try { if (!appLock.WaitOne(0)) return; } catch (AbandonedMutexException) { }
                            bool ownsLock = true;
                            try {
                                ReleasePackage.RequireUpgrade(ReleasePackage.VersionOf(exe), selected, candidate);
                                ReleasePackage.Apply(root, fresh, Path.Combine(work, "backup"), files, () => {
                                    appLock.ReleaseMutex(); ownsLock = false;
                                    RestartAndConfirm(exe, id);
                                });
                            } finally { if (ownsLock) appLock.ReleaseMutex(); }
                        }
                    }
                }
                stopped = false;
                File.WriteAllText(Path.Combine(work, "cleanup.ready"), "");
            } catch (Exception failure) {
                if (!stopped) return;
                if (!(failure is AggregateException)) {
                    try {
                        File.WriteAllText(Path.Combine(work, "cleanup.ready"), "");
                        using (Start(exe, "--update-failed " + id)) { }
                        return;
                    } catch (Exception) { }
                }
                report(PetLanguage.Text("Update failed. Backup location: ", "更新未能完成。备份位置：") + work);
            }
        }
        static void RestartAndConfirm(string exe, string id) {
            using (var confirmed = new EventWaitHandle(false, EventResetMode.ManualReset, Signal(id, "running")))
            using (var child = Start(exe, "--update-started " + id)) {
                if (Wait(confirmed, child, 35, CancellationToken.None)) return;
                if (!child.HasExited) { child.Kill(); child.WaitForExit(10000); }
                throw new IOException("The updated app did not finish starting.");
            }
        }
        internal static bool IsRestart(string[] args) {
            return args.Length == 2 && IsId(args[1]) && (args[0] == "--update-started" || args[0] == "--update-failed");
        }
        internal static void WindowReady(string[] args) {
            if (!IsRestart(args)) return;
            if (args[0] == "--update-started") {
                try { using (var signal = EventWaitHandle.OpenExisting(Signal(args[1], "running"))) signal.Set(); }
                catch (WaitHandleCannotBeOpenedException) { return; }
            }
            string work = Folder(Path.GetDirectoryName(CurrentExe), args[1]);
            Task.Run(async () => {
                bool finished = false;
                for (int attempt = 0; attempt < 30; attempt++) {
                    await Task.Delay(1000).ConfigureAwait(false);
                    finished = finished || File.Exists(Path.Combine(work, "cleanup.ready"));
                    if (finished && TryRemove(work)) return;
                }
            });
        }
        static bool TryRemove(string work) {
            try {
                if (!Directory.Exists(work)) return true;
                // Reject links before recursing, including links inside the temporary workspace.
                DeleteTree(work); return true;
            } catch (IOException) { return false; } catch (UnauthorizedAccessException) { return false; }
        }
        static void DeleteTree(string dir) {
            ReleasePackage.NoLinks(dir);
            foreach (var child in Directory.GetFileSystemEntries(dir)) {
                var attr = File.GetAttributes(child);
                if ((attr & FileAttributes.ReparsePoint) != 0) throw new IOException("Linked update workspace.");
                if ((attr & FileAttributes.Directory) != 0) DeleteTree(child); else File.Delete(child);
            }
            Directory.Delete(dir);
        }
    }
}
