using System.IO;
using System.Text;
using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Linq;
using System.Reflection;
using System.Threading;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Forms = System.Windows.Forms;

// The tested ledges belong to a second process. No user windows are moved,
// no window titles are read, and only the handles created by this fixture appear in assertions.
internal static class SurfaceSmoke
{
    const BindingFlags Methods = BindingFlags.Static | BindingFlags.NonPublic;
    static readonly CultureInfo Numeric = CultureInfo.InvariantCulture;
    static Type sampler;
    static Window owner;
    static IntPtr ownerHandle;
    static Process host;

    [STAThread] static int Main(string[] args)
    {
        try
        {
            if (args.Length != 1) throw new ArgumentException("Pass the application's executable path.");
            if (args[0] == "--fixture") { RunFixture(); return 0; }
            sampler = Assembly.LoadFrom(args[0]).GetType("ShibaPeek.WanderSurfaces", true);
            new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            owner = new Window { Width = 60, Height = 50, ShowInTaskbar = false, ShowActivated = false,
                WindowStartupLocation = WindowStartupLocation.Manual, Left = SystemParameters.WorkArea.Left + 14,
                Top = SystemParameters.WorkArea.Top + 14 };
            owner.Show(); ownerHandle = new WindowInteropHelper(owner).Handle;
            CheckMonitors(); CheckFixture();
            Console.WriteLine("PASS: own-process exclusion, four visible edges, Z-order + blocker, move, minimize, restore, maximized occluder, close, monitor coordinates.");
            return 0;
        }
        catch (Exception error) { Console.Error.WriteLine(error.GetBaseException()); return 1; }
        finally
        {
            if (host != null)
            {
                try { if (!host.HasExited) { host.StandardInput.WriteLine("quit"); host.StandardInput.Flush(); } }
                catch (System.IO.IOException) { }
                if (!host.WaitForExit(3000)) { host.Kill(); host.WaitForExit(); }
                host.Dispose();
            }
            if (owner != null) owner.Close();
        }
    }
    static void Check(bool success, string message) { if (!success) throw new InvalidOperationException(message); }
    static object Call(string method, params object[] args) { return sampler.GetMethod(method, Methods).Invoke(null,args); }
    static Rect Area() { return (Rect)Call("WorkArea",owner); }
    static void Pump() { Dispatcher.CurrentDispatcher.Invoke(DispatcherPriority.Background, new Action(delegate {})); }
    static bool Near(Rect a, Rect b, double tolerance)
    {
        return Math.Abs(a.Left-b.Left)<=tolerance && Math.Abs(a.Top-b.Top)<=tolerance &&
            Math.Abs(a.Right-b.Right)<=tolerance && Math.Abs(a.Bottom-b.Bottom)<=tolerance;
    }
    static void CheckMonitors()
    {
        var dpi=VisualTreeHelper.GetDpi(owner); Rect primary = SystemParameters.WorkArea;
        Check(Near(Area(),primary,2),"Owner window did not resolve to the primary work area.");
        Check(Near((Rect)Call("WorkAreaAt",owner,new Point(double.NaN,0)),primary,1),"Invalid point fallback failed.");
        foreach(var monitor in Forms.Screen.AllScreens)
        {
            // WinForms independently reports the monitor work area in the same process DPI context.
            var wa=monitor.WorkingArea;
            var expected=new Rect(wa.Left/dpi.DpiScaleX,wa.Top/dpi.DpiScaleY,wa.Width/dpi.DpiScaleX,wa.Height/dpi.DpiScaleY);
            var center=new Point(expected.Left+expected.Width/2,expected.Top+expected.Height/2);
            Check(Near((Rect)Call("WorkAreaAt",owner,center),expected,2),"Point returned the wrong monitor or work-area coordinates.");
            owner.Left=center.X-30; owner.Top=center.Y-25; Pump();
            Check(Near(Area(),expected,2),"WorkArea did not follow the real owner window to its monitor.");
        }
        owner.Left=primary.Left+14;owner.Top=primary.Top+14;Pump();
        // Independent of the runner's display topology; report separately from real monitor coverage.
        Rect scaled = (Rect)Call("ToDips",-1920.0,-1440.0,-960.0,-720.0,new DpiScale(1.5,2));
        Check(Near(scaled,new Rect(-1280,-720,640,360),0.0001),"Signed mixed-axis pixel conversion failed.");
        Console.WriteLine("Real monitor(s): {0}, owner DPI: {1} x {2}; separate synthetic signed non-100% conversion passed.", Forms.Screen.AllScreens.Length,dpi.PixelsPerInchX,dpi.PixelsPerInchY);
    }
    sealed class Sample { public IntPtr Id; public Rect Rect; public bool Target; public int Index; }
    static List<Sample> ReadKnown(Rect area, params IntPtr[] ids)
    {
        var list=new List<Sample>();int idx=0;
        foreach(var obj in (IEnumerable)Call("Read",owner,area))
        {
            var t=obj.GetType();var id=(IntPtr)t.GetField("Id").GetValue(obj);
            if(id==ownerHandle) throw new InvalidOperationException("Own pet process included as obstacle.");
            if(Array.IndexOf(ids,id)>=0) list.Add(new Sample{Id=id,Rect=(Rect)t.GetField("Bounds").GetValue(obj),Target=(bool)t.GetField("Targetable").GetValue(obj),Index=idx});
            idx++;
        }
        return list;
    }
    static void Until(Func<bool> condition,string failure)
    {
        var sw=Stopwatch.StartNew();do{Pump();if(condition())return;Thread.Sleep(60);}while(sw.ElapsedMilliseconds<5500);
        throw new InvalidOperationException(failure);
    }
    static string Response()
    {
        var read=host.StandardOutput.ReadLineAsync();
        if(!read.Wait(6000) || read.Result==null)throw new InvalidOperationException("No response from the independent window fixture.");
        return read.Result;
    }
    static string Send(string command)
    {
        host.StandardInput.WriteLine(command);host.StandardInput.Flush();return Response();
    }
    static double Num(string s) { return double.Parse(s, Numeric); }
    static void CheckFixture()
    {
        host=Process.Start(new ProcessStartInfo(Assembly.GetExecutingAssembly().Location,"--fixture"){
            UseShellExecute=false,CreateNoWindow=true,RedirectStandardInput=true,RedirectStandardOutput=true });
        var start=Response().Split(' '); Check(start.Length==6 && start[0]=="READY","Fixture could not create a real normal window.");
        var normal=new IntPtr(long.Parse(start[1],Numeric));var nominal=new Rect(Num(start[2]),Num(start[3]),Num(start[4]),Num(start[5]));
        var area=Area(); Sample first=null;
        Until(delegate {first=ReadKnown(area,normal).FirstOrDefault();return first!=null && first.Target && Near(first.Rect,nominal,9);},"Normal window or one of its four real frame edges is wrong.");
        var block=Send("block").Split(' ');var blocker=new IntPtr(long.Parse(block[1],Numeric));
        Until(delegate { var samples=ReadKnown(area,normal,blocker);var a=samples.Find(s=>s.Id==normal);var b=samples.Find(s=>s.Id==blocker);
            return a!=null && b!=null && !b.Target && b.Index<a.Index && a.Rect.IntersectsWith(b.Rect);},"Foreground tool window must occlude the target and appear first.");
        Send("hide-block");Until(delegate{return !ReadKnown(area,blocker).Any();},"Hidden tool window remained an obstacle.");
        Send("move");var moved=first.Rect;moved.Offset(43,27);
        Until(delegate {var a=ReadKnown(area,normal).FirstOrDefault();return a!=null && Near(a.Rect,moved,2);},"Moved host frame did not follow the target.");
        Send("minimize");Until(delegate{return !ReadKnown(area,normal).Any();},"Minimized window remained a ledge.");
        Send("restore");Until(delegate{var a=ReadKnown(area,normal).FirstOrDefault();return a!=null && a.Target && Near(a.Rect,moved,2);},"Restored host was not recovered.");
        Send("maximize");Until(delegate{var a=ReadKnown(area,normal).FirstOrDefault();return a!=null && !a.Target;},"Maximized normal window must occlude and not supply a ledge.");
        Send("close");Until(delegate{return !ReadKnown(area,normal).Any();},"Closed host still appeared in the live window list.");
    }

