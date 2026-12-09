using System;
using System.IO;
using System.Security;
using System.Threading;

namespace ShibaPeek {
    // SQLite and hook notifications are wake-ups. Only Activity.Read interprets their contents.
    internal sealed class CodexDiskWatcher : IDisposable {
        readonly string home;
        readonly Action changed;
        readonly object gate = new object();
        readonly Timer timer;
        FileSystemWatcher databases, hooks;
        bool scheduled, disposed;

        internal CodexDiskWatcher(string home, Action changed) {
            this.home = home;
            this.changed = changed;
            timer = new Timer(Notify, null, Timeout.Infinite, Timeout.Infinite);
        }
        internal void EnsureWatching() {
            lock (gate) {
                if (disposed) return;
                if (databases == null) databases = Watch(home, false);
                if (hooks == null) hooks = Watch(Path.Combine(home, "shiba-peek", "events"), true);
            }
        }
        FileSystemWatcher Watch(string directory, bool hookDirectory) {
            if (!Directory.Exists(directory)) return null;
            FileSystemWatcher watcher = null;
            try {
                watcher = new FileSystemWatcher(directory) {
                    NotifyFilter = NotifyFilters.FileName | NotifyFilters.LastWrite | NotifyFilters.Size
                };
                FileSystemEventHandler onChange = (sender, e) => { if (Relevant(e.Name, hookDirectory)) Schedule(); };
                watcher.Changed += onChange;
                watcher.Created += onChange;
                watcher.Deleted += onChange;
                watcher.Renamed += (sender, e) => {
                    if (Relevant(e.Name, hookDirectory) || Relevant(e.OldName, hookDirectory)) Schedule();
                };
                watcher.Error += (sender, e) => {
                    lock (gate) {
                        if (disposed) return;
                        if (watcher == databases) databases = null;
                        if (watcher == hooks) hooks = null;
                    }
                    watcher.Dispose();
                    Schedule();
                };
                watcher.EnableRaisingEvents = true;
                return watcher;
            } catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException || ex is ArgumentException || ex is SecurityException) {
                if (watcher != null) watcher.Dispose();
                return null;
            }
        }
        static bool Relevant(string name, bool hookDirectory) {
            if (string.IsNullOrEmpty(name)) return false;
            if (hookDirectory) {
                Guid id;
                return name.EndsWith(".json", StringComparison.OrdinalIgnoreCase) && Guid.TryParse(Path.GetFileNameWithoutExtension(name), out id);
            }
            // Reading a SQLite WAL can itself update the shared-memory file.
            if (name.EndsWith("-wal", StringComparison.OrdinalIgnoreCase)) name = name.Substring(0, name.Length - 4);
            return string.Equals(name, "state_5.sqlite", StringComparison.OrdinalIgnoreCase) ||
                   string.Equals(name, "thread_history_1.sqlite", StringComparison.OrdinalIgnoreCase) ||
                   string.Equals(name, ".codex-global-state.sqlite", StringComparison.OrdinalIgnoreCase);
        }
        void Schedule() {
            lock (gate) {
                if (disposed || scheduled) return;
                scheduled = true;
                timer.Change(120, Timeout.Infinite);
            }
        }
        void Notify(object state) {
            lock (gate) {
                if (disposed) return;
                scheduled = false;
            }
            changed();
        }
        public void Dispose() {
            lock (gate) {
                if (disposed) return;
                disposed = true;
            }
            timer.Dispose();
            if (databases != null) databases.Dispose();
            if (hooks != null) hooks.Dispose();
        }
    }
}
