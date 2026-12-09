using System;
using System.Collections.Generic;
using System.Globalization;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Threading;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

namespace ShibaPeek {
    internal sealed class DesktopGame : IDisposable {
        readonly PetWindow pet;
        readonly Window scene = new Window();
        readonly GameTarget ball, dog, badge;
        readonly Window releasePin = new Window();
        readonly WebView2CompositionControl view;
        readonly DispatcherTimer timer = new DispatcherTimer();
        readonly JavaScriptSerializer json = new JavaScriptSerializer();
        readonly Rect area;
        readonly string initialOptions;
        readonly Uri url;
        readonly string adapter;
        static Task<CoreWebView2Environment> environment;
        bool disposed, ticking, playing, hoverMenuOpen, leftHover;
        readonly List<double[]> hoverSamples=new List<double[]>(12);
        double nextGameFrame;
        bool? attention;
        string appliedCoat, badgeText="";
        double scale;
        Point ballPoint;
        public bool Solo { get; private set; }
        public bool Automatic { get; private set; }
        public bool Ready { get; private set; }
        public Point Foot { get; private set; }
        public Point? MovedHome { get; private set; }

        public DesktopGame(PetWindow owner, bool solo, bool automatic) {
            pet=owner; Solo=solo; Automatic=automatic; area=pet.GameWorkArea();
            var config=pet.GameConfiguration(area,solo,automatic); initialOptions=json.Serialize(config);
            appliedCoat=(string)config["coat"]; scale=(double)config["scale"];
            string games=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"Games");
            url=new Uri(Path.Combine(games,"shiba-fetch.html")); adapter=Path.Combine(games,"desktop-fetch.js");
            GameWindowStyles.Set(scene,true); scene.Left=area.Left;scene.Top=area.Top;scene.Width=area.Width;scene.Height=area.Height;
            scene.Opacity=0; scene.IsHitTestVisible=false;
            view=new WebView2CompositionControl { DefaultBackgroundColor=System.Drawing.Color.Transparent, Focusable=false };
            scene.Content=view; ball=new GameTarget(this,GamePart.Ball);dog=new GameTarget(this,GamePart.Dog);badge=new GameTarget(this,GamePart.Badge);
            GameWindowStyles.Set(releasePin,false);
            releasePin.Width=releasePin.Height=ReleaseStar.Target;
            releasePin.Content=new ReleaseStar(pet.releases);
            pet.releases.Changed+=SyncReleasePin;
            timer.Interval=TimeSpan.FromMilliseconds(1000d/90); timer.Tick+=(s,e)=>Tick();
            SystemParameters.StaticPropertyChanged+=SystemChanged;
        }
        void SystemChanged(object sender,System.ComponentModel.PropertyChangedEventArgs e) {
            if(e.PropertyName=="WorkArea")scene.Dispatcher.BeginInvoke(new Action(()=>{if(!disposed)pet.GameFinished(this);}));
        }
        public async Task Start() {
            if(!File.Exists(url.LocalPath)) throw new FileNotFoundException("找不到游戏文件",url.LocalPath);
            var install=File.ReadAllText(adapter);scene.Show();
            if(environment==null || environment.IsFaulted || environment.IsCanceled) {
                var cache=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Shiba Peek","WebView2");
                environment=CoreWebView2Environment.CreateAsync(userDataFolder:cache);
            }
            var env=await environment;if(disposed)return;
            await view.EnsureCoreWebView2Async(env); if(disposed)return;
            var core=view.CoreWebView2;
            core.Settings.AreDefaultContextMenusEnabled=false;core.Settings.AreDevToolsEnabled=false;
            core.Settings.AreHostObjectsAllowed=false;core.Settings.IsZoomControlEnabled=false;
            core.Settings.IsStatusBarEnabled=false;core.Settings.AreBrowserAcceleratorKeysEnabled=false;
            core.PermissionRequested+=(s,e)=>e.State=CoreWebView2PermissionState.Deny;
            core.NewWindowRequested+=(s,e)=>e.Handled=true; core.DownloadStarting+=(s,e)=>e.Cancel=true;
            core.NavigationStarting+=(s,e)=>{if(!MatchesPage(e.Uri))e.Cancel=true;};
            core.ProcessFailed+=(s,e)=>{if(!disposed)pet.GameFailed(this,new InvalidOperationException("游戏渲染进程已退出"));};
            core.WebMessageReceived+=Message;
            core.NavigationCompleted+=async(s,e)=>{
                if(disposed)return;
                try {
                    if(!e.IsSuccess) throw new IOException(e.WebErrorStatus.ToString());
                    // Both platforms run the same adapter. Only its native message transport differs.
                    var reply=await core.ExecuteScriptAsync("(()=>{try{"+install+";return typeof shibaDesktop==='object' ? 'ok' : 'missing adapter';}catch(e){return String(e)}})()");
                    if(!disposed && reply!="\"ok\"")throw new InvalidOperationException("游戏初始化失败: "+reply);
                } catch(Exception ex){if(!disposed)pet.GameFailed(this,ex);}
            };
            await core.AddScriptToExecuteOnDocumentCreatedAsync("window.shibaDesktopConfig="+initialOptions+@";
                window.webkit={messageHandlers:{desktopFetch:{postMessage:data=>window.chrome.webview.postMessage(data)}}};
                const browserFrame=window.requestAnimationFrame.bind(window);
                window.requestAnimationFrame=cb=>cb===window.animate?0:browserFrame(cb);");
            if(!disposed) core.Navigate(url.AbsoluteUri);
        }
        bool MatchesPage(string value) { Uri uri; return Uri.TryCreate(value,UriKind.Absolute,out uri) && url.Equals(uri); }
        public void MakeManual() {
            if(!Solo)return;
            Automatic=false;if(Ready)Command("keepPlayingSolo");
        }
        static bool Number(object value,out double result) {
            result=0;
            if(!(value is int || value is long || value is double || value is decimal))return false;
            result=Convert.ToDouble(value,CultureInfo.InvariantCulture);return !double.IsNaN(result) && !double.IsInfinity(result);
        }
        bool ScreenPoint(object[] row,int index,out Point p) {
            double x,y;p=new Point();
            if(row.Length<index+2 || !Number(row[index],out x) || !Number(row[index+1],out y))return false;
            p=new Point(area.Left+x,area.Top+y);return true;
        }
        void Message(object sender, CoreWebView2WebMessageReceivedEventArgs e) {
            if(disposed || !MatchesPage(e.Source))return;
            object data=json.DeserializeObject(e.WebMessageAsJson);
            if(data is string) {
                if((string)data=="soloTaken") { Solo=false;Automatic=false; }
                if((string)data=="soloEnded" && Solo)pet.GameFinished(this);
                return;
            }
            var obj=data as Dictionary<string,object>;object home; Point p;
            if(obj!=null && obj.TryGetValue("releasePin",out home) && home is object[] && ScreenPoint((object[])home,0,out p)) {
                if(Ready && pet.releases.Badge!=null) {
                    double side=ReleaseStar.Target;
                    releasePin.Left=Math.Max(area.Left,Math.Min(area.Right-side,p.X-side/2));
                    releasePin.Top=Math.Max(area.Top,Math.Min(area.Bottom-side,p.Y-side/2));
                    if(!releasePin.IsVisible)releasePin.Show();
                }
                return;
            }
            if(obj!=null && obj.TryGetValue("home",out home) && home is object[] && ScreenPoint((object[])home,0,out p)){MovedHome=p;return;}
            var row=data as object[]; Point b,f;
            if(row==null||row.Length!=5||!(row[4] is bool)||!ScreenPoint(row,0,out b)||!ScreenPoint(row,2,out f))return;
            Foot=f;ballPoint=b;playing=(bool)row[4];
            if(!Ready){Ready=true;scene.Opacity=1;if(Solo && !Automatic)Command("keepPlayingSolo");pet.GameReady(this);if(!disposed){SyncReleasePin();timer.Start();}}
            if(!disposed)PositionControls();
        }
        void SyncReleasePin() {
            if(!Ready || disposed) return;
            bool visible = pet.releases.Badge != null;
            if(!visible && releasePin.IsVisible) releasePin.Hide();
            Command("setReleasePin",visible);
        }
        void PositionControls() {
            if(Solo || !playing || ball.Pressed)ball.Place(ballPoint,20*scale,20*scale);
            else if(ball.IsVisible)ball.Hide();
            if(badgeText.Length==0){if(badge.IsVisible)badge.Hide();return;}
            double w=badgeText=="✓"?TaskStatusBadge.CompletedHitWidth:Math.Max(23,badgeText.Length*8+9),h=badgeText=="✓"?TaskStatusBadge.CompletedHitHeight:20;
            badge.Place(new Point(Math.Max(area.Left+w/2,Math.Min(area.Right-w/2,Foot.X)),
                Math.Max(area.Top+h/2,Math.Min(area.Bottom-h/2,Foot.Y-131*scale-h/2))),w,h);
        }
        public void Sync(string coat,double newScale,bool needsAttention,string text,Brush background,Brush foreground) {
            if(!Ready || disposed)return;
            if(appliedCoat!=coat || scale!=newScale){appliedCoat=coat;scale=newScale;Command("setAppearance",coat,scale);}
            if(attention!=needsAttention){attention=needsAttention;Command("setAttention",needsAttention);}
            badgeText=text;badge.SetBadge(text,background,foreground);PositionControls();
        }
        internal Task<string> Evaluate(string script) { return view.CoreWebView2.ExecuteScriptAsync(script); }
        public async void Command(string name,params object[] args) {
            if(!Ready||disposed)return;
            try{await Evaluate("window.shibaDesktop."+name+"("+string.Join(",",args.Select(a=>json.Serialize(a)))+")");}
            catch(Exception ex){if(!disposed)pet.GameFailed(this,ex);}
        }
        public void PointCommand(string method,Point p) { Command(method,p.X-area.Left,p.Y-area.Top); }
        public void BadgeClicked(){pet.GameBadgeClicked();}
        public void ShowMenu(GameTarget target) {
            if(disposed || pet.ContextMenu.IsOpen)return;
            pet.ContextMenu.PlacementTarget=target;pet.ContextMenu.Placement=PlacementMode.MousePoint;pet.ContextMenu.IsOpen=true;
        }
        async void Tick() {
            if(disposed||!Ready)return;
            if(pet.ContextMenu.IsOpen){
                hoverSamples.Clear();
                if(!hoverMenuOpen){hoverMenuOpen=true;Command("interruptHover");}
                return;
            }
            hoverMenuOpen=false;
            double now=Stopwatch.GetTimestamp()*(1000d/Stopwatch.Frequency);
            bool frameDue=now>=nextGameFrame;
            if(!frameDue && playing && !Solo)return;
            var mouse=GameWindowStyles.Pointer(scene);
            bool test=mouse.HasValue && !ball.Pressed && !dog.Pressed && !(releasePin.IsVisible && new Rect(releasePin.Left,releasePin.Top,releasePin.Width,releasePin.Height).Contains(mouse.Value)) && !ball.Contains(mouse.Value) && !badge.Contains(mouse.Value)
                && new Rect(Foot.X-130*scale,Foot.Y-156*scale,260*scale,180*scale).Contains(mouse.Value);
            if(test){
                double x=mouse.Value.X-area.Left,y=mouse.Value.Y-area.Top;
                double pressed=System.Windows.Forms.Control.MouseButtons!=System.Windows.Forms.MouseButtons.None ? 1 : 0;
                var last=hoverSamples.Count>0 ? hoverSamples[hoverSamples.Count-1] : null;
                if(last==null || last[0]!=x || last[1]!=y || last[3]!=pressed){
                    if(hoverSamples.Count==12)hoverSamples.RemoveAt(0);
                    hoverSamples.Add(new[]{x,y,now,pressed});
                }
            }else {hoverSamples.Clear();leftHover=true;}
            if(ticking || !frameDue)return;
            nextGameFrame=(now-nextGameFrame>1000d/30 ? now : nextGameFrame)+1000d/30;
            ticking=true;
            try {
                string script="window.shibaDesktop.tick();";
                if(leftHover){script+="window.shibaDesktop.leaveDog();";leftHover=false;}
                if(test){
                    foreach(var sample in hoverSamples)sample[2]=now-sample[2];
                    script+="window.shibaDesktop.hoverDogSamples("+json.Serialize(hoverSamples)+")";
                    hoverSamples.Clear();
                }
                var hit=await Evaluate(script);
                if(disposed||dog.Pressed||pet.ContextMenu.IsOpen)return;
                var latest=GameWindowStyles.Pointer(scene);
                if(test && hit=="true" && latest.HasValue && (latest.Value-mouse.Value).Length<3)dog.Place(latest.Value,6,6);
                else if(dog.IsVisible)dog.Hide();
            } catch(Exception ex){if(!disposed)pet.GameFailed(this,ex);} finally{ticking=false;}
        }
        public void Dispose() {
            if(disposed)return;disposed=true;timer.Stop();SystemParameters.StaticPropertyChanged-=SystemChanged;
            if(pet.ContextMenu.PlacementTarget is GameTarget){pet.ContextMenu.IsOpen=false;pet.ContextMenu.PlacementTarget=null;}
            if(view.CoreWebView2!=null)view.CoreWebView2.WebMessageReceived-=Message;
            pet.releases.Changed-=SyncReleasePin;releasePin.Close();
            ball.Close();dog.Close();badge.Close();view.Dispose();scene.Content=null;scene.Close();
        }
    }
}
