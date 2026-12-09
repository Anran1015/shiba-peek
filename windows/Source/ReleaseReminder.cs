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
        readonly Func<Version,Action<Func<string>>,CancellationToken,Task> install;
        readonly Action quit;
        readonly DispatcherTimer timer = new DispatcherTimer();
        readonly CancellationTokenSource lifetime = new CancellationTokenSource();
        internal Action<UsageAction> RecordUsage;
        bool disposed, busy, confirmingInstall;
        enum Feedback { Ready, Checking, Preparing, Current, CheckFailed, InstallFailed, Installing }
        Feedback feedback;
        Func<string> progressTitle;

        internal ReleaseReminder(Window owner, string keyPath) : this(owner, keyPath, ReleaseFeed.Latest,
            ReleaseInstaller.StageAndStart, () => Application.Current.Shutdown()) { }
        internal ReleaseReminder(Window owner, string keyPath, Func<CancellationToken,Task<Version>> query,
            Func<Version,Action<Func<string>>,CancellationToken,Task> install, Action quit) {
            this.keyPath = keyPath; this.install = install; this.quit = quit;
            var args = Environment.GetCommandLineArgs().Skip(1).ToArray();
            if (ReleaseInstaller.IsRestart(args) && args[0] == "--update-failed") feedback = Feedback.InstallFailed;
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
            checks = new ReleaseChecks(ReleaseFeed.InstalledProductVersion, last, seen, async token => {
                var result = await query(token);
                if (result != null && !disposed && !confirmingInstall) RecordUsage?.Invoke(busy ? UsageAction.Check : UsageAction.AutoCheck);
                return result;
            }, Save, v => { if (!busy) feedback = Feedback.Ready; RefreshRow(); }, dismissed);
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
            if (!busy && feedback == Feedback.Current) feedback = Feedback.Ready;
            RefreshLanguage(menu);
        }
        internal void RefreshLanguage(ContextMenu menu) {
            row = new MenuItem { StaysOpenOnClick = true };
            row.Click += async (sender, e) => await Activate(((MenuItem)sender).Tag as Version);
            RefreshRow();
            menu.Items.Add(row);
        }
        void Status(Feedback state) { feedback = state; RefreshRow(); }
        async Task Activate(Version selected) {
            if (disposed || busy) return;
            busy = true;
            confirmingInstall = selected != null;
            timer.Stop();
            try {
                Status(selected == null ? Feedback.Checking : Feedback.Preparing);
                var result = await checks.Check(DateTime.UtcNow, true);
                if (disposed) return;
                if (result == CheckResult.Failed) { Status(Feedback.CheckFailed); return; }
                if (!checks.HasNewer) { Status(Feedback.Current); return; }
                // Checking never installs. A click on an existing update installs the latest stable build.
                if (selected == null || checks.LastNotified < selected) { Status(Feedback.Ready); return; }
                await install(checks.LastNotified, title => {
                    progressTitle = title;
                    Status(Feedback.Installing);
                }, lifetime.Token);
                if (!disposed) { RecordUsage?.Invoke(UsageAction.Update); quit(); }
            } catch (Exception) {
                if (!disposed) Status(Feedback.InstallFailed);
            } finally { confirmingInstall = false; busy = false; if (!disposed) { RefreshRow(); Schedule(); } }
        }
        void RefreshRow() {
            if (row == null) return;
            bool update = checks.HasNewer;
            var state = update && !busy && feedback == Feedback.Current ? Feedback.Ready : feedback;
            string title;
            switch (state) {
                case Feedback.Checking: title = PetLanguage.Text("Checking for updates…", "正在检查更新…"); break;
                case Feedback.Preparing: title = PetLanguage.Text("Preparing update…", "正在准备更新…"); break;
                case Feedback.Current: title = PetLanguage.Text("Up to date", "已是最新版本"); break;
                case Feedback.CheckFailed: title = PetLanguage.Text("Check failed. Click to retry", "检查失败，点击重试"); break;
                case Feedback.InstallFailed: title = PetLanguage.Text("Update failed. Click to retry", "更新失败，点击重试"); break;
                case Feedback.Installing: title = progressTitle(); break;
                default:
                    title = update ? PetLanguage.Text("Update to v", "更新到 v") + checks.LastNotified.ToString(3)
                                   : PetLanguage.Text("Check for updates", "检查更新");
                    break;
            }
            row.Header = title;
            row.Tag = update && !busy && (state == Feedback.Ready || state == Feedback.InstallFailed) ? checks.LastNotified : null;
            row.IsEnabled = !busy;
            row.Icon = update && !busy ? new Ellipse { Width = 7, Height = 7, Fill = Brushes.Crimson } : null;
            AutomationProperties.SetName(row, row.Icon != null ? title + PetLanguage.Text(", update available", "，有可用更新") : title);
        }
        public void Dispose() {
            if (disposed) return;
            disposed = true; timer.Stop(); checks.Dispose(); lifetime.Cancel(); lifetime.Dispose();
        }
    }
}
