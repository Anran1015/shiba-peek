using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Security;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Threading;
using Microsoft.Win32;

namespace ShibaPeek {
    internal sealed class ReleaseReminder : IDisposable {
        readonly Window owner;
        readonly string keyPath;
        readonly ReleaseChecks checks;
        readonly DispatcherTimer timer = new DispatcherTimer();
        readonly DispatcherTimer dismiss = new DispatcherTimer { Interval = TimeSpan.FromSeconds(15) };
        Popup popup;
        bool disposed;

        internal ReleaseReminder(Window owner, string keyPath) {
            this.owner = owner; this.keyPath = keyPath;
            bool enabled = false;
            DateTime last = DateTime.MinValue;
            Version seen = null;
            try {
                using (var key = Registry.CurrentUser.OpenSubKey(keyPath)) {
                    if (key != null) {
                        enabled = Equals(key.GetValue("releaseReminders", 0), 1);
                        DateTime.TryParseExact(key.GetValue("releaseLastCheckUtc") as string, "O", CultureInfo.InvariantCulture,
                            DateTimeStyles.RoundtripKind, out last);
                        seen = ReleaseFeed.ParseVersion(key.GetValue("releaseLastNotified") as string);
                    }
                }
            } catch (Exception e) when (RegistryError(e)) { }
            checks = new ReleaseChecks(ReleaseFeed.InstalledProductVersion, enabled, last, seen, ReleaseFeed.Latest, Save, Show);
            timer.Tick += async (s,e) => { timer.Stop(); await checks.Check(DateTime.UtcNow); Schedule(); };
            dismiss.Tick += (s,e) => Hide();
            owner.Loaded += (s,e) => Schedule();
            owner.Closed += (s,e) => Dispose();
        }
        static bool RegistryError(Exception e) { return e is IOException || e is UnauthorizedAccessException || e is SecurityException; }
        bool Save(ReleaseChecks value) {
            try {
                using (var key = Registry.CurrentUser.CreateSubKey(keyPath)) {
                    key.SetValue("releaseReminders", value.Enabled ? 1 : 0);
                    key.SetValue("releaseLastCheckUtc", value.LastCheckUtc.ToString("O", CultureInfo.InvariantCulture));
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
                timer.Stop(); Hide();
                var pending = checks.SetEnabled(!checks.Enabled, DateTime.UtcNow);
                toggle.IsChecked = checks.Enabled;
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
        void Show(Version version) {
            if (disposed) return;
            Hide();
            var row = new StackPanel { Orientation = Orientation.Horizontal };
            var link = new Button { Content = "查看新版本 " + version.ToString(3), Padding = new Thickness(7,3,7,3) };
            var close = new Button { Content = "×", ToolTip = "收起新版提醒", Padding = new Thickness(6,3,6,3) };
            link.Click += (s,e) => { Hide(); Open(version); };
            close.Click += (s,e) => Hide();
            row.Children.Add(link); row.Children.Add(close);
            popup = new Popup { PlacementTarget = owner, Placement = PlacementMode.Top, StaysOpen = true, AllowsTransparency = true,
                Child = new Border { Background = Brushes.White, BorderBrush = Brushes.Gainsboro, BorderThickness = new Thickness(1),
                    CornerRadius = new CornerRadius(5), Padding = new Thickness(3), Child = row } };
            popup.IsOpen = true; dismiss.Start();
        }
        static void Open(Version version) {
            try { Process.Start(new ProcessStartInfo(ReleaseFeed.Page(version).AbsoluteUri) { UseShellExecute = true }); }
            catch (Win32Exception) { }
            catch (InvalidOperationException) { }
        }
        void Hide() {
            dismiss.Stop();
            if (popup != null) { popup.IsOpen = false; popup = null; }
        }
        public void Dispose() {
            disposed = true; timer.Stop(); Hide(); checks.Dispose();
        }
    }
}