    static void RunFixture()
    {
        var app=new Application{ShutdownMode=ShutdownMode.OnExplicitShutdown};var wa=SystemParameters.WorkArea;
        var window=new Window{Title="Shiba geometry fixture",WindowStartupLocation=WindowStartupLocation.Manual,Left=wa.Left+wa.Width*0.25, Top=wa.Top+wa.Height*0.27,
            Width=Math.Min(310,wa.Width*0.48),Height=Math.Min(190,wa.Height*0.48),ShowInTaskbar=true,ShowActivated=false};
        Window tool=null;window.Show();var id=new WindowInteropHelper(window).Handle.ToInt64();
        Console.WriteLine(string.Format(Numeric,"READY {0} {1:R} {2:R} {3:R} {4:R}",id,window.Left,window.Top,window.ActualWidth,window.ActualHeight));
        var reader=new Thread(delegate(){
            // .NET Framework can put a BOM on the redirected child stdin. Decode the pipe
            // explicitly instead of inheriting the interactive console's OEM code page.
            using(var commands=new StreamReader(Console.OpenStandardInput(),new UTF8Encoding(false),true)) {
            string cmd;while((cmd=commands.ReadLine())!=null){string action=cmd.TrimStart((char)0xfeff);
                string reply=app.Dispatcher.Invoke(new Func<string>(delegate{
                    switch(action){
                        case "block":tool=new Window{Title="Shiba occlusion fixture",WindowStyle=WindowStyle.ToolWindow,ShowInTaskbar=false,ShowActivated=false,Owner=window,WindowStartupLocation=WindowStartupLocation.Manual,
                            Left=window.Left+45,Top=window.Top-14,Width=125,Height=88};tool.Show();return "BLOCK "+new WindowInteropHelper(tool).Handle.ToInt64().ToString(Numeric);
                        case "hide-block": tool.Hide();break;
                        case "move":window.Left+=43;window.Top+=27;break;
                        case "minimize":window.WindowState=WindowState.Minimized;break;
                        case "restore":window.WindowState=WindowState.Normal;break;
                        case "maximize":window.WindowState=WindowState.Maximized;break;
                        case "close":window.Close();break;
                        case "quit":app.Shutdown();break;
                        default:throw new ArgumentException("Unknown fixture command: " + action);
                    }return "OK";
                }));Console.WriteLine(reply);if(action=="quit")return;}
            }
            app.Dispatcher.BeginInvoke(new Action(app.Shutdown));
        });reader.IsBackground=true;reader.Start();app.Run();
    }
}
