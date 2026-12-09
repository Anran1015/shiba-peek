using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;

namespace ShibaPeek {
    internal sealed class ReleaseStar : Button {
        internal const double Target = 24;
        readonly ReleaseReminder reminders;
        Version displayed;

        internal ReleaseStar(ReleaseReminder reminders) {
            this.reminders = reminders;
            Width = Height = Target;
            Visibility = Visibility.Collapsed;
            var pin = new Grid { Width = 16, Height = 16 };
            pin.Children.Add(new Ellipse { Fill = new SolidColorBrush(Color.FromRgb(33,102,194)),
                Stroke = Brushes.White, StrokeThickness = 1 });
            pin.Children.Add(new Path { Fill = Brushes.White,
                Data = Geometry.Parse("M8,2.5 L9.6,6.4 13.5,8 9.6,9.6 8,13.5 6.4,9.6 2.5,8 6.4,6.4 Z") });
            var hit = new Grid { Background = new SolidColorBrush(Color.FromArgb(1,0,0,0)) };
            hit.Children.Add(pin);
            Template = new ControlTemplate(typeof(Button)) { VisualTree = new FrameworkElementFactory(typeof(ContentPresenter)) };
            Content = hit;
            Click += (sender,e) => { e.Handled = true; reminders.Dismiss(displayed); };
            Loaded += (sender,e) => { reminders.Changed += Refresh; Refresh(); };
            Unloaded += (sender,e) => reminders.Changed -= Refresh;
            Refresh();
        }
        void Refresh() {
            var next = reminders.Badge;
            if (next == displayed) return;
            displayed = next;
            Visibility = next == null ? Visibility.Collapsed : Visibility.Visible;
            if (next == null) return;
            ToolTip = "有新版本 v" + next.ToString(3) + " · 点一下收起";
            AutomationProperties.SetName(this, "收起新版 v" + next.ToString(3) + " 的提醒");
            if (SystemParameters.ClientAreaAnimation)
                BeginAnimation(OpacityProperty, new DoubleAnimation(0.55, 1, TimeSpan.FromMilliseconds(320)));
        }
    }
}
