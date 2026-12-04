using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shapes;

namespace ShibaPeek {
    // Only the small input islands accept clicks. The desktop-sized artwork window always passes them through.
    internal static class GameWindowStyles {
        [DllImport("user32.dll", EntryPoint="GetWindowLongW")] static extern int GetWindowLong(IntPtr hwnd, int index);
        [DllImport("user32.dll", EntryPoint="SetWindowLongW")] static extern int SetWindowLong(IntPtr hwnd, int index, int value);
        [StructLayout(LayoutKind.Sequential)] struct Cursor { public int X, Y; }
        [DllImport("user32.dll")] static extern bool GetCursorPos(out Cursor cursor);
        public static void Set(Window window, bool through) {
            window.WindowStyle=WindowStyle.None; window.ResizeMode=ResizeMode.NoResize;
            window.AllowsTransparency=true; window.Background=Brushes.Transparent; window.Topmost=true;
            window.ShowActivated=false; window.ShowInTaskbar=false; window.Focusable=false;
            window.SourceInitialized+=(s,e)=>{
                var hwnd=new WindowInteropHelper(window).Handle;
                const int extended=-20, noActivate=0x08000000, toolWindow=0x80, transparent=0x20;
                SetWindowLong(hwnd, extended, GetWindowLong(hwnd,extended) | noActivate | toolWindow | (through ? transparent : 0));
            };
        }
        public static Point? Pointer(Window window) {
            Cursor cursor; var source=PresentationSource.FromVisual(window);
            if (source==null || source.CompositionTarget==null || !GetCursorPos(out cursor)) return null;
            return source.CompositionTarget.TransformFromDevice.Transform(new Point(cursor.X,cursor.Y));
        }
    }

    internal enum GamePart { Ball, Dog, Badge }
    internal sealed class GameTarget : Window {
        readonly DesktopGame game;
        readonly GamePart part;
        readonly TextBlock label;
        readonly Border badge;
        public bool Pressed { get; private set; }
        public GameTarget(DesktopGame owner, GamePart kind) {
            game=owner; part=kind; GameWindowStyles.Set(this,false);
            Width=Height=8;
            if(kind==GamePart.Badge) {
                label=new TextBlock { FontSize=13,FontWeight=FontWeights.Bold,HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center };
                badge=new Border { CornerRadius=new CornerRadius(7),Child=label }; Content=badge;
            } else {
                Content=new Ellipse { Fill=new SolidColorBrush(Color.FromArgb(4,0,0,0)) };
            }
        }
        public void SetBadge(string text, Brush background, Brush foreground) {
            label.Text=text; label.Foreground=foreground; badge.Background=background;
        }
        public void Place(Point center, double w, double h) {
            if (Pressed) return;
            Width=w; Height=h; Left=center.X-w/2; Top=center.Y-h/2;
            if(!IsVisible) Show();
        }
        public bool Contains(Point p) { return IsVisible && new Rect(Left,Top,Width,Height).Contains(p); }
        Point Position(MouseEventArgs e) { var p=e.GetPosition(this); return new Point(Left+p.X,Top+p.Y); }
        protected override void OnMouseRightButtonUp(MouseButtonEventArgs e) {
            e.Handled=true; game.ShowMenu(this);
        }
        protected override void OnMouseLeftButtonDown(MouseButtonEventArgs e) {
            e.Handled=true;
            if(part==GamePart.Badge){game.BadgeClicked();return;}
            if(!CaptureMouse()) return;
            Pressed=true; game.PointCommand(part==GamePart.Ball ? "beginBall" : "grabDog",Position(e));
        }
        protected override void OnMouseMove(MouseEventArgs e) {
            if(Pressed) game.PointCommand(part==GamePart.Ball ? "aim" : "moveDog",Position(e));
        }
        protected override void OnMouseLeftButtonUp(MouseButtonEventArgs e) {
            if(!Pressed)return;
            e.Handled=true; var p=Position(e); Pressed=false; ReleaseMouseCapture();
            game.PointCommand(part==GamePart.Ball ? "toss" : "dropDog",p);
        }
        protected override void OnLostMouseCapture(MouseEventArgs e) {
            base.OnLostMouseCapture(e);
            if(!Pressed)return;
            Pressed=false;
            if(part==GamePart.Ball) game.Command("cancel");
            else game.PointCommand("dropDog",Position(e));
        }
    }
}
