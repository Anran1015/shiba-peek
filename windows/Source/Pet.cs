using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Microsoft.Win32;

namespace ShibaPeek {
    internal static class Program {
        [STAThread] public static void Main(string[] args) {
            if (args.Length > 0 && args[0] == "--apply-release") {
                PetLanguage.Initialize(PetLanguage.ReadPreference(PetWindow.DefaultPrefs), args);
                ReleaseInstaller.ApplyAsHelper(args, text => MessageBox.Show(text, "Shiba Peek"));
                return;
            }
            RunPet(args);
        }
        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining)]
        static void RunPet(string[] args) {
            using (var mutex = new Mutex(false, ReleaseInstaller.AppMutex)) {
                try { if (!mutex.WaitOne(0)) return; } catch (AbandonedMutexException) { }
                try {
                    var application = new Application();
                    var pet = new PetWindow();
                    pet.Loaded += (s,e) => ReleaseInstaller.WindowReady(args);
                    application.Run(pet);
                } catch (Exception e) {
                    if (!ReleaseInstaller.IsRestart(args)) MessageBox.Show(PetLanguage.Text("Shiba Peek could not start. Extract the entire ZIP first.", "柴犬启动失败。请先完整解压 ZIP。") + Environment.NewLine + e.Message, "Shiba Peek");
                } finally { mutex.ReleaseMutex(); }
            }
        }
    }
    internal sealed class Art {
        readonly string prefix;
        readonly Dictionary<string,BitmapSource> images=new Dictionary<string,BitmapSource>();
        readonly Dictionary<string,BitmapSource> frames=new Dictionary<string,BitmapSource>();
        public Art(string coat) { prefix=coat=="black"?"":coat+"-"; }
        public BitmapSource Image(string name) { return Load(prefix + name); }
        public BitmapSource LoadAsset(string name) { return Load(name); }
        public BitmapSource SleepMarks(bool mirrored, int frame) {
            return CropTile(mirrored ? "sleep-marks-left" : "sleep-marks", frame % 12, frame / 12, 12, 16);
        }
        BitmapSource Load(string name) {
            BitmapSource value; if(images.TryGetValue(name,out value)) return value;
            var file=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"Heads",name+".png");
            string packed = file + ".lzms";
            using (Stream stream = File.Exists(packed)
                ? (Stream)new MemoryStream(PackedArtwork.Expand(File.ReadAllBytes(packed)), false)
                : File.OpenRead(file)) {
                var bitmap = BitmapDecoder.Create(stream, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad).Frames[0];
                bitmap.Freeze();
                return images[name] = bitmap;
            }
        }
        public BitmapSource Tile(string name,int c,int r,int columns,int rows) {
            return CropTile(prefix + name, c, r, columns, rows);
        }
        internal BitmapSource CropTile(string name,int c,int r,int columns,int rows) {
            var key=name+":"+c+":"+r;BitmapSource img;if(frames.TryGetValue(key,out img)) return img;
            var source=Load(name);int w=source.PixelWidth/columns,h=source.PixelHeight/rows;
            var crop=new CroppedBitmap(source,new Int32Rect(c*w,r*h,w,h));crop.Freeze();return frames[key]=crop;
        }
    }
    internal sealed partial class PetWindow : Window {
        readonly Canvas scene=new Canvas(); readonly Grid dog=new Grid(), pupilsClip=new Grid();
        readonly Image fur=new Image(), lids=new Image(), backing=new Image(), pupils=new Image();
        readonly TaskStatusBadge bubble=new TaskStatusBadge(15,new Thickness(5,1,5,1));
        readonly TextBlock sign;
        readonly Image sleepMarks = new Image { IsHitTestVisible = false, Stretch = Stretch.Fill, Visibility = Visibility.Hidden };
        readonly Image walkLids = new Image { IsHitTestVisible = false, Stretch = Stretch.Fill,
            HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top, Visibility = Visibility.Hidden };
        readonly AwakeBlink awakeBlink = new AwakeBlink();
        readonly Nap nap = new Nap();
        readonly AwakeTail awakeTail = new AwakeTail();
        readonly ReleaseReminder releases;
        bool tasksActive, resumeWander;
        TaskSource taskSource;
        bool taskStatusEnabled { get { return taskSource != TaskSource.Off; } }
        bool? savedHeading;
        PetTray tray;
        CancellationTokenSource statusRead;
        int statusGeneration;
        readonly Stopwatch clock=Stopwatch.StartNew(); readonly DispatcherTimer animation=new DispatcherTimer(),poll=new DispatcherTimer();
        readonly string home=Environment.GetEnvironmentVariable("CODEX_HOME")??Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),".codex");
        readonly string copilotHome=Environment.GetEnvironmentVariable("COPILOT_HOME")??Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),".copilot");
        CopilotActivityReader copilotReader;
        Activity.QuestionCache questionCache=new Activity.QuestionCache();
        Activity activity=new Activity(); Art art; string coat="black"; bool desktop,left,hover,held,dragged,polling,closed;
        double zoom=1.5, x=double.NaN,y=double.NaN; Point down,origin;
        Activity latestRead = new Activity();
        CompletionLedger completions;
        string completionKey;
        readonly Dictionary<string,CompletionLedger> unsavedLedgers=new Dictionary<string,CompletionLedger>();
        bool completionSavePending;
        readonly Dictionary<Guid,Entry> completionsShownInCard = new Dictionary<Guid,Entry>();
        bool cardRendered, acknowledgementQueued;
        Window card;
        TaskCardOutsideClick outsideCard;
        readonly StackPanel rows=new StackPanel(); string listKey=null;
        internal const string DefaultPrefs=@"Software\ShibaPeek\WindowsPreview";
        readonly string Prefs;
        const double BadgeHeight=28;
        static double Clamp(double x,double low,double high) { return Math.Min(Math.Max(x,low),Math.Max(low,high)); }
        string Pose { get {return desktop?"full":hover?"hover":"rest";} }
        readonly UsageTelemetry usage;
        readonly DispatcherTimer usageTimer = new DispatcherTimer { Interval = TimeSpan.FromMinutes(1) };
        public PetWindow() : this(DefaultPrefs, UsageTelemetry.Installed(), "codex-ipc") { }
        internal PetWindow(string preferencesPath) : this(preferencesPath, null, null) { }
        internal PetWindow(string preferencesPath, UsageTelemetry usage) : this(preferencesPath, usage, null) { }
        internal PetWindow(string preferencesPath, UsageTelemetry usage, string localCodexPipe) {
            codexPipeName = localCodexPipe;
            this.usage = usage;
            usageTimer.Tick += async (s,e) => { if (usage != null) await usage.Heartbeat(); };
            Prefs=preferencesPath;
            PetLanguage.Initialize(PetLanguage.ReadPreference(Prefs), Environment.GetCommandLineArgs().Skip(1).ToArray());
            Title="Shiba Peek";WindowStyle=WindowStyle.None;ResizeMode=ResizeMode.NoResize;AllowsTransparency=true;
            Background=Brushes.Transparent;Topmost=true;ShowInTaskbar=false;ShowActivated=false;SizeToContent=SizeToContent.Manual;
            using(var k=Registry.CurrentUser.OpenSubKey(Prefs)) if(k!=null) {
                var alias=k.GetValue(DevBoxPreference) as string;
                if (ExplicitDevBoxApprovals.ValidAlias(alias)) selectedDevBox=alias;
                taskSource=TaskSources.Restore(k.GetValue("petTaskSource"), k.GetValue("showCodexTaskStatus"));
                resumeWander=Equals(k.GetValue("wandering",0),1);
                if(k.GetValue("wanderRight") is int) savedHeading=Equals(k.GetValue("wanderRight"),1);
                coat=k.GetValue("coat","black") as string; if(coat!="white"&&coat!="golden")coat="black";
                zoom=Clamp(Convert.ToInt32(k.GetValue("percent",150))/100.0,1.25,2.50);left=Equals(k.GetValue("left",0),1);desktop=Equals(k.GetValue("desktop",0),1);
                if(k.GetValue("x") is int) x=(int)k.GetValue("x");if(k.GetValue("y") is int)y=(int)k.GetValue("y");
            }
            committedSize = (int)Math.Round(zoom * 100 / ScaleAt100);
            if (usage != null) usage.Appearance = () => Tuple.Create(coat, committedSize);
            art=new Art(coat); Content=scene;scene.ClipToBounds=true;scene.Children.Add(dog);scene.Children.Add(bubble);sign=bubble.Label;
            dog.RenderTransformOrigin=new Point(.5,.5);foreach(var im in new[]{fur,backing,pupils,lids}){ im.Stretch=Stretch.Fill; RenderOptions.SetBitmapScalingMode(im,BitmapScalingMode.HighQuality); }
            SetUpPortrait();
            sleepMarks.HorizontalAlignment = HorizontalAlignment.Left;
            sleepMarks.VerticalAlignment = VerticalAlignment.Top;
            RenderOptions.SetBitmapScalingMode(walkLids,BitmapScalingMode.HighQuality);
            dog.Children.Add(walkLids);
            dog.Children.Add(sleepMarks);
            SetUpHeadPat();
            IsVisibleChanged += (s,e) => { if (!IsVisible) { CancelHeadInput();CancelBlink();dockedTaskHover.Interrupt(); } };
            StateChanged += (s,e) => { if (WindowState == WindowState.Minimized) { CancelHeadInput();CancelBlink();dockedTaskHover.Interrupt(); } };
            dog.MouseEnter+=(s,e)=>{if(!held){hover=true; TriggerBlink();LayoutPet();}};
            MouseLeave+=(s,e)=>Dispatcher.BeginInvoke(new Action(()=>{if(!held && !IsMouseOver && !ContextMenu.IsOpen && !dockedPreview){hover=false;LayoutPet();}}));
            dog.MouseLeftButtonDown+=Down;dog.MouseMove+=Move;dog.MouseLeftButtonUp+=Up;
            dog.LostMouseCapture+=(s,e)=>{
                if (held && dragged && RoamingActive) FinishWanderingDrag();
                if (held) { headPressed=secondHeadPress=false; CancelHeadInput(); }
                held=false;
            };
            bool badgePressed=false;
            bubble.MouseLeftButtonDown+=(s,e)=>{CancelHeadInput();badgePressed=true;};
            bubble.MouseLeave+=(s,e)=>badgePressed=false;
            bubble.MouseLeftButtonUp+=(s,e)=>{
                e.Handled=true;
                if(badgePressed) { badgePressed=false;OpenCard(); }
            };
            ContextMenu=new ContextMenu();
            ContextMenu.Opened+=(s,e)=>{CancelHeadInput();dockedTaskHover.Interrupt();CancelCurious();ResetGameIdle();if (PetLanguage.RefreshSystem()) RefreshLanguageSurfaces();BuildMenu();};
            ContextMenu.Closed+=(s,e)=>{hover=dockedPreview || dog.IsMouseOver;LayoutPet();Save();};
            ContextMenuOpening+=(s,e)=>{
                if (RoamingActive && e.CursorLeft>=0 && e.CursorTop>=0 && !bubble.IsMouseOver && !HitWanderingDog(Mouse.GetPosition(this))) e.Handled=true;
            };
            if (taskStatusEnabled) {
                if (taskSource == TaskSource.Copilot) copilotReader=new CopilotActivityReader();
                LoadCompletions();
            }
            releases = new ReleaseReminder(this, Prefs);
            releases.RecordUsage = action => usage?.Record(action);
            BuildMenu();LayoutPet();RenderDog();RefreshBadge();
            animation.Interval=TimeSpan.FromMilliseconds(40);animation.Tick+=(s,e)=>RenderDog();
            poll.Interval=TaskPollInterval(taskSource);poll.Tick+=(s,e)=>Refresh();
            Loaded+=(s,e)=>{
                if (usage != null) { usageTimer.Start(); _ = usage.Heartbeat(); }
                if(tray==null) tray=new PetTray(OpenTrayMenu);
                LayoutPet();
                if(resumeWander) { resumeWander=false; StartWandering(savedHeading ?? left); }
                RefreshBadge();animation.Start();
                if(taskStatusEnabled) { poll.Start(); Refresh(); }
            };
            Closing+=(s,e)=>{
                usageTimer.Stop();
                if (usage != null) usage.Dispose();
                StopOutsideCardListener();
                closed=true;CancelHeadInput();animation.Stop();poll.Stop();CancelStatusRead();
                if(GameOpen) StopDesktopGame();
                SaveCompletions(); Save();
            };
            Closed+=(s,e)=>{if(tray!=null)tray.Dispose();SystemParameters.StaticPropertyChanged-=ScreenChanged;};
            SystemParameters.StaticPropertyChanged+=ScreenChanged;
        }
        void ScreenChanged(object sender,System.ComponentModel.PropertyChangedEventArgs e) { if(e.PropertyName=="WorkArea") Dispatcher.BeginInvoke(new Action(LayoutPet)); }
        void Save() {
            using(var k=Registry.CurrentUser.CreateSubKey(Prefs)) { k.SetValue("coat",coat);k.SetValue("percent",(int)Math.Round(zoom*100));k.SetValue("left",left?1:0);k.SetValue("desktop",desktop?1:0);
                k.SetValue("petTaskSource",taskSource.ToString().ToLowerInvariant());
                k.SetValue("showCodexTaskStatus",taskSource==TaskSource.Codex?1:0);
                k.SetValue("wandering",RoamingActive || resumeWander ? 1 : 0);
                if(RoamingActive)k.SetValue("wanderRight",WanderHeadingRight?1:0);
                if(!double.IsNaN(x))k.SetValue("x",(int)Math.Round(x)); if(!double.IsNaN(y))k.SetValue("y",(int)Math.Round(y)); }
        }
        void LayoutPet() {
            if(RoamingActive) { LayoutWandering();return; }
            var wa=double.IsNaN(x)||double.IsNaN(y) ? WanderSurfaces.WorkArea(this) : WanderSurfaces.WorkAreaAt(this,new Point(x+1,y+1));
            var img=art.Image(Pose);dog.Width=desktop?img.PixelWidth*zoom/3:44.8*zoom;dog.Height=dog.Width*img.PixelHeight/img.PixelWidth;
            sleepMarks.Width = dog.Width * 80 / 330;
            sleepMarks.Height = dog.Height * 80 / 189;
            sleepMarks.Margin = new Thickness(dog.Width * 136 / 330, dog.Height * 3 / 189, 0, 0);
            double normalWidth=desktop?dog.Width:Math.Ceiling((hover?34.4:24)*zoom), normalHeight=dog.Height+BadgeHeight;
            // The mitten can extend beyond the resting bitmap. Keep the dog and badge at their screen anchors.
            double side=headPatStartedAt.HasValue ? dog.Width*24/330 : 0;
            double top=headPatStartedAt.HasValue ? Math.Max(0,dog.Height*64/189-BadgeHeight) : 0;
            Width=normalWidth+2*side;Height=normalHeight+top;
            if(double.IsNaN(y))y=wa.Top+wa.Height*.55;
            if(desktop && double.IsNaN(x))x=left?wa.Left+24:wa.Right-normalWidth-24;
            double anchorX=desktop?Clamp(x,wa.Left,wa.Right-normalWidth):(left?wa.Left:wa.Right-normalWidth);
            double anchorY=Clamp(y,wa.Top,wa.Bottom-normalHeight);
            Left=anchorX-side;Top=anchorY-top;
            if(desktop){x=anchorX;y=anchorY;}dog.RenderTransform=new ScaleTransform(left?-1:1,1);
            Canvas.SetLeft(dog,!desktop&&left?normalWidth-dog.Width:side);Canvas.SetTop(dog,BadgeHeight+top);
            if (headPatStartedAt.HasValue) {
                headPatVisual.Width=dog.Width*378/330;headPatVisual.Height=dog.Height*253/189;
                Canvas.SetLeft(headPatVisual,-side);Canvas.SetTop(headPatVisual,-dog.Height*64/189);
            }
            bubble.Measure(new Size(double.PositiveInfinity,BadgeHeight));double bw=bubble.DesiredSize.Width;
            double anchor=desktop?normalWidth*(left?.785:.215):normalWidth*.5; Canvas.SetLeft(bubble,side+Clamp(anchor-bw/2,0,normalWidth-bw));Canvas.SetTop(bubble,top+2);
            Canvas.SetLeft(headPatAction,side);Canvas.SetBottom(headPatAction,0);
            if(card!=null)PlaceCard();
        }
        void RenderDog() {
            if(closed)return;
            headPatAction.Visibility=CanPatHead ? Visibility.Visible : Visibility.Collapsed;
            if(IsLoaded && !manuallyHidden && !ContextMenu.IsOpen)AdvanceGameIdle();
            if(GameOpen || manuallyHidden) { CancelHeadInput();dockedTaskHover.Interrupt();CancelBlink(); return; }
            var elapsed=clock.Elapsed.TotalMilliseconds;bool motion=SystemParameters.ClientAreaAnimation;
            if (!desktop || RoamingActive || held || headPatStartedAt.HasValue || nap.Sleeping) {
                lastGazeMs=null; gazeDirection=default(Vector);
            }
            TrackDockedTasks(elapsed);
            if(RoamingActive) { CancelCurious(); RenderWandering(elapsed);return; }
            walkLids.Visibility = Visibility.Hidden;
            bool wasSleeping = nap.Sleeping;
            nap.Advance(elapsed, desktop && card == null && !(held && dragged), tasksActive, motion);
            if (!wasSleeping && nap.Sleeping) usage?.Record(UsageAction.AutomaticNap);
            if (RenderHeadPat(elapsed)) return;
            if (!CanTilt) CancelCurious();
            bool showMarks = desktop && nap.MarksFrame.HasValue;
            sleepMarks.Visibility = showMarks ? Visibility.Visible : Visibility.Hidden;
            if (showMarks) {
                sleepMarks.Source = art.SleepMarks(left, nap.MarksFrame.Value);
            }
            int tailFrame = awakeTail.Sample(elapsed, desktop && motion && !nap.Sleeping && nap.Frame == 0);
            int phase = SampleBlink(elapsed, true, desktop);
            if (desktop && nap.Frame > 0) {
                int tile = nap.Frame - 1;
                fur.Source = art.Tile(left ? "full-nap-left" : "full-nap", tile % 4, tile / 4, 4, 2);
                backing.Visibility = pupilsClip.Visibility = lids.Visibility = Visibility.Hidden;
                return;
            }
            string pose=Pose;
            fur.Source = tailFrame > 0 ? art.Tile("wag-atlas",tailFrame%12,tailFrame/12,12,13) : art.Image(pose);
            SetCuriousAngle(curious.Angle(elapsed));
            var p=Mouse.GetPosition(dog);
            if (curiousRotation.Angle != 0) p=curiousRotation.Inverse.Transform(p);
            var gaze = desktop && !held ? TrackGaze(p,elapsed,motion) : default(Vector);
            if(desktop&&!held&&phase!=3) {
                backing.Visibility=pupilsClip.Visibility=Visibility.Visible;lids.Visibility=Visibility.Hidden;
                backing.Source=art.Tile("full-gaze",phase,0,6,3);pupils.Source=art.Tile("full-gaze",phase,1,6,3);
                var mask=new ImageBrush(art.Tile("full-gaze",phase,2,6,3)){Stretch=Stretch.Fill};mask.Freeze();pupilsClip.OpacityMask=mask;
                double openness=phase==0?1:phase==1?.64:phase==2?.24:phase==4?.37:.75;
                double nx=gaze.X,ny=gaze.Y,radius=gaze.Length;
                pupils.RenderTransform=new TranslateTransform(nx*GazeGain(radius*2.18)*dog.Width*.020026,
                    ny*GazeGain(radius*3)*dog.Height*.021477*openness);
            } else { backing.Visibility=pupilsClip.Visibility=Visibility.Hidden;lids.Visibility=phase==0?Visibility.Hidden:Visibility.Visible;if(phase>0)lids.Source=art.Tile(pose+"-blink",phase-1,0,5,1); }
        }
        Vector gazeDirection;
        double? lastGazeMs;

        Vector TrackGaze(Point cursor, double now, bool animate) {
            double dx=cursor.X-dog.Width*.21474, dy=cursor.Y-dog.Height*.45695;
            double length=Math.Sqrt(dx*dx+dy*dy+Math.Pow(dog.Width*.17,2));
            var target=new Vector(dx/length,dy/length);
            double elapsed=lastGazeMs.HasValue ? Math.Max(0,now-lastGazeMs.Value) : 50;
            lastGazeMs=now;
            gazeDirection += (target-gazeDirection)*(animate ? 1-Math.Exp(-elapsed/52) : 1);
            if ((target-gazeDirection).Length<.001) gazeDirection=target;
            return gazeDirection;
        }

        bool CanBlink {
            get { return !headPatStartedAt.HasValue && IsVisible && WindowState != WindowState.Minimized && !manuallyHidden && !GameOpen && !nap.Sleeping && !nap.Asleep && SystemParameters.ClientAreaAnimation; }
        }
        void SetBlinkCadence() {
            var interval = TimeSpan.FromMilliseconds(awakeBlink.Active || curious.Animating(clock.Elapsed.TotalMilliseconds) || (headPatStartedAt.HasValue && !patReduced) ? 16 : 40);
            if (animation.Interval != interval) animation.Interval = interval;
        }
        void CancelBlink() {
            awakeBlink.Reset();
            CancelCurious();
            lids.Visibility = walkLids.Visibility = Visibility.Hidden;
            SetBlinkCadence();
        }
        void TriggerBlink(bool manual=false) {
            if (!CanBlink || (RoamingActive && (wanderRoute.Pose.LedgeFrame >= 0 || wanderRoute.Pose.Blend >= 0))) return;
            bool started = awakeBlink.Trigger(clock.Elapsed.TotalMilliseconds);
            if (manual && started) usage?.Record(UsageAction.Pet);
            SetBlinkCadence();
        }
        int SampleBlink(double elapsedMs, bool hasEyeArt, bool automatic) {
            int phase = awakeBlink.Sample(elapsedMs, hasEyeArt && CanBlink, automatic);
            SetBlinkCadence();
            return phase;
        }
        static double GazeGain(double d) { return d<.000001 ? 1 : Math.Tanh(d)/d; }
        Point ScreenPoint(MouseEventArgs e) { var p=e.GetPosition(this);return new Point(Left+p.X,Top+p.Y); }
        void Down(object s,MouseButtonEventArgs e) {
            if (RoamingActive && !HitWanderingDog(e.GetPosition(this))) return;
            BeginHeadPress(e.GetPosition(dog),e.ClickCount);
            dockedTaskHover.Interrupt();CancelCurious(); ResetGameIdle();held=true;dragged=false;down=ScreenPoint(e);
            origin=headPatStartedAt.HasValue ? new Point(x,y) : new Point(Left,Top);dog.CaptureMouse();e.Handled=true;
        }
        void Move(object s,MouseEventArgs e) {
            if(!held||e.LeftButton!=MouseButtonState.Pressed)return;var p=ScreenPoint(e);var delta=p-down;
            if(!dragged && Math.Abs(delta.X)+Math.Abs(delta.Y)<6)return;
            if (!dragged) {
                headPressed=secondHeadPress=false; singleHeadTap.Stop(); EndHeadPat();
                if(card!=null)card.Close();
                nap.Wake(clock.Elapsed.TotalMilliseconds);
            }
            if(RoamingActive) { dragged=true;DragWandering(origin.X+delta.X,origin.Y+delta.Y);return; }
            if(!dragged&&!desktop){desktop=true;origin.X=left?down.X-12:down.X-art.Image("full").PixelWidth*zoom/3+12;}
            dragged=true;x=origin.X+delta.X;y=origin.Y+delta.Y;LayoutPet();
        }
        void Up(object s,MouseButtonEventArgs e) {
            if(!held)return;var p=ScreenPoint(e);held=false;dog.ReleaseMouseCapture();e.Handled=true;
            if(dragged){
                usage?.Record(UsageAction.Drag);
                if(RoamingActive){FinishWanderingDrag();return;}
                var area=WanderSurfaces.WorkAreaAt(this,p);
                if(p.X-area.Left<=12 || area.Right-p.X<=12)Dock(p.X-area.Left<=12,area);else Save();return;
            }
            if (FinishHeadPress(e.GetPosition(dog))) return;
            PerformPetTap();
        }
        void PerformPetTap() {
            if(card!=null){if(desktop){DismissCard();return;} card.Close();}
            bool waking = nap.Asleep;
            nap.Wake(clock.Elapsed.TotalMilliseconds);
            if (waking) { RenderDog(); usage?.Record(UsageAction.Wake); return; }
            if(!desktop){desktop=true;x=Left;LayoutPet();Save();usage?.Record(UsageAction.Rest);}
            else if(taskStatusEnabled)OpenCard();else TriggerBlink(true);
        }
        void Dock(bool side, Rect area) {
            CancelHeadInput();
            dockedTaskHover.RearmAfterClose(false);
            nap.Wake(clock.Elapsed.TotalMilliseconds);
            if(card!=null) card.Close();
            desktop=false;left=side;hover=false;
            x=side ? area.Left : area.Right-2;
            y=Clamp(Top,area.Top,area.Bottom-Height);
            LayoutPet();Save();
        }

        void CancelStatusRead() {
            statusGeneration++;
            StopCodexNotifications();
            if(statusRead!=null) statusRead.Cancel();
            statusRead=null;
            polling=false;
        }

        static TimeSpan TaskPollInterval(TaskSource source) {
            return TimeSpan.FromMilliseconds(source == TaskSource.Copilot ? 1000 : 1200);
        }

        void SetTaskSource(TaskSource source) {
            if (source == taskSource) return;
            dockedTaskHover.Interrupt();
            poll.Stop();
            CancelStatusRead();
            if (card != null) card.Close();
            SaveCompletions();
            completionSavePending=false;
            completions=null;
            taskSource=source;
            if (devBoxMenu!=null) devBoxMenu.Visibility=source==TaskSource.Codex ? Visibility.Visible : Visibility.Collapsed;
            usage?.RecordSource(source.ToString().ToLowerInvariant());
            ResetTaskPreview();
            poll.Interval=TaskPollInterval(source);
            questionCache=new Activity.QuestionCache();
            copilotReader=source==TaskSource.Copilot ? new CopilotActivityReader() : null;
            latestRead=new Activity();
            activity=new Activity();
            if (taskStatusEnabled) LoadCompletions();
            RefreshBadge();
            Save();
            if (taskStatusEnabled && IsLoaded) { poll.Start(); Refresh(); }
        }

        async void Refresh() {
            if(!taskStatusEnabled || polling || closed) return;
            WatchCodexFiles();
            var generation=statusGeneration;
            var cache=questionCache;
            var copilot=copilotReader;
            var ui=Dispatcher;
            using(var read=new CancellationTokenSource()) {
                statusRead=read;polling=true;
                Activity next=null;
                bool observedHooks=false;
                try {
                    next=await Task.Run(()=>{
                        if (copilot!=null) return copilot.Read(copilotHome,read.Token);
                        var snapshot=Activity.Read(home,cache,read.Token);
                        observedHooks=snapshot.Connected && CodexHooksObserved(home);
                        return snapshot;
                    },read.Token).ConfigureAwait(false);
                } catch(OperationCanceledException) when(read.IsCancellationRequested) {
                } finally {
                    // The window can be used without a WPF SynchronizationContext at the call site.
                    // Commit the result and release the active slot together on its actual dispatcher.
                    try {
                        await ui.InvokeAsync(()=>{
                            if(!ReferenceEquals(statusRead,read)) return;
                            statusRead=null;polling=false;
                            if(next==null || closed || generation!=statusGeneration || !taskStatusEnabled) return;
                            approvalHooksObserved=observedHooks;
                            if (taskSource == TaskSource.Codex) OnCodexDiskRead(next);
                            else ApplyStatusSnapshot(next);
                            if (refreshAfterRead) { refreshAfterRead=false; Refresh(); }
                        }).Task.ConfigureAwait(false);
                    } catch(OperationCanceledException) when(ui.HasShutdownStarted || ui.HasShutdownFinished) { }
                }
            }
        }
        void LoadCompletions() {
            if (completions == null) {
                // Preserve the original Codex storage key for existing acknowledgements.
                using (var hash = System.Security.Cryptography.SHA256.Create()) {
                    var path = Path.GetFullPath(taskSource==TaskSource.Copilot ? copilotHome : home).TrimEnd(Path.DirectorySeparatorChar).ToUpperInvariant();
                    completionKey = (taskSource==TaskSource.Copilot ? "copilotCompletionRemindersV1_" : "completionRemindersV1_") + BitConverter.ToString(hash.ComputeHash(System.Text.Encoding.UTF8.GetBytes(path))).Replace("-", "");
                }
                if (!unsavedLedgers.TryGetValue(completionKey,out completions)) {
                    string saved=null;
                    using (var key=Registry.CurrentUser.OpenSubKey(Prefs)) if (key!=null) saved=key.GetValue(completionKey) as string;
                    completions=CompletionLedger.Restore(saved);
                }
            }
            activity=completions.Display(latestRead);
        }
        void SaveCompletions() {
            if (completionSavePending) {
                unsavedLedgers[completionKey]=completions;
                completionSavePending=false;
            }
            if (unsavedLedgers.Count==0) return;
            try {
                using (var key=Registry.CurrentUser.CreateSubKey(Prefs)) foreach (var name in unsavedLedgers.Keys.ToArray()) {
                    key.SetValue(name,unsavedLedgers[name].Serialize(),RegistryValueKind.String);
                    unsavedLedgers.Remove(name);
                }
            } catch(Exception e) when (e is IOException || e is UnauthorizedAccessException || e is System.Security.SecurityException) {
                // Keep the in-memory receipt and retry on the next poll or shutdown.
            }
        }
        void ApplyStatusSnapshot(Activity next) {
            latestRead=next;
            completionSavePending |= completions.Observe(next,DateTimeOffset.UtcNow.ToUnixTimeMilliseconds());
            activity=completions.Display(next);
            if (desktopStreamReady) {
                var excluded=activity.Entries.Where(row => row.HostId == null && codexProjection.IsExcluded(row.Id)).ToArray();
                completionSavePending |= completions.Acknowledge(excluded);
                activity.Entries.RemoveAll(row => row.HostId == null && codexProjection.IsExcluded(row.Id));
                foreach (var id in completionsShownInCard.Keys.Where(codexProjection.IsExcluded).ToArray()) completionsShownInCard.Remove(id);
            }
            SaveCompletions();
            RefreshBadge();
            if (card!=null) ShowRows();
        }
        void AcknowledgeAfterRender(Window opened) {
            if (PreviewingTasks || opened==null || !ReferenceEquals(card,opened) || !cardRendered || acknowledgementQueued || !opened.IsVisible ||
                opened.WindowState==WindowState.Minimized || completions==null || completions.PendingCount==0) return;
            acknowledgementQueued=true;
            // WPF's Loaded priority follows layout/render. If the card closes, hides, or is replaced
            // before then, nothing is acknowledged. Always use the rows still on this exact card.
            opened.Dispatcher.BeginInvoke(DispatcherPriority.Loaded,new Action(()=>{
                if (!ReferenceEquals(card,opened)) return;
                acknowledgementQueued=false;
                if (PreviewingTasks || !taskStatusEnabled || !opened.IsVisible || opened.WindowState==WindowState.Minimized) return;
                var shown=rows.Children.OfType<Button>().Select(button=>button.Tag as Entry)
                    .Where(entry=>entry!=null && entry.State==State.Done && entry.Completion!=null).ToArray();
                if (!completions.Acknowledge(shown)) return;
                foreach (var entry in shown) completionsShownInCard[entry.Id]=entry;
                completionSavePending=true;
                SaveCompletions();
                activity=completions.Display(latestRead);
                RefreshBadge();
            }));
        }
        void ChooseLanguage(string choice) {
            var previous = PetLanguage.Choice;
            PetLanguage.Select(choice);
            using (var key=Registry.CurrentUser.CreateSubKey(Prefs)) {
                if (PetLanguage.Choice == PetLanguage.SystemChoice) key.DeleteValue(PetLanguage.PreferenceKey, false);
                else key.SetValue(PetLanguage.PreferenceKey, PetLanguage.Choice);
            }
            if (previous != PetLanguage.Choice) usage?.RecordLanguage(PetLanguage.Choice);
            RefreshLanguageSurfaces();
            PopulateMenu(true);
        }
        void RefreshLanguageSurfaces() {
            UpdateHeadPatActionLabel();
            RefreshBadge();
            if (card == null) return;
            UpdateCardLabels();
            listKey = null;
            ShowRows();
        }
        Button cardCollapse;
        TextBlock cardHeading;
        void UpdateCardLabels() {
            string collapse = PetLanguage.Text("Collapse tasks", "收起任务");
            cardCollapse.ToolTip=collapse;
            System.Windows.Automation.AutomationProperties.SetName(cardCollapse,collapse);
            cardHeading.Text=taskSource.Title()+PetLanguage.Text(" tasks", " 任务");
            card.Title=taskSource.Title()+PetLanguage.Text(" · Shiba tasks", " · 柴犬任务");
        }
        void RefreshBadge() {
            int count = activity.Attention;
            bool working = activity.Entries.Any(entry => entry.State == State.Running);
            bool done = count == 0 && activity.Entries.Any(entry => entry.State == State.Done);
            // A retained receipt is a visual reminder; live work still drives pet behavior.
            bool liveWork=taskSource==TaskSource.Copilot ? latestRead.Entries.Any(e=>e.State!=State.Done) : latestRead.Entries.Count>0;
            tasksActive = taskStatusEnabled && (liveWork || count > 0 || working);
            if (PreviewingTasks) {
                count=taskPreview==TaskPreview.Attention ? 3 : 0;
                working=taskPreview==TaskPreview.Working;
                done=taskPreview==TaskPreview.Done;
            }
            if (!taskStatusEnabled) sign.Text = "";
            else if (count > 0) sign.Text = count > 99 ? "99+" : count.ToString();
            else if (done) sign.Text = "✓";
            else if (working) sign.Text = "···";
            else sign.Text = PreviewingTasks || activity.Connected ? "" : "–";
            bubble.Set(sign.Text, count > 0 ? Brushes.Sienna : done ? Brushes.ForestGreen : Brushes.White,
                count > 0 || done ? Brushes.White : Brushes.DimGray);
            bubble.Visibility = sign.Text.Length == 0 ? Visibility.Hidden : Visibility.Visible;
            if (tray!=null) tray.Update(sign.Text,TrayLabel(count,done,working));
            LayoutPet();
        }
        string TrayLabel(int count, bool done, bool working) {
            if (!taskStatusEnabled) return PetLanguage.Text("Shiba Peek desktop pet", "柴犬桌宠");
            if (PreviewingTasks) return PetLanguage.Text("Sample status", "示例状态");
            if (count > 0) {
                string english = count == 1 ? "{0} chat needs you" : "{0} chats need you";
                return String.Format(PetLanguage.Text(english,"{0} 个聊天需要你"), count);
            }
            string provider = taskSource.Title();
            if (done) return provider+PetLanguage.Text(" task completed", " 任务已完成");
            if (working) return provider+PetLanguage.Text(" is working", " 正在工作");
            string status = activity.Connected ? PetLanguage.Text("Connected to ", "已连接 ") : PetLanguage.Text("Connecting to ", "正在连接 ");
            return status+provider;
        }
        void PlaceCard(){
            var a=WanderSurfaces.WorkArea(this);
            double petLeft=headPatStartedAt.HasValue?x:Left, petTop=headPatStartedAt.HasValue?y:Top;
            double petWidth=headPatStartedAt.HasValue?dog.Width:Width;
            card.Left=Clamp(petLeft+petWidth+8+card.Width<=a.Right?petLeft+petWidth+8:petLeft-card.Width-8,a.Left,a.Right-card.Width);
            card.Top=Clamp(petTop,a.Top,a.Bottom-card.Height);
        }
        void DismissCard() {
            if (card == null) return;
            card.Close();
            usage?.Record(UsageAction.Collapse);
        }
        void OpenCard() {
            if (!taskStatusEnabled) return;
            if (card!=null) {DismissCard();return;}
            ShowTaskCard(false);
        }
        void ShowTaskCard(bool fromDockHover) {
            if (!taskStatusEnabled || card!=null) return;
            ResetGameIdle();
            nap.Wake(clock.Elapsed.TotalMilliseconds);
            dockedPreview = fromDockHover;
            if (fromDockHover) {
                if (!hover) {hover=true;LayoutPet();}
            } else { desktop=true;LayoutPet();Save(); }
            var list=new ScrollViewer{Content=rows,VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
            var panel=new DockPanel();
            var header=new DockPanel{Margin=new Thickness(10,6,8,2)};
            var collapse=cardCollapse=new Button{Content="−",Width=27,Height=24};
            collapse.Click+=(s,e)=>DismissCard();
            DockPanel.SetDock(collapse,System.Windows.Controls.Dock.Right);header.Children.Add(collapse);
            header.Children.Add(cardHeading=new TextBlock{FontWeight=FontWeights.SemiBold,VerticalAlignment=VerticalAlignment.Center});
            DockPanel.SetDock(header,System.Windows.Controls.Dock.Top);panel.Children.Add(header);
            taskFooter=new TaskCardFooter();DockPanel.SetDock(taskFooter,System.Windows.Controls.Dock.Bottom);
            panel.Children.Add(taskFooter);panel.Children.Add(list);
            card=new Window{Width=320,Height=285,Owner=this,ShowInTaskbar=false,ShowActivated=!fromDockHover,Topmost=true,ResizeMode=ResizeMode.NoResize,
                WindowStyle=WindowStyle.ToolWindow,Background=Brushes.White,Content=panel};
            UpdateCardLabels();
            var opened=card;
            opened.ContentRendered+=(s,e)=>{if(ReferenceEquals(card,opened)){cardRendered=true;AcknowledgeAfterRender(opened);}};
            opened.IsVisibleChanged+=(s,e)=>{WatchCard(opened);AcknowledgeAfterRender(opened);};
            opened.StateChanged+=(s,e)=>{WatchCard(opened);AcknowledgeAfterRender(opened);};
            opened.Closed+=(s,e)=>{
                StopOutsideCardListener();list.Content=null;opened.Content=null;card=null;cardHeading=null;cardCollapse=null;taskFooter=null;cardRendered=false;
                acknowledgementQueued=false;completionsShownInCard.Clear();listKey=null;dockedPreview=false;
                if(fromDockHover) {
                    bool sameVisit=!desktop && IsVisible && !closed && OnVisibleDockPixels(false);
                    dockedTaskHover.RearmAfterClose(sameVisit);
                    if (!desktop && !closed) {hover=sameVisit;LayoutPet();}
                }
            };
            ShowRows();PlaceCard();opened.Show();WatchCard(opened);
            usage?.Record(fromDockHover ? UsageAction.HoverCard : UsageAction.Card);
        }
        void StopOutsideCardListener() {
            if(outsideCard!=null) { outsideCard.Dispose();outsideCard=null; }
        }
        void WatchCard(Window opened) {
            if(!ReferenceEquals(card,opened))return;
            if(closed || !opened.IsVisible || opened.WindowState==WindowState.Minimized) {StopOutsideCardListener();return;}
            if(outsideCard==null && new System.Windows.Interop.WindowInteropHelper(opened).Handle!=IntPtr.Zero)
                outsideCard=new TaskCardOutsideClick(this,opened,e=>bubble.IsMouseOver || (dog.IsMouseOver && (!RoamingActive || HitWanderingDog(e.GetPosition(this)))),()=>{if(ReferenceEquals(card,opened))DismissCard();});
        }
        static string TaskStateLabel(State state) {
            switch (state) {
                case State.Approval: return PetLanguage.Text("Needs approval", "需要批准");
                case State.Reply: return PetLanguage.Text("Needs your reply", "等你回复");
                case State.Review: return PetLanguage.Text("Needs review", "需要查看");
                case State.Done: return PetLanguage.Text("Completed", "已完成");
                default: return PetLanguage.Text("Running", "进行中");
            }
        }
        void ShowRows(){
            var view=TaskCardRows();
            int running=(PreviewingTasks ? view : latestRead).Entries.Count(e=>e.State==State.Running);
            taskFooter.Update(taskSource,activity.Connected,approvalHooksObserved || desktopStreamReady || (remoteReady && !codexDisk.Connected),PreviewingTasks,running);
            taskFooter.ShowDevBox(taskSource==TaskSource.Codex && !PreviewingTasks ? selectedDevBox : null, remoteReady);
            string key=taskPreview.ToString()+(view.Connected?"1":"0")+string.Join("|",view.Entries.Select(e=>e.HostId+"/"+e.Id.ToString()+e.State+e.Title+
                (e.Completion==null?"":"/"+e.Completion.Id+"/"+e.Completion.Ordinal+"/"+e.Completion.EndedMs)));
            if(key==listKey){AcknowledgeAfterRender(card);return;}
            listKey=key;rows.Children.Clear();rows.Margin=new Thickness(12);
            if (PreviewingTasks) rows.Children.Add(new TextBlock { Text=PetLanguage.Text("Preview mode", "演示模式"),
                FontSize=11, Foreground=Brushes.SaddleBrown, Margin=new Thickness(0,0,0,6) });
            if (view.Entries.Count==0) {
                string empty = view.Connected ? PetLanguage.Text("All quiet", "现在很安静")
                    : String.Format(PetLanguage.Text("Waiting for local {0} data", "等待兼容的本机 {0} 数据"), taskSource.Title());
                rows.Children.Add(new TextBlock { Text=empty, TextWrapping=TextWrapping.Wrap });
            }
            foreach (var entry in view.Entries) {
                string title=String.IsNullOrEmpty(entry.Title) ? PetLanguage.Text("Untitled task", "未命名任务") : entry.Title;
                var button=new Button { Tag=entry, Content=new TextBlock { Text=TaskStateLabel(entry.State)+"  ·  "+title,TextWrapping=TextWrapping.Wrap },
                    HorizontalContentAlignment=HorizontalAlignment.Left, Margin=new Thickness(0,0,0,5), Padding=new Thickness(7) };
                var source=taskSource;
                var link=PreviewingTasks ? null : source.SessionLink(entry.Id,entry.HostId);
                button.IsEnabled=link!=null;
                button.Click+=(s,e)=>{
                    if (link==null) return;
                    try {
                        Process.Start(new ProcessStartInfo(link){UseShellExecute=true});
                        var action = source==TaskSource.Copilot ? UsageAction.OpenCopilot : UsageAction.OpenCodex;
                        if (source==TaskSource.Codex && link.Contains("?hostId=")) action=UsageAction.OpenRemote;
                        usage?.Record(action);
                    }
                    catch(System.ComponentModel.Win32Exception) { MessageBox.Show(String.Format(PetLanguage.Text("Open {0} to view this chat.", "请打开 {0} 查看此聊天。"), source.Title()),"Shiba Peek"); }
                };
                rows.Children.Add(button);
            }
            AcknowledgeAfterRender(card);
        }
    }
}
