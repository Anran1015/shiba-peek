using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Microsoft.Win32;
using System.Web.Script.Serialization;

// Runs against the extracted release on a disposable Windows desktop, like NapSmoke.
internal static class GameSmoke {
    const BindingFlags Members=BindingFlags.Instance|BindingFlags.Public|BindingFlags.NonPublic;
    static object Field(object o,string name){return o.GetType().GetField(name,Members).GetValue(o);}
    static object Call(object o,string name,params object[] args){return o.GetType().GetMethod(name,Members).Invoke(o,args);}
    static bool Flag(object o,string name){return (bool)o.GetType().GetProperty(name,Members).GetValue(o);}
    static void Check(bool ok,string detail){if(!ok)throw new InvalidOperationException(detail);}
    static Task<string> JS(object game,string script){return (Task<string>)Call(game,"Evaluate",script);}
    static async Task Wait(Func<bool> done,string name,int seconds=15){
        var timer=Stopwatch.StartNew();while(!done()&&timer.Elapsed.TotalSeconds<seconds)await Task.Delay(35);
        Check(done(),name);
    }
    static RadioButton[] Modes(ContextMenu menu){
        return menu.Items.OfType<MenuItem>().Select(item=>item.Header).OfType<UniformGrid>().Single().Children.OfType<RadioButton>().ToArray();
    }
    static void Click(Window pet,string title){
        var menu=pet.ContextMenu;menu.PlacementTarget=pet;menu.IsOpen=true;
        try{var mode=Modes(menu).Single(i=>Equals(i.Content,title));mode.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent,mode));}
        finally{menu.IsOpen=false;}
    }
    static IEnumerable<DependencyObject> Children(DependencyObject root){
        yield return root;
        for(int i=0;i<VisualTreeHelper.GetChildrenCount(root);i++)foreach(var child in Children(VisualTreeHelper.GetChild(root,i)))yield return child;
    }
    static async Task<object> Started(Window pet,string mode){
        Click(pet,mode);
        await Wait(()=>Field(pet,"game")!=null && Flag(Field(pet,"game"),"Ready"),"packaged game did not initialize: "+mode,45);
        return Field(pet,"game");
    }
    [StructLayout(LayoutKind.Sequential)]struct Pixel {public int X,Y; public Pixel(Point p){X=(int)Math.Round(p.X);Y=(int)Math.Round(p.Y);} }
    [DllImport("user32.dll")]static extern IntPtr WindowFromPoint(Pixel point);
    [DllImport("user32.dll")]static extern int GetWindowLongW(IntPtr hwnd,int index);
    [DllImport("user32.dll")]static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")]static extern void mouse_event(uint flags,uint dx,uint dy,uint data,UIntPtr extra);
    [DllImport("user32.dll")]static extern IntPtr GetDC(IntPtr window);
    [DllImport("user32.dll")]static extern int ReleaseDC(IntPtr window,IntPtr dc);
    [DllImport("gdi32.dll")]static extern bool BitBlt(IntPtr dest,int x,int y,int w,int h,IntPtr source,int sx,int sy,uint flags);
    static bool PaintedBall(Pixel point){
        using(var tile=new System.Drawing.Bitmap(9,9)){
            using(var g=System.Drawing.Graphics.FromImage(tile)){
                var src=GetDC(IntPtr.Zero);var dest=g.GetHdc();
                try{Check(BitBlt(dest,0,0,9,9,src,point.X-4,point.Y-4,0x40CC0020),"screen tile unavailable");}
                finally{g.ReleaseHdc(dest);ReleaseDC(IntPtr.Zero,src);}
            }
            int orange=0;
            for(int y=0;y<9;y++)for(int x=0;x<9;x++){
                var c=tile.GetPixel(x,y);if(c.R>140 && c.R>c.G+25 && c.G>c.B+15)orange++;
            }
            return orange>=8;
        }
    }
    static async Task CheckDockedFetch(Window pet) {
        foreach(bool left in new[]{true,false}) {
            Call(pet,"Dock",left,SystemParameters.WorkArea);
            var x=Field(pet,"x");var y=Field(pet,"y");
            await Started(pet,"接球");
            Check(!(bool)Field(pet,"desktop"),"Manual fetch keeps docked placement while playing");
            Call(pet,"StopDesktopGame");
            Check(pet.IsVisible && !(bool)Field(pet,"desktop") && (bool)Field(pet,"left")==left &&
                Equals(x,Field(pet,"x")) && Equals(y,Field(pet,"y")),"Returning without a dog drag restores the original dock and coordinates");
        }
    }
    static void CheckUserMenu(ContextMenu menu) {
        var titles = menu.Items.OfType<MenuItem>().Select(i => i.Header).OfType<string>();
        Check(!titles.Any(t => t.Contains("Dev Box") || t == "匿名使用统计" || t == "Anonymous usage statistics"),
            "User menus exclude developer settings");
    }
    static async Task Run(Window pet){
        pet.Show();await CheckDockedFetch(pet);
        CheckUserMenu(pet.ContextMenu);
        Call(Field(pet,"usage"),"SetEnabled",true);
        Click(pet,"找自由"); Click(pet,"找自由");
        Click(pet,"打个盹"); Click(pet,"打个盹");
        Click(pet,"趴下休息");
        var game=await Started(pet,"自己玩球");var scene=(Window)Field(game,"scene");
        Check((GetWindowLongW(new WindowInteropHelper(scene).Handle,-20)&0x20)!=0,"full-screen window is not click-through");
        var badge=(Window)Field(game,"badge");
        Call(game,"Sync",(string)Field(pet,"coat"),(double)Field(game,"scale"),false,"✓",Brushes.ForestGreen,Brushes.White);
        badge.UpdateLayout();
        var badgeVisual=(Grid)badge.Content;
        var badgeFace=(Border)Field(badgeVisual,"Face");var check=(TextBlock)Field(badgeVisual,"Label");
        Check(badge.Width==34 && badge.Height==30 && badgeFace.ActualWidth==26 && badgeFace.ActualHeight==24 &&
            check.Text=="✓" && check.FontSize==13 && Equals(check.Foreground,Brushes.White),"Desktop game shows the same compact completion chip with its original input target");
        Call(game,"Sync",(string)Field(pet,"coat"),(double)Field(game,"scale"),false,"",Brushes.White,Brushes.DimGray);
        var start=await JS(game,"playhead");await Task.Delay(350);
        Check(await JS(game,"playing==='solo' && playhead>"+start)=="true","native timer does not move the game");
        await JS(game,"reviewHeld=true;playhead=solo.rolls[0].at+.2;sample(playhead);shibaDesktop.update();true");
        var ball=(Window)Field(game,"ball");Call(game,"ShowMenu",ball);
        try{
            var menu=pet.ContextMenu;Check(menu.IsOpen,"game right-click menu did not open");
            foreach(string title in new[]{"一边儿去","趴下休息","找自由","接球","自己玩球","打个盹"})
                Check(Modes(menu).Any(i=>Equals(i.Content,title)),"missing game menu mode: "+title);
            var language = menu.Items.OfType<MenuItem>().Single(i=>Equals(i.Header,"Language / 语言"));
            var english = language.Items.OfType<MenuItem>().Single(i=>Equals(i.Tag,"en"));
            english.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent,english));
            Check(ReferenceEquals(Field(pet,"game"),game) && Modes(menu).Any(i=>Equals(i.Content,"Solo play") && i.IsChecked==true),"Language change preserves the current game and mode");
            CheckUserMenu(menu);
            var elements=menu.Items.OfType<MenuItem>().Select(i=>i.Header).OfType<DependencyObject>().SelectMany(Children).ToList();
            var selectors=elements.OfType<ListBox>().ToList();
            var coats=selectors.Single(item=>System.Windows.Automation.AutomationProperties.GetAutomationId(item)=="Coat");
            var sources=selectors.Single(item=>System.Windows.Automation.AutomationProperties.GetAutomationId(item)=="TaskSource");
            Check(sources.Items.OfType<ListBoxItem>().Any(item=>Equals(item.Content,"GHCP") && Equals(item.ToolTip,"GitHub Copilot")),"Game menu uses abbreviated provider control");
            coats.SelectedItem=coats.Items.OfType<ListBoxItem>().Single(b=>Equals(b.Tag,"sesame"));
            var size=elements.OfType<Slider>().Single();Check(size.Minimum==100 && size.Maximum==200,"wrong slider range");
            size.Value=175;
            await Task.Delay(100);
            Check(await JS(game,"selected==='sesame' && Math.abs(Math.abs(world.getScreenCTM().a)-44.8*2.1875/86)<.002 && playing==='solo'")=="true","live Sesame coat or scale not applied");
            var chinese = menu.Items.OfType<MenuItem>().Single(i=>Equals(i.Header,"Language / 语言")).Items.OfType<MenuItem>().Single(i=>Equals(i.Tag,"zh"));
            chinese.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent,chinese));
        }finally{pet.ContextMenu.IsOpen=false;}
        // WebView2 must produce both transparent desktop and painted dog/ball pixels.
        var view=Field(game,"view");var core=view.GetType().GetProperty("CoreWebView2").GetValue(view);
        var capture=core.GetType().GetMethod("CapturePreviewAsync");
        using(var stream=new MemoryStream()){
            await (Task)capture.Invoke(core,new object[]{Enum.Parse(capture.GetParameters()[0].ParameterType,"Png"),stream});stream.Position=0;
            var bitmap=new System.Windows.Media.Imaging.PngBitmapDecoder(stream,System.Windows.Media.Imaging.BitmapCreateOptions.PreservePixelFormat,System.Windows.Media.Imaging.BitmapCacheOption.OnLoad).Frames[0];
            var bgra=new System.Windows.Media.Imaging.FormatConvertedBitmap(bitmap,PixelFormats.Bgra32,null,0);
            var pixels=new byte[bgra.PixelWidth*bgra.PixelHeight*4];bgra.CopyPixels(pixels,bgra.PixelWidth*4,0);
            int ink=0,blank=0;for(int i=3;i<pixels.Length;i+=4){if(pixels[i]>200)ink++;if(pixels[i]<8)blank++;}
            Check(ink>200 && blank>pixels.Length/8,"expected painted artwork on a transparent desktop: ink="+ink+" blank="+blank);
        }
        var middle=new Point(ball.ActualWidth/2,ball.ActualHeight/2);var from=new Pixel(ball.PointToScreen(middle));
        var hwnd=new WindowInteropHelper(ball).Handle;
        await Wait(()=>WindowFromPoint(from)==hwnd,"rolling ball does not receive Windows hit testing");
        await Wait(()=>PaintedBall(from),"The actual Windows desktop does not show the orange ball at its hit target");
        await JS(game,"window.pickScreen=shibaDesktop.toScreen(ballPosition(playhead));true");
        SetCursorPos(from.X,from.Y);mouse_event(2,0,0,0,UIntPtr.Zero);
        try{
            await Wait(()=>!Flag(game,"Solo"),"press did not take the rolling ball");
            int dx=(from.X < scene.PointToScreen(new Point(scene.ActualWidth/2,0)).X)?175:-175;
            SetCursorPos(from.X+dx,from.Y-35);await Task.Delay(120);
        }finally{mouse_event(4,0,0,0,UIntPtr.Zero);}
        await Wait(()=>!ball.IsVisible,"throw did not hide the ball hit target");
        Check(await JS(game,"selected==='sesame' && playing==='fetch' && Math.hypot(shibaDesktop.toScreen(throwStart).x-pickScreen.x,shibaDesktop.toScreen(throwStart).y-pickScreen.y)<2")=="true","fetch keeps Sesame and starts at the picked ball");
        Check(await JS(game,"(()=>{playhead=labels.bite+.15;sample(playhead);return len(ballPosition(playhead),mouthAt(root,shownPose,movement,playhead))<.1})()")=="true","carried ball lost mouth registration");
        Click(pet,"趴下休息");Check(Field(pet,"game")==null && pet.IsVisible,"failed to leave fetch");
        foreach(int rounds in new[]{1,2}){
            game=await Started(pet,"自己玩球");
            Check(await JS(game,"selected==='sesame' && (solo.roundsRemaining===1||solo.roundsRemaining===2)")=="true","new game opens in Sesame with one or two rounds");
            await JS(game,"solo.roundsRemaining="+rounds+";setTimeout(()=>{playhead=timeline.duration();shibaDesktop.tick()},0);true");
            await Task.Delay(100);
            if(rounds==2){Check(await JS(game,"playing==='solo' && solo.roundsRemaining===1")=="true","second pass lost");await JS(game,"setTimeout(()=>{playhead=timeline.duration();shibaDesktop.tick()},0);true");}
            await Wait(()=>Field(pet,"game")==null && pet.IsVisible,"did not return to desktop rest");
        }
        Console.WriteLine("PASS: transparent live WebView2, native ball hit testing and same-gesture throw, menu/coat/size, mouth registration, one/two rounds and return to rest.");
    }
    [STAThread]static int Main(){
        var app=new Application{ShutdownMode=ShutdownMode.OnExplicitShutdown};int code=1;Window pet=null,backdrop=null;
        var id = Guid.NewGuid().ToString("N");
        var prefs = @"Software\ShibaPeek\Tests\" + id;
        var store = Path.Combine(Path.GetTempPath(), "shiba-usage-" + id + ".json");
        app.Startup+=async (s,e)=>{try{
            var a=SystemParameters.WorkArea;
            backdrop=new Window{Left=a.Left,Top=a.Top,Width=a.Width,Height=a.Height,ShowActivated=false,ShowInTaskbar=false,WindowStyle=WindowStyle.None,Background=Brushes.SlateGray};backdrop.Show();
            using (var k=Registry.CurrentUser.CreateSubKey(prefs)) k.SetValue("petLanguage", "zh");
            var asm=Assembly.LoadFrom(Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"ShibaPeek.exe"));
            var usage=Activator.CreateInstance(asm.GetType("ShibaPeek.UsageTelemetry"), Members, null, new object[]{store,null,null}, null);
            pet=(Window)Activator.CreateInstance(asm.GetType("ShibaPeek.PetWindow"), Members, null, new object[]{prefs,usage}, null);
            await Run(pet);
            var state=new JavaScriptSerializer().Deserialize<Dictionary<string,object>>(File.ReadAllText(store));
            var days=(Dictionary<string,object>)state["Days"];
            var totals=new Dictionary<string,int>();
            foreach(Dictionary<string,object> day in days.Values) {
                foreach(var pair in (Dictionary<string,object>)day["Counts"]) {
                    int count; totals.TryGetValue(pair.Key,out count); totals[pair.Key]=count+(int)pair.Value;
                }
            }
            Check(totals["wander"]==1 && totals["nap"]==1 && totals["solo"]==3 && totals["throw"]==1,
                "Each completed native action must be counted once despite repeated selections and game frames");
            Check(totals["language_en"]==1 && totals["language_zh"]==1 && totals["coat_sesame"]==1 && totals["size_175"]==1,
                "Changing the game menu language and appearance is recorded once per selection");
            code=0;
        }catch(Exception ex){Console.Error.WriteLine(ex);}finally{if(pet!=null)pet.Close();if(backdrop!=null)backdrop.Close();File.Delete(store);Registry.CurrentUser.DeleteSubKeyTree(prefs,false);app.Shutdown(code);}};
        return app.Run();
    }
}
