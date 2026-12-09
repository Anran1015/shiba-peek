using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Security;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using Microsoft.Win32;

namespace ShibaPeek {
    internal sealed class ReleaseReminder : IDisposable {
        internal event Action Changed;
        internal Version Badge { get { return checks.Badge; } }
        readonly string keyPath;
        readonly ReleaseChecks checks;
        readonly DispatcherTimer timer = new DispatcherTimer();
        bool disposed;

        internal ReleaseReminder(Window owner, string keyPath) {
            this.keyPath = keyPath;
            bool enabled = false;
            DateTime last = DateTime.MinValue;
            Version seen = null, dismissed = null;
            try {
                using (var key = Registry.CurrentUser.OpenSubKey(keyPath)) {
                    if (key != null) {
                        enabled = Equals(key.GetValue("releaseReminders", 0), 1);
                        DateTime.TryParseExact(key.GetValue("releaseLastCheckUtc") as string, "O", CultureInfo.InvariantCulture,
                            DateTimeStyles.RoundtripKind, out last);
                        dismissed = ReleaseFeed.ParseVersion(key.GetValue("releaseLastDismissed") as string);
                        seen = ReleaseFeed.ParseVersion(key.GetValue("releaseLastNotified") as string);
                    }
                }
            } catch (Exception e) when (RegistryError(e)) { }
            checks = new ReleaseChecks(ReleaseFeed.InstalledProductVersion, enabled, last, seen, ReleaseFeed.Latest, Save, v => Changed?.Invoke(), dismissed);
            timer.Tick += async (s,e) => { timer.Stop(); await checks.Check(DateTime.UtcNow); Schedule(); };
            owner.Loaded += (s,e) => Schedule();
            owner.Closed += (s,e) => Dispose();
        }
        static bool RegistryError(Exception e) { return e is IOException || e is UnauthorizedAccessException || e is SecurityException; }
        bool Save(ReleaseChecks value) {
            try {
                using (var key = Registry.CurrentUser.CreateSubKey(keyPath)) {
                    key.SetValue("releaseReminders", value.Enabled ? 1 : 0);
                    key.SetValue("releaseLastCheckUtc", value.LastCheckUtc.ToString("O", CultureInfo.InvariantCulture));
                    if (value.LastDismissed != null) key.SetValue("releaseLastDismissed", value.LastDismissed.ToString(3));
                    if (value.LastNotified != null) key.SetValue("releaseLastNotified", value.LastNotified.ToString(3));
                }
                return true;
            } catch (Exception e) when (RegistryError(e)) { return false; }
        }
        void Schedule() {
            timer.Stop();
            if (disposed || !checks.Enabled) return;
            var delay = checks.UntilNext(DateTime.UtcNow);
            timer.Interval = delay > TimeSpan.Zero ? delay : TimeSpan.FromMilliseconds(1);
            timer.Start();
        }
        internal void AddTo(ContextMenu menu) {
            var toggle = new MenuItem { Header = "提醒我有新版本", IsCheckable = true, IsChecked = checks.Enabled };
            toggle.Click += async (s,e) => {
                timer.Stop();
                var pending = checks.SetEnabled(!checks.Enabled, DateTime.UtcNow);
                toggle.IsChecked = checks.Enabled;
                Changed?.Invoke();
                await pending; Schedule();
            };
            menu.Items.Add(toggle);
            if (checks.HasNewer) {
                var version = checks.LastNotified;
                var link = new MenuItem { Header = "查看新版本 " + version.ToString(3) };
                link.Click += (s,e) => Open(version);
                menu.Items.Add(link);
            }
        }
        internal void Dismiss(Version version) {
            checks.Dismiss(version);
            Changed?.Invoke();
        }
        static void Open(Version version) {
            try { Process.Start(new ProcessStartInfo(ReleaseFeed.Page(version).AbsoluteUri) { UseShellExecute = true }); }
            catch (Win32Exception) { }
            catch (InvalidOperationException) { }
        }
        public void Dispose() {
            disposed = true; timer.Stop(); checks.Dispose();
        }
    }
}
