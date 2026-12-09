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
using System.Windows.Automation;
using System.Windows.Media;
using System.Windows.Shapes;

namespace ShibaPeek {
    internal sealed class ReleaseReminder : IDisposable {
        MenuItem row;
        readonly string keyPath;
        readonly ReleaseChecks checks;
        readonly DispatcherTimer timer = new DispatcherTimer();
        bool disposed;

        internal ReleaseReminder(Window owner, string keyPath) {
            this.keyPath = keyPath;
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
            checks = new ReleaseChecks(ReleaseFeed.InstalledProductVersion, last, seen, ReleaseFeed.Latest, Save, v => RefreshRow(), dismissed);
            timer.Tick += async (s,e) => { timer.Stop(); await checks.Check(DateTime.UtcNow); Schedule(); };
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
                }
                return true;
            } catch (Exception e) when (RegistryError(e)) { return false; }
        }
        void Schedule() {
            timer.Stop();
            if (disposed || ReleaseFeed.InstalledProductVersion == null) return;
            var delay = checks.UntilNext(DateTime.UtcNow);
            timer.Interval = delay > TimeSpan.Zero ? delay : TimeSpan.FromMilliseconds(1);
            timer.Start();
        }
        internal void AddTo(ContextMenu menu) {
            row = new MenuItem();
            row.Click += (sender, e) => {
                var version = checks.HasNewer ? checks.LastNotified : null;
                var page = version == null ? new Uri("https://github.com/Anran1015/shiba-peek/releases") : ReleaseFeed.Page(version);
                try {
                    Process.Start(new ProcessStartInfo(page.AbsoluteUri) { UseShellExecute = true });
                    if (version != null) checks.Dismiss(version);
                    RefreshRow();
                } catch (Win32Exception) { }
                catch (InvalidOperationException) { }
            };
            RefreshRow();
            menu.Items.Add(row);
        }
        void RefreshRow() {
            if (row == null) return;
            string title = checks.HasNewer ? "查看新版 v" + checks.LastNotified.ToString(3) : "版本更新";
            bool unread = checks.Badge != null;
            row.Header = title;
            row.Icon = unread ? new Ellipse { Width = 7, Height = 7, Fill = Brushes.Crimson } : null;
            AutomationProperties.SetName(row, unread ? title + "，未读" : title);
        }
        public void Dispose() {
            disposed = true; timer.Stop(); checks.Dispose();
        }
    }
}
