using System;
using System.Collections;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

// Run next to a packaged ShibaPeek.exe and its Heads directory on a disposable Windows runner.
internal static class NapSmoke {
    const BindingFlags Instance = BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance;
    static object Field(object obj, string name) { return obj.GetType().GetField(name, Instance).GetValue(obj); }
    static object Call(object obj, string name, params object[] args) { return obj.GetType().GetMethod(name, Instance).Invoke(obj, args); }
    static void Check(bool ok, string detail) { if (!ok) throw new InvalidOperationException(detail); }

    static void Click(Window window, string title) {
        var menu = window.ContextMenu;
        menu.PlacementTarget = window;
        menu.IsOpen = true;
        try {
            var item = menu.Items.OfType<MenuItem>().Single(i => Equals(i.Header, title));
            item.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent, item));
        } finally { menu.IsOpen = false; }
    }

    static void Tasks(Window window, Assembly app, params string[] states) {
        var activity = Field(window, "activity");
        activity.GetType().GetField("Connected").SetValue(activity, true);
        var rows = (IList)Field(activity, "Entries");
        rows.Clear();
        foreach (var state in states) {
            var entry = Activator.CreateInstance(app.GetType("ShibaPeek.Entry"), true);
            var field = entry.GetType().GetField("State");
            field.SetValue(entry, Enum.Parse(field.FieldType, state));
            rows.Add(entry);
        }
        Call(window, "RefreshBadge");
    }

    static int Frame(Window window) {
        var nap = Field(window, "nap");
        return (int)nap.GetType().GetProperty("Frame").GetValue(nap);
    }

    static void WaitFor(Window window, Func<bool> test, string detail) {
        var elapsed = Stopwatch.StartNew();
        while (!test() && elapsed.ElapsedMilliseconds < 4000) {
            window.Dispatcher.Invoke(new Action(() => {}), DispatcherPriority.ApplicationIdle);
            Thread.Sleep(35);
            Call(window, "RenderDog");
        }
        Check(test(), detail);
    }

    [STAThread] static void Main() {
        var app = Assembly.LoadFrom(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "ShibaPeek.exe"));
        Check(app.GetName().Version == new Version(0, 1, 2, 0), "Wrong Windows executable version");
        var application = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        var window = (Window)Activator.CreateInstance(app.GetType("ShibaPeek.PetWindow"), true);
        try {
            window.Show();
            ((DispatcherTimer)Field(window,"poll")).Stop();
            WaitFor(window, () => !(bool)Field(window,"polling"), "Initial status poll");
            var sign = (TextBlock)Field(window, "sign");
            foreach (var left in new[] {false,true}) foreach (var coat in new[] {"黑柴","黄柴","白柴"}) {
                Click(window, left ? "贴在左边" : "贴在右边");
                Click(window, coat);
                Tasks(window,app,"Running","Done");
                Click(window,"打个盹");
                Check(Frame(window)>0 && sign.Text=="···", "Start nap while working");
                WaitFor(window, () => Frame(window)==8, "Eyes did not close");
                var image = (CroppedBitmap)((Image)Field(window,"fur")).Source;
                string prefix = coat=="黑柴" ? "" : coat=="白柴" ? "white-" : "golden-";
                string sheet = prefix + (left ? "full-nap-left.png" : "full-nap.png");
                Check(Path.GetFileName(((BitmapImage)image.Source).UriSource.LocalPath)==sheet, "Sleep sprite " + sheet);
                Check(image.SourceRect==new Int32Rect(990,189,330,189), "Last closed-eye frame");
                Check(((Image)Field(window,"lids")).Visibility==Visibility.Hidden, "Awake eyes on sleeping dog");
                var marks = (Image)Field(window,"sleepMarks");
                string expectedMarks = left ? "sleep-marks-left.png" : "sleep-marks.png";
                Check(marks.IsVisible && !marks.IsHitTestVisible && Path.GetFileName(((BitmapImage)marks.Source).UriSource.LocalPath)==expectedMarks, "Sleep letters overlay");
                // Sample the painted WPF surface at each glyph, after the dog's horizontal transform.
                var dogView = (Grid)Field(window,"dog");
                window.UpdateLayout();
                var rendered = new RenderTargetBitmap((int)Math.Ceiling(window.Width * 2), (int)Math.Ceiling(window.Height * 2), 192, 192, System.Windows.Media.PixelFormats.Pbgra32);
                rendered.Render((UIElement)window.Content);
                foreach (var center in new[] {new Point(152,66), new Point(177,43), new Point(205,20)}) {
                    var point = marks.TranslatePoint(new Point(center.X * dogView.ActualWidth / 330, center.Y * dogView.ActualHeight / 189), (UIElement)window.Content);
                    var pixels = new byte[9*9*4];
                    rendered.CopyPixels(new Int32Rect((int)(point.X*2)-4,(int)(point.Y*2)-4,9,9),pixels,9*4,0);
                    int ink = 0;
                    for (int j=0;j<pixels.Length;j+=4)
                        if (pixels[j+3]>205 && Math.Abs(pixels[j+2]-97)<22 && Math.Abs(pixels[j+1]-71)<22) ink++;
                    Check(ink>3,"Visible sleep letter at " + center);
                }
                Tasks(window,app,"Reply","Running","Done");
                Check(sign.Text=="1" && Frame(window)==8, "Pending input during nap");
                Tasks(window,app,"Done");
                Check(sign.Text=="✓" && Frame(window)==8, "Completion during nap");
                if (left) {
                    var dog = (Grid)Field(window,"dog");
                    foreach (var button in new[]{UIElement.MouseLeftButtonDownEvent, UIElement.MouseLeftButtonUpEvent})
                        dog.RaiseEvent(new MouseButtonEventArgs(Mouse.PrimaryDevice,Environment.TickCount,MouseButton.Left){RoutedEvent=button});
                } else Click(window,"叫醒柴犬");
                WaitFor(window, () => Frame(window)==0, "Wake action");
                Check(!marks.IsVisible && sign.Text=="✓" && Field(window,"card")==null,"Waking should keep the badge and card state");
                Console.WriteLine("PASS " + sheet + ": nap, live badge changes, wake");
            }
            var timer = Activator.CreateInstance(app.GetType("ShibaPeek.Nap"),true);
            Call(timer,"Advance",180001d,true,true,false);
            Check((int)timer.GetType().GetProperty("Frame").GetValue(timer)==0,"Busy automatic nap");
            Call(timer,"Advance",360002d,true,false,false);
            Check((int)timer.GetType().GetProperty("Frame").GetValue(timer)==8,"Quiet automatic nap with reduced motion");
        } finally { window.Close(); application.Shutdown(); }
    }
}
