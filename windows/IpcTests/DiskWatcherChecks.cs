using System;
using System.IO;
using System.Threading;
using ShibaPeek;

internal static class DiskWatcherChecks {
    internal static void Verify() {
        var root = Path.Combine(Path.GetTempPath(), "shiba-changes-" + Guid.NewGuid().ToString("N"));
        var events = Path.Combine(root, "shiba-peek", "events");
        using (var observed = new AutoResetEvent(false)) {
            var watcher = new CodexDiskWatcher(root, () => observed.Set());
            try {
                watcher.EnsureWatching();
                Directory.CreateDirectory(root);
                watcher.EnsureWatching();
                File.WriteAllText(Path.Combine(root, "thread_history_1.sqlite-shm"), "ignored");
                if (observed.WaitOne(450)) throw new Exception("A shared-memory write woke the reader");
                File.WriteAllText(Path.Combine(root, "thread_history_1.sqlite-wal"), "fixture");
                if (!observed.WaitOne(3000)) throw new Exception("No notification for a WAL write");
                Directory.CreateDirectory(events);
                watcher.EnsureWatching();
                var pending = Path.Combine(events, "event.tmp");
                File.WriteAllText(pending, "{}");
                File.Move(pending, Path.Combine(events, Guid.NewGuid() + ".json"));
                if (!observed.WaitOne(3000)) throw new Exception("No notification for an atomic hook update");
                watcher.Dispose();
                observed.Reset();
                File.WriteAllText(Path.Combine(root, "state_5.sqlite"), "fixture");
                if (observed.WaitOne(450)) throw new Exception("A stopped watcher published status");
            } finally {
                watcher.Dispose();
                if (Directory.Exists(root)) Directory.Delete(root, true);
            }
        }
        Console.WriteLine("Passed disk-change fallback for SQLite, hook replacement, late directory creation and shutdown.");
    }
}
