using System;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Threading;

// Interacts only with disposable test windows on the Windows interactive runner.
// No input is injected unless WindowFromPoint confirms the intended HWND is topmost.
internal static class CardPointerChecks {
    [StructLayout(LayoutKind.Sequential)] struct Cursor { public int X,Y; }
    [DllImport("user32.dll")] static extern bool GetCursorPos(out Cursor p);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Cursor p);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr hwnd,uint flags);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags,uint dx,uint dy,uint data,UIntPtr extra);
    const BindingFlags Members=BindingFlags.Instance|BindingFlags.Public|BindingFlags.NonPublic;
    static object Field(object o,string name){return o.GetType().GetField(name,Members).GetValue(o);}
    static void Check(bool ok,string what){if(!ok)throw new Exception(what);}
    static void Pump(Window host) {
        for(int i=0;i<6;i++){host.Dispatcher.Invoke(DispatcherPriority.ApplicationIdle,new Action(()=>{}));Thread.Sleep(8);}
    }
    static void PointAt(Window host,Window target,UIElement element,double x,double y) {
        PointAt(host, new WindowInteropHelper(target).Handle, element, x, y);
    }
    static void PointAt(Window host,IntPtr target,UIElement element,double x,double y) {
        var pos=element.PointToScreen(new Point(x,y));var p=new Cursor{X=(int)Math.Round(pos.X),Y=(int)Math.Round(pos.Y)};
        Check(SetCursorPos(p.X,p.Y),"Could not move the test pointer");Pump(host);
        Check(GetAncestor(WindowFromPoint(p),2)==target,"Test pointer is not over the expected test window");
    }
    internal static void WithSavedPointer(Action test) {
        Cursor previous; bool restore=GetCursorPos(out previous);
        try { test(); } finally { if (restore) SetCursorPos(previous.X,previous.Y); }
    }
    internal static void ClickNative(Window host,FrameworkElement element,Point local,bool right=false,int count=1) {
        var source=(HwndSource)PresentationSource.FromVisual(element);
        Check(source!=null,"Test target has no native window");
        PointAt(host,source.Handle,element,local.X,local.Y);
        for(int i=0;i<count;i++) {
            mouse_event(right?8u:2u,0,0,0,UIntPtr.Zero);
            mouse_event(right?16u:4u,0,0,0,UIntPtr.Zero);
            if (i+1<count) host.Dispatcher.Invoke(DispatcherPriority.Input,new Action(()=>{}));
        }
    }
    static void ClickAt(Window host,Window target,FrameworkElement control) {
        PointAt(host,target,control,control.ActualWidth/2,control.ActualHeight/2);
        mouse_event(2,0,0,0,UIntPtr.Zero);mouse_event(4,0,0,0,UIntPtr.Zero);Pump(host);
    }
    internal static void WaitFor(Window pet,Func<bool> until,string detail) {
        var watch=System.Diagnostics.Stopwatch.StartNew();
        while(!until() && watch.ElapsedMilliseconds<2500)Pump(pet);
        Check(until(),detail);
    }
    public static void VerifyDockHover(Window pet) {
        Cursor prior;bool restore=GetCursorPos(out prior);
        Func<Window> card=()=>(Window)Field(pet,"card");
        var dog=(Grid)Field(pet,"dog");var work=SystemParameters.WorkArea;
        Action<bool> pointAtFace=left=>PointAt(pet,pet,pet,left?9:pet.ActualWidth-9,Canvas.GetTop(dog)+dog.ActualHeight*.55);
        try {
            foreach(bool left in new[]{false,true}) {
                pet.GetType().GetMethod("Dock",Members).Invoke(pet,new object[]{left,work});Pump(pet);
                var savedX=Field(pet,"x");var savedY=Field(pet,"y");pointAtFace(left);
                WaitFor(pet,()=>card()!=null,"Visible docked pixels open the task card");
                var opened=card();Check(!(bool)Field(pet,"desktop")&&(bool)Field(pet,"left")==left && !opened.ShowActivated &&
                    Equals(savedX,Field(pet,"x")) && Equals(savedY,Field(pet,"y")),"Hover preserves placement and avoids stealing focus");
                var gap=pet.PointToScreen(new Point(left?pet.Width+4:-4,Canvas.GetTop(dog)+dog.Height*.55));
                SetCursorPos((int)Math.Round(gap.X),(int)Math.Round(gap.Y));Pump(pet);Check(card()==opened,"Crossing the gap keeps the card");
                var header=(DockPanel)((DockPanel)opened.Content).Children[0];var label=(TextBlock)header.Children[1];
                ClickAt(pet,opened,label);Check(card()==opened,"Can click inside the docked card");
                pointAtFace(left);opened.Close();
                for(int i=0;i<11;i++)Pump(pet);
                Check(card()==null&&!(bool)Field(pet,"desktop"),"Closing on the original pointer leaves the card closed");
                SetCursorPos((int)Math.Round(gap.X),(int)Math.Round(gap.Y));Pump(pet);pointAtFace(left);
                WaitFor(pet,()=>card()!=null,"Leaving and hovering again reopens");
                pointAtFace(left);mouse_event(2,0,0,0,UIntPtr.Zero);mouse_event(4,0,0,0,UIntPtr.Zero);Pump(pet);
                Check(card()==null&&(bool)Field(pet,"desktop"),"Direct click still brings the docked dog out");
            }
        } finally { if(card()!=null)card().Close();if(restore)SetCursorPos(prior.X,prior.Y); }
    }
    static void CheckShakeWithCardOpen(Window pet, Window opened) {
        if (!SystemParameters.ClientAreaAnimation) return;
        var dog=(Grid)Field(pet,"dog");
        var gesture=Field(pet,"curious");
        pet.GetType().GetMethod("CancelCurious",Members).Invoke(pet,null);
        foreach(int sx in new[]{66,78,66}) PointAt(pet,pet,dog,sx*dog.ActualWidth/330,67*dog.ActualHeight/189);
        var clock=(System.Diagnostics.Stopwatch)Field(pet,"clock");
        WaitFor(pet,()=>(bool)gesture.GetType().GetMethod("Animating").Invoke(gesture,new object[]{clock.Elapsed.TotalMilliseconds}),
                "Shaking a visible dog with its real task card open triggers a tilt");
        Check(ReferenceEquals(Field(pet,"card"),opened),"Pointer motion over the dog must not dismiss the task card");
        pet.GetType().GetMethod("CancelCurious",Members).Invoke(pet,null);
    }
    public static void Verify(Window pet) {
        var old=default(Cursor);bool restore=GetCursorPos(out old);
        Func<Window> card=()=>(Window)Field(pet,"card");
        Action toggle=()=>pet.GetType().GetMethod("OpenCard",Members).Invoke(pet,null);
        var work=SystemParameters.WorkArea;
        var button=new Button{Content="External click target"};int delivered=0;
        button.Click+=(s,e)=>delivered++;
        var other=new Window{Content=button,Title="Outside click test",ShowInTaskbar=false,Topmost=true,Width=106,Height=65,
                             Left=work.Left+8,Top=work.Top+8};
        try {
            other.Show();other.UpdateLayout();Pump(pet);
            toggle();Pump(pet);var opened=card();Check(opened!=null&&Field(pet,"outsideCard")!=null,"Card listener attaches on show");
            var panel=(DockPanel)opened.Content;var header=(DockPanel)panel.Children[0];var caption=(TextBlock)header.Children[1];
            ClickAt(pet,opened,caption);Check(card()==opened,"Card header click must stay inside");
            CheckShakeWithCardOpen(pet,opened);
            var list=panel.Children.OfType<ScrollViewer>().Single();PointAt(pet,opened,list,5,5);
            mouse_event(0x800,0,0,unchecked((uint)-120),UIntPtr.Zero);Pump(pet);Check(card()==opened,"Card scrolling must stay inside");
            ClickAt(pet,opened,(Button)header.Children[0]);Check(card()==null&&Field(pet,"outsideCard")==null,"Minus closes and unhooks");
            toggle();Pump(pet);other.Activate();other.UpdateLayout();Pump(pet);
            ClickAt(pet,other,button);Check(delivered==1&&card()==null&&Field(pet,"outsideCard")==null,"Outside click must close and activate the recipient exactly once");
            var dog=(Grid)Field(pet,"dog");toggle();Pump(pet);ClickAt(pet,pet,dog);Check(card()==null,"Pet click closes without reopening");
            ClickAt(pet,pet,dog);Check(card()!=null,"Next independent click reopens normally");
            ClickAt(pet,pet,(FrameworkElement)Field(pet,"bubble"));Check(card()==null,"Badge click closes without reopening");
            toggle();toggle();Check(card()==null&&Field(pet,"outsideCard")==null,"Programmatic toggle still closes and unhooks");
        } finally {
            if(card()!=null)card().Close();other.Close();if(restore)SetCursorPos(old.X,old.Y);
        }
    }
}
