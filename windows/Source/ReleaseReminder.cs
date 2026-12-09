using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Globalization;
using System.IO;
using System.Security;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using Microsoft.Win32;
using System.Windows.Automation;
using System.Windows.Media;
using System.Windows.Shapes;

namespace ShibaPeek {
    internal sealed class ReleaseReminder : IDisposable {
        MenuItem row;
        readonly string keyPath;
        readonly ReleaseChecks checks;
        readonly Func<Version,Action<string>,CancellationToken,Task> install;
        readonly Action quit;
        readonly DispatcherTimer timer = new DispatcherTimer();
        readonly CancellationTokenSource lifetime = new CancellationTokenSource();
        bool disposed, busy;
        string feedback;

        internal ReleaseReminder(Window owner, string keyPath) : this(owner, keyPath, ReleaseFeed.Latest,
            ReleaseInstaller.StageAndStart, () => Application.Current.Shutdown()) { }
        internal ReleaseReminder(Window owner, string keyPath, Func<CancellationToken,Task<Version>> query,
            Func<Version,Action<string>,CancellationToken,Task> install, Action quit) {
            this.keyPath = keyPath; this.install = install; this.quit = quit;
            var args = Environment.GetCommandLineArgs().Skip(1).ToArray();
            if (ReleaseInstaller.IsRestart(args) && args[0] == "--update-failed") feedback = "更新失败，点击重试";
            DateTime last = DateTime.MinValue;
            Version seen = null, dismissed = null;
            try {
                using (var key = Registry.CurrentUser.OpenSubKey(keyPath)) {
                    if (key != null) {
                        DateTime.TryParseExact(key.GetValue("releaseLastCheckUtc") as string, "O", CultureInfo.InvariantCulture,
                            DateTimeStyles.RoundtripKind, out last);
                        dismissed = ReleaseFeed.ParseVersion(key.GetValue("releaseLastDismissed") as string);
                        seen = ReleaseFeed.ParseVersion(key.GetValue("releaseLastNotified") as string);
                    }
                }
            } catch (Exception e) when (RegistryError(e)) { }
            checks = new ReleaseChecks(ReleaseFeed.InstalledProductVersion, last, seen, query, Save, v => { if (!busy) feedback = null; RefreshRow(); }, dismissed);
            timer.Tick += async (s,e) => { timer.Stop(); await checks.Check(DateTime.UtcNow); RefreshRow(); Schedule(); };
            owner.Loaded += (s,e) => Schedule();
            owner.Closed += (s,e) => Dispose();
        }
        static bool RegistryError(Exception e) { return e is IOException || e is UnauthorizedAccessException || e is SecurityException; }
        bool Save(ReleaseChecks value) {
            try {
                using (var key = Registry.CurrentUser.CreateSubKey(keyPath)) {
                    key.SetValue("releaseLastCheckUtc", value.LastCheckUtc.ToString("O", CultureInfo.InvariantCulture));
                    if (value.LastDismissed != null) key.SetValue("releaseLastDismissed", value.LastDismissed.ToString(3));
                    if (value.LastNotified != null) key.SetValue("releaseLastNotified", value.LastNotified.ToString(3));
                    else key.DeleteValue("releaseLastNotified", false);
                }
                return true;
            } catch (Exception e) when (RegistryError(e)) { return false; }
        }
        void Schedule() {
            timer.Stop();
            if (disposed || busy || ReleaseFeed.InstalledProductVersion == null) return;
            var delay = checks.UntilNext(DateTime.UtcNow);
            timer.Interval = delay > TimeSpan.Zero ? delay : TimeSpan.FromMilliseconds(1);
            timer.Start();
        }
        internal void AddTo(ContextMenu menu) {
            if (!busy && feedback == "已是最新版本") feedback = null;
            row = new MenuItem { StaysOpenOnClick = true };
            row.Click += async (sender, e) => await Activate(((MenuItem)sender).Tag as Version);
            RefreshRow();
            menu.Items.Add(row);
        }
        void Status(string text) { feedback = text; RefreshRow(); }
        async Task Activate(Version selected) {
            if (disposed || busy) return;
            busy = true;
            timer.Stop();
            try {
                Status(selected == null ? "正在检查更新…" : "正在准备更新…");
                var result = await checks.Check(DateTime.UtcNow, true);
                if (disposed) return;
                if (result == CheckResult.Failed) { Status("检查失败，点击重试"); return; }
                if (!checks.HasNewer) { Status("已是最新版本"); return; }
                // Checking never installs. A click on an existing update installs the latest stable build.
                if (selected == null || checks.LastNotified < selected) { Status(null); return; }
                await install(checks.LastNotified, Status, lifetime.Token);
                if (!disposed) quit();
            } catch (Exception) {
                if (!disposed) Status("更新失败，点击重试");
            } finally { busy = false; if (!disposed) { RefreshRow(); Schedule(); } }
        }
        void RefreshRow() {
            if (row == null) return;
            bool update = checks.HasNewer;
            string title = feedback;
            if (title == null || (!busy && update && title == "已是最新版本"))
                title = update ? "更新到 v" + checks.LastNotified.ToString(3) : "检查更新";
            row.Header = title;
            row.Tag = update && !busy && (title.StartsWith("更新到 v", StringComparison.Ordinal) || title == "更新失败，点击重试") ? checks.LastNotified : null;
            row.IsEnabled = !busy;
            row.Icon = update && !busy ? new Ellipse { Width = 7, Height = 7, Fill = Brushes.Crimson } : null;
            AutomationProperties.SetName(row, row.Icon != null ? title + "，有可用更新" : title);
        }
        public void Dispose() {
            if (disposed) return;
            disposed = true; timer.Stop(); checks.Dispose(); lifetime.Cancel(); lifetime.Dispose();
        }
    }
}
