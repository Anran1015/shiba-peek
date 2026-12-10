using System;
using System.Collections;
using System.Diagnostics;
using System.IO;
using System.Security.Cryptography;
using System.Windows.Media;
using System.Linq;
using System.Reflection;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Automation.Provider;
using System.Windows.Input;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Microsoft.Win32;

// Run next to a packaged ShibaPeek.exe and its Heads directory on a disposable Windows runner.
internal static class NapSmoke {
    const BindingFlags Instance = BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance;
    static object Field(object obj, string name) { return obj.GetType().GetField(name, Instance).GetValue(obj); }
    static object Call(object obj, string name, params object[] args) { return obj.GetType().GetMethod(name, Instance).Invoke(obj, args); }
    static void Check(bool ok, string detail) { if (!ok) throw new InvalidOperationException(detail); }

    static RadioButton[] Modes(ContextMenu menu) {
        var grid=menu.Items.OfType<MenuItem>().Select(item=>item.Header).OfType<UniformGrid>()
            .Single(item=>AutomationProperties.GetAutomationId(item)=="Modes");
        Check(grid.Rows==3 && grid.Columns==2,"Modes use three rows of two");
        return grid.Children.OfType<RadioButton>().ToArray();
    }

    static void Click(Window window, string title) {
        var menu = window.ContextMenu;
        menu.PlacementTarget = window;
        menu.IsOpen = true;
        try {
            var mode=Modes(menu).SingleOrDefault(i=>Equals(i.Content,title));
            if(mode!=null){mode.RaiseEvent(new RoutedEventArgs(ButtonBase.ClickEvent,mode)); return;}
            var top=menu.Items.OfType<MenuItem>();
            var item=top.Concat(top.SelectMany(i=>i.Items.OfType<MenuItem>())).Single(i=>Equals(i.Header,title));
            item.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent, item));
        } finally { menu.IsOpen = false; }
    }

    static T Appearance<T>(Window window, string id=null) where T : UIElement {
        return window.ContextMenu.Items.OfType<MenuItem>().Select(item=>item.Header).OfType<StackPanel>()
            .SelectMany(panel=>panel.Children.OfType<DockPanel>()).SelectMany(row=>row.Children.OfType<T>())
            .Single(control=>id==null || AutomationProperties.GetAutomationId(control)==id);
    }

    static void CheckGaze(Window pet) {
        var dog=(Grid)Field(pet,"dog");
        var left=new Point(-2*dog.Width,0);
        var right=new Point(3*dog.Width,0);
        var from=(Vector)Call(pet,"TrackGaze",left,1000.0,false);
        var first=(Vector)Call(pet,"TrackGaze",right,1016.0,true);
        var next=(Vector)Call(pet,"TrackGaze",right,1032.0,true);
        var target=(Vector)Call(pet,"TrackGaze",right,1048.0,false);
        Check(from.X<first.X && first.X<next.X && next.X<target.X && target.X>0,"Gaze eases across the face and reaches the target immediately with reduced motion");
    }

    static void CheckChoiceRows(Window window, string sourceLabel, string coatLabel, string[] coatNames, string expectedCoat) {
        var menu = window.ContextMenu;
        string phase=coatLabel+" menu, expected "+expectedCoat;
        Console.WriteLine("Checking "+phase);
        menu.PlacementTarget = window;
        menu.IsOpen = true;
        try {
            window.Dispatcher.Invoke(new Action(()=>{}), DispatcherPriority.Loaded);
            menu.UpdateLayout();
            var source = Appearance<ListBox>(window,"TaskSource");
            var coat = Appearance<ListBox>(window,"Coat");
            var modes = Modes(menu);
            var active = modes.Single(i=>i.IsChecked==true);
            Check(modes.Length==6 && modes.All(i=>i.ActualWidth>0 && i.ActualHeight==26),"Six equally high mode buttons");
            if (!SystemParameters.HighContrast) {
                Check(active.Background is SolidColorBrush && ((SolidColorBrush)active.Background).Color==Color.FromRgb(255,232,163),"Selected mode uses the honey highlight");
                var size = Appearance<Slider>(window);
                var track = size.Template.FindName("PART_Track",size) as Track;
                Check(track?.Thumb!=null && track.DecreaseRepeatButton.Command==Slider.DecreaseLarge && track.IncreaseRepeatButton.Command==Slider.IncreaseLarge,"Gold slider retains the native thumb and range commands");
            }
            var firstLabel = (TextBlock)AutomationProperties.GetLabeledBy(source);
            var secondLabel = (TextBlock)AutomationProperties.GetLabeledBy(coat);
            Check(firstLabel.Text==sourceLabel && secondLabel.Text==coatLabel,"Source and coat labels match the language");
            Check(firstLabel.TranslatePoint(new Point(),menu).X==secondLabel.TranslatePoint(new Point(),menu).X,"Labels are left-aligned");
            Check(source.ActualWidth==coat.ActualWidth && source.ActualHeight==coat.ActualHeight && source.ActualWidth>0 && source.ActualHeight>0,"Tracks have equal visible dimensions");
            foreach (var selector in new[]{source,coat}) {
                var selected=(ListBoxItem)selector.SelectedItem;
                foreach (var item in selector.Items.Cast<ListBoxItem>())
                    Check(item.ActualWidth>0 && Math.Abs(item.ActualWidth-selected.ActualWidth)<=1 && item.ActualHeight==selected.ActualHeight,"Equal hit targets in each row");
            }
            CheckCoatSwatches(window, coat, coatNames, expectedCoat, phase);
            var ghcp=source.Items.OfType<ListBoxItem>().Single(i=>i.Tag.ToString()=="Copilot");
            Check(Equals(ghcp.Content,"GHCP") && Equals(ghcp.ToolTip,"GitHub Copilot") && AutomationProperties.GetName(ghcp)=="GitHub Copilot","GHCP visible label with full accessible name");
        } finally { menu.IsOpen=false; }
    }

    static void CheckCoatSwatches(Window window, ListBox coats, string[] names, string expectedCoat, string phase) {
        string[] keys = { "black", "golden", "sesame", "white" };
        string[] fills = { "#FF333333", "#FFF3B546", "#FFA3907B", "#FFFFFFFF" };
        var items = coats.Items.Cast<ListBoxItem>().ToArray();
        var peers = UIElementAutomationPeer.CreatePeerForElement(coats).GetChildren();
        object selected=(coats.SelectedItem as ListBoxItem)?.Tag;
        string context=phase+", model="+Field(window,"coat")+", selected="+selected+", popup open="+window.ContextMenu.IsOpen+", popup visible="+window.ContextMenu.IsVisible;
        Check(Equals(Field(window,"coat"),expectedCoat) && Equals(selected,expectedCoat) && coats.SelectedItems.Count==1,"Current coat mismatch: "+context);
        Check(items.Select(item=>(string)item.Tag).SequenceEqual(keys) && peers.Count==items.Length,"Four coats in menu and UI Automation order: "+context);
        for (int i=0; i<items.Length; i++) {
            var item=items[i];
            var dot=(System.Windows.Shapes.Ellipse)item.Template.FindName("Swatch",item);
            var ring=(System.Windows.Shapes.Ellipse)item.Template.FindName("SelectionRing",item);
            var choice=peers[i].GetPattern(PatternInterface.SelectionItem) as ISelectionItemProvider;
            string detail=context+", item="+keys[i]+", IsSelected="+item.IsSelected+", item visible="+item.IsVisible;
            Check(dot!=null && ring!=null,"Missing swatch template part: "+detail);
            bool expectedSelected=keys[i]==expectedCoat;
            Check(peers[i].GetName()==names[i] && Equals(item.ToolTip,names[i]),"Expected label "+names[i]+", peer="+peers[i].GetName()+", tooltip="+item.ToolTip+": "+detail);
            Check(choice!=null && choice.IsSelected==expectedSelected && item.IsSelected==expectedSelected,"UI Automation selected="+choice?.IsSelected+", expected="+expectedSelected+": "+detail);
            string fill=(dot.Fill as SolidColorBrush)?.Color.ToString();
            Check(fill==fills[i],"Expected fill "+fills[i]+", actual="+fill+": "+detail);
            double gap=(ring.Width-dot.Width)/2-ring.StrokeThickness;
            Check(dot.Width>0 && dot.Width==dot.Height && ring.Width==ring.Height && gap>0,
                "Invalid circular swatch gap="+gap+", dot="+dot.Width+", ring="+ring.Width+", stroke="+ring.StrokeThickness+": "+detail);
            var visibility=expectedSelected ? Visibility.Visible : Visibility.Hidden;
            Check(ring.Visibility==visibility,"Expected ring Visibility="+visibility+", actual="+ring.Visibility+", effective IsVisible="+ring.IsVisible+": "+detail);
            if (i==3 || SystemParameters.HighContrast) {
                var edge=SystemParameters.HighContrast ? SystemColors.WindowTextColor.ToString() : "#FFB9B0A4";
                Check(dot.StrokeThickness>0 && (dot.Stroke as SolidColorBrush)?.Color.ToString()==edge,"Expected outline "+edge+", actual="+dot.Stroke+", thickness="+dot.StrokeThickness+": "+detail);
            }
            var expectedRing=SystemParameters.HighContrast ? SystemColors.HighlightColor : Color.FromRgb(164,121,33);
            Check((ring.Stroke as SolidColorBrush)?.Color==expectedRing,"Expected ring brush "+expectedRing+", actual="+ring.Stroke+": "+detail);
        }
    }

    static void CheckLiveCoatKeyboard(Window window, string[] names) {
        var menu=window.ContextMenu;
        // Settle owner activation and the previous popup close before opening the input fixture.
        window.Activate();
        window.Dispatcher.Invoke(new Action(()=>{}), DispatcherPriority.ApplicationIdle);
        menu.PlacementTarget=window;
        menu.IsOpen=true;
        try {
            WaitFor(window,()=>menu.IsOpen && menu.IsVisible && Appearance<ListBox>(window,"Coat").IsVisible,"Keyboard fixture needs a visible coat menu");
            menu.UpdateLayout();
            var coats=Appearance<ListBox>(window,"Coat");
            CheckCoatKeyboard(window,coats);
            CheckCoatSwatches(window,coats,names,"sesame","English keyboard selection");
            var item=(ListBoxItem)coats.SelectedItem;
            var dot=(System.Windows.Shapes.Ellipse)item.Template.FindName("Swatch",item);
            var ring=(System.Windows.Shapes.Ellipse)item.Template.FindName("SelectionRing",item);
            Check(menu.IsOpen && menu.IsVisible && item.IsVisible && ring.IsVisible,"Live popup must show the selected Sesame ring: menu open="+menu.IsOpen+", menu visible="+menu.IsVisible+", item visible="+item.IsVisible+", ring="+ring.Visibility);
            Check(dot.ActualWidth>0 && ring.ActualWidth-2*ring.StrokeThickness>dot.ActualWidth,"Live gap: dot="+dot.RenderSize+", ring="+ring.RenderSize+", stroke="+ring.StrokeThickness);
            // Reproduce the old assertion with a hidden ancestor, independently of popup timing.
            coats.Visibility=Visibility.Hidden;
            try {
                Check(item.IsSelected && ring.Visibility==Visibility.Visible && !ring.IsVisible,"Ancestor visibility must not change the selected swatch's template state");
            } finally { coats.Visibility=Visibility.Visible; }
        } finally { menu.IsOpen=false; }
    }

    static void CheckCoatKeyboard(Window window, ListBox coats) {
        var items=coats.Items.Cast<ListBoxItem>().ToArray();
        coats.UnselectAll();
        Check(coats.SelectedItem!=null && Equals(((ListBoxItem)coats.SelectedItem).Tag,Field(window,"coat")),"One swatch always indicates the active coat");
        // Enter the appearance controls from the menu, then tab from the source to the swatches.
        var appearance=window.ContextMenu.Items.OfType<MenuItem>().Single(row=>row.Header is StackPanel);
        appearance.Focus();
        PressKey(appearance,Key.Enter);
        var source=(ListBoxItem)Appearance<ListBox>(window,"TaskSource").SelectedItem;
        Check(source.MoveFocus(new TraversalRequest(FocusNavigationDirection.Next)) && coats.IsKeyboardFocusWithin,
            "Tab from the source must reach the coat row in the live menu, focus="+Keyboard.FocusedElement);
        Action<Key,int> choose=(key,index)=>{
            var from=(ListBoxItem)coats.SelectedItem;
            PressKey(from,key);
            Check(ReferenceEquals(coats.SelectedItem,items[index]) && items[index].IsSelected && Equals(Field(window,"coat"),items[index].Tag),
                "Key="+key+", from="+from.Tag+", expected="+items[index].Tag+", selected="+((ListBoxItem)coats.SelectedItem)?.Tag+", model="+Field(window,"coat"));
        };
        choose(Key.End,3);
        choose(Key.Left,2);
        choose(Key.Home,0);
        choose(Key.Right,1);
        choose(Key.Right,2);
        choose(Key.Space,2);
        choose(Key.Enter,2);
        var focus=(UIElement)items[2].Template.FindName("KeyboardFocus",items[2]);
        var expectedFocus=items[2].IsKeyboardFocused ? Visibility.Visible : Visibility.Hidden;
        Check(focus.Visibility==expectedFocus,"Focus cue expected="+expectedFocus+", actual="+focus.Visibility+", keyboard focus="+Keyboard.FocusedElement);
    }

    static void PressKey(UIElement target, Key key) {
        var press=new KeyEventArgs(Keyboard.PrimaryDevice,PresentationSource.FromVisual(target),Environment.TickCount,key){RoutedEvent=Keyboard.PreviewKeyDownEvent};
        target.RaiseEvent(press);
        Check(press.Handled,"Unhandled "+key+" on "+target.GetType().Name+" (keyboard focus: "+Keyboard.FocusedElement+")");
    }

    static void ChooseSource(Window window, string id) {
        var menu=window.ContextMenu; menu.PlacementTarget=window; menu.IsOpen=true;
        try {
            var source=Appearance<ListBox>(window,"TaskSource");
            source.SelectedItem=source.Items.OfType<ListBoxItem>().Single(item=>item.Tag.ToString()==id);
        } finally { menu.IsOpen=false; }
    }

    static void ChooseCoat(Window window, string key) {
        var menu=window.ContextMenu;
        menu.PlacementTarget=window;menu.IsOpen=true;
        try {
            var coats=Appearance<ListBox>(window,"Coat");
            coats.SelectedItem=coats.Items.OfType<ListBoxItem>().Single(i=>Equals(i.Tag,key));
        } finally { menu.IsOpen=false; }
    }

    static void Tasks(Window window, Assembly app, params string[] states) {
        var activity = Field(window, "activity");
        activity.GetType().GetField("Connected").SetValue(activity, true);
        var rows = (IList)Field(activity, "Entries");
        rows.Clear();
        foreach (var state in states) {
            var entry = Activator.CreateInstance(app.GetType("ShibaPeek.Entry"), true);
            entry.GetType().GetField("Id").SetValue(entry,Guid.NewGuid());
            entry.GetType().GetField("Title").SetValue(entry,state);
            var field = entry.GetType().GetField("State");
            field.SetValue(entry, Enum.Parse(field.FieldType, state));
            rows.Add(entry);
        }
        Call(window, "RefreshBadge");
    }

    static void CheckCompletionPresentation(Window window, Assembly app, Func<Window> newPet) {
        object snapshot = Activator.CreateInstance(app.GetType("ShibaPeek.Activity"),true);
        snapshot.GetType().GetField("Connected").SetValue(snapshot,true);
        var worker = Activator.CreateInstance(app.GetType("ShibaPeek.Entry"),true);
        worker.GetType().GetField("Id").SetValue(worker,Guid.NewGuid());
        worker.GetType().GetField("Title").SetValue(worker,"Running fixture");
        var status = worker.GetType().GetField("State"); status.SetValue(worker,Enum.Parse(status.FieldType,"Running"));
        ((IList)Field(snapshot,"Entries")).Add(worker);
        object sample = Activator.CreateInstance(app.GetType("ShibaPeek.CompletionSample"),true);
        var turn = Activator.CreateInstance(app.GetType("ShibaPeek.CompletionTurn"),true);
        turn.GetType().GetField("Id").SetValue(turn,"first-turn"); turn.GetType().GetField("Ordinal").SetValue(turn,1L);
        sample.GetType().GetField("Title").SetValue(sample,"Completed fixture");
        sample.GetType().GetField("Turn").SetValue(sample,turn);
        sample.GetType().GetField("CurrentUnread").SetValue(sample,true);
        ((IDictionary)Field(snapshot,"CompletionSamples")).Add(Guid.NewGuid(),sample);
        Call(window,"ApplyStatusSnapshot",snapshot);
        var sign = (TextBlock)Field(window,"sign");
        Check(sign.Text=="✓","Green completion outranks simultaneous running work");
        var target = (Grid)Field(window,"bubble");
        var chip = (Border)Field(target,"Face");
        Check(target.Width==34 && target.Height==30 && chip.Width==26 && chip.Height==24 && sign.FontSize==13 &&
            Equals(sign.Foreground,Brushes.White) && Equals(chip.Background,Brushes.ForestGreen),"Compact green chip inside the existing hit target");
        // A card closed before presentation must not acknowledge anything.
        Call(window,"OpenCard"); ((Window)Field(window,"card")).Close();
        Check(sign.Text=="✓","Closing an unpresented card does not acknowledge the reminder");
        var restored=newPet();
        try { Check(((TextBlock)Field(restored,"sign")).Text=="✓","Unseen completion is restored after restart"); }
        finally { restored.Close(); }

        Call(window,"OpenCard");
        var list=(StackPanel)Field(window,"rows");
        Func<bool> listsCompletion=()=>list.Children.OfType<Button>().Any(b=>b.Content is TextBlock && ((TextBlock)b.Content).Text.Contains("已完成  ·  Completed fixture"));
        WaitFor(window,()=>sign.Text=="···" && listsCompletion(),"Opening the visible card acknowledges the completion and keeps its row");
        Call(window,"ApplyStatusSnapshot",snapshot);
        Check(sign.Text=="···" && listsCompletion(),"Polling does not replay the badge or remove the displayed row");
        var seenAfterRestart=newPet();
        try { Check(((TextBlock)Field(seenAfterRestart,"sign")).Text!="✓","A displayed completion stays acknowledged across restart"); }
        finally { seenAfterRestart.Close(); }
        ((Window)Field(window,"card")).Close(); Call(window,"OpenCard");
        Check(!listsCompletion(),"Later opening does not replay the acknowledged row");
        var current=(Window)Field(window,"card");current.Hide();
        var newer = Activator.CreateInstance(app.GetType("ShibaPeek.CompletionTurn"),true);
        newer.GetType().GetField("Id").SetValue(newer,"second-turn");newer.GetType().GetField("Ordinal").SetValue(newer,2L);
        sample.GetType().GetField("Turn").SetValue(sample,newer);
        Call(window,"ApplyStatusSnapshot",snapshot);
        Check(sign.Text=="✓","A new completion while hidden remains pending");
        current.Show();WaitFor(window,()=>sign.Text=="···" && listsCompletion(),"Showing the card acknowledges the later turn");
        var third = Activator.CreateInstance(app.GetType("ShibaPeek.CompletionTurn"),true);
        third.GetType().GetField("Id").SetValue(third,"third-turn");third.GetType().GetField("Ordinal").SetValue(third,3L);
        sample.GetType().GetField("Turn").SetValue(sample,third);
        Call(window,"ApplyStatusSnapshot",snapshot);
        WaitFor(window,()=>sign.Text=="···" && listsCompletion(),"A new completion rendered during the visit is acknowledged once");
        current.Close();Call(window,"OpenCard");Check(!listsCompletion(),"Closing drops this visit's retained rows");
        ((Window)Field(window,"card")).Close();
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

    static int TileIndex(Image marks) {
        var tile = ((CroppedBitmap)marks.Source).SourceRect;
        return tile.Y / 80 * 12 + tile.X / 80;
    }

    static int LetterAlpha(Window window, Image marks, int slot) {
        int index = TileIndex(marks);
        double phase = index >= 96 ? new[] {0.18, 0.50, 0.82}[slot] : (index - slot * 18) / 52.0;
        double x = 12 + 48 * phase + 2.2 * Math.Sin(phase * Math.PI * 1.5);
        double y = 65 - 49 * phase;
        var host = (UIElement)window.Content;
        window.UpdateLayout();
        var point = marks.TranslatePoint(new Point(x * marks.ActualWidth / 80, y * marks.ActualHeight / 80), host);
        var bitmap = new RenderTargetBitmap((int)Math.Ceiling(window.Width * 2), (int)Math.Ceiling(window.Height * 2), 192, 192, System.Windows.Media.PixelFormats.Pbgra32);
        bitmap.Render(host);
        var pixels = new byte[7 * 7 * 4];
        bitmap.CopyPixels(new Int32Rect((int)(point.X*2)-3,(int)(point.Y*2)-3,7,7), pixels,7*4,0);
        int alpha = 0;
        for (int i=3;i<pixels.Length;i+=4) alpha = Math.Max(alpha, (int)pixels[i]);
        return alpha;
    }

    static byte[] PixelHash(BitmapSource source) {
        var image = new FormatConvertedBitmap(source, PixelFormats.Bgra32, null, 0);
        var pixels = new byte[image.PixelWidth * image.PixelHeight * 4];
        image.CopyPixels(pixels, image.PixelWidth * 4, 0);
        using (var sha = SHA256.Create()) return sha.ComputeHash(pixels);
    }

    static void CheckPackagedArt(Assembly app, string originals) {
        var root = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "Heads");
        int checkedFiles = 0;
        foreach (string file in Directory.GetFiles(originals,"*.png")) {
            string name = Path.GetFileNameWithoutExtension(file);
            if (name.EndsWith("master")) continue;
            string plain = Path.Combine(root,name+".png");
            Check(File.Exists(plain) != File.Exists(plain+".lzms"),"One copy per image: " + name);
            var art = Activator.CreateInstance(app.GetType("ShibaPeek.Art"),new object[]{"black"});
            var actual = (BitmapSource)Call(art,"Load",name);
            using (var stream = File.OpenRead(file)) {
                var expected = BitmapDecoder.Create(stream, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad).Frames[0];
                Check(actual.PixelWidth==expected.PixelWidth && actual.PixelHeight==expected.PixelHeight && PixelHash(actual).SequenceEqual(PixelHash(expected)), "Pixel mismatch: "+name);
            }
            checkedFiles++;
        }
        Console.WriteLine("Verified lossless decoded pixels of " + checkedFiles + " runtime images.");
    }

    static void CheckCuriousPortrait(Window window,bool left) {
        var dog=(Grid)Field(window,"dog"); var neck=(Grid)Field(window,"curiousFace");
        var fur=(Image)Field(window,"fur"); var body=(Image)Field(window,"curiousBody");var head=(Image)Field(window,"curiousHead");
        var pose=Field(window,"curious");
        Call(window,"RenderDog");
        Func<int,int,Point> point=(x,y)=>new Point(x*dog.Width/330,y*dog.Height/189);
        foreach (var p in new[]{point(79,53),point(160,120),point(37,164),point(241,55)})
            Check((bool)Call(window,"ContainsCuriousPixel",p),"Head, back, paw and tail accept a curious gesture");
        Check(!(bool)Call(window,"ContainsCuriousPixel",point(304,60)),"Ignore transparent padding");
        if (SystemParameters.ClientAreaAnimation) {
            Call(window,"CancelCurious");
            Call(window,"ObserveCurious",point(240,55),0d);Call(window,"ObserveCurious",point(254,55),100d);Call(window,"ObserveCurious",point(240,55),190d);
            Check((bool)Call(pose,"Animating",670d),"Shaking at the tail should tilt the head");
            Call(window,"SetCuriousAngle",14d);
            var tilt=(RotateTransform)neck.RenderTransform;
            Check(Math.Abs(tilt.CenterX-dog.Width*76/330)<.001 && Math.Abs(tilt.CenterY-dog.Height*132/189)<.001 &&
                  (left?-1:1)*tilt.Angle==14,"Rightward screen tilt in either placement");
            Check(head.Visibility==Visibility.Visible && body.Visibility==Visibility.Visible && fur.Clip!=null &&
                  ReferenceEquals(head.Parent,neck)&&ReferenceEquals(((Image)Field(window,"lids")).Parent,neck)&&
                  ReferenceEquals(((Grid)Field(window,"pupilsClip")).Parent,neck),"Separate body and tail; head, eyelids and gaze share the neck pivot");
            Check((bool)Call(window,"ContainsCuriousPixel",tilt.Transform(point(79,53))),"Tilted hat/head still accepts input");
            Call(window,"CancelCurious");
            Check(fur.Clip==null && head.Visibility==Visibility.Hidden && tilt.Angle==0,"Restores the exact original sprite");
        }
    }

    static void CheckWalkingBlink(Window window) {
        var blink = Field(window,"awakeBlink");
        var dog = (Grid)Field(window,"dog");
        var overlay = (Image)Field(window,"walkLids");
        var route = Field(window,"wanderRoute");
        var pose = route.GetType().GetProperty("Pose").GetValue(route);
        int frame = (int)Field(pose,"WalkFrame");
        Check((int)Field(pose,"LedgeFrame")<0 && (int)Field(pose,"Blend")<0,"Walking test starts in a supported pose");
        double now = ((Stopwatch)Field(window,"clock")).Elapsed.TotalMilliseconds;
        Call(blink,"Reset"); Call(blink,"Trigger",now);
        Call(window,"DrawWanderPose",now+80);
        if (SystemParameters.ClientAreaAnimation) {
            var artwork = Field(window,"wanderArt");
            object[] args = {frame,3,null};
            var tile = (BitmapSource)artwork.GetType().GetMethod("Eyelids").Invoke(artwork,args);
            var offset = (Point)args[2];
            Check(ReferenceEquals(overlay.Source,tile) && ReferenceEquals(overlay.Parent,dog) && !overlay.IsHitTestVisible,
                  "Independent eyelids share the sprite transform and do not intercept hits");
            Check(overlay.Visibility==Visibility.Visible && Math.Abs(overlay.Margin.Left-offset.X*dog.Width/328)<.001 &&
                  Math.Abs(overlay.Margin.Top-offset.Y*dog.Height/314)<.001 && Math.Abs(overlay.Width-tile.PixelWidth*dog.Width/328)<.001 &&
                  Math.Abs(overlay.Height-tile.PixelHeight*dog.Height/314)<.001,"Scaled and aligned closed eyes during walking");
        } else Check(overlay.Visibility==Visibility.Hidden,"Reduced motion suppresses walking blink");
        Call(window,"DrawWanderPose",now+190);
        Check(overlay.Visibility==Visibility.Hidden,"The dog reopens its eyes after 190 ms");
    }

    static void CheckReleaseMenu(Assembly app) {
        string path = @"Software\ShibaPeek\Tests\" + Guid.NewGuid().ToString("N");
        Window pet = null;
        try {
            using(var key = Registry.CurrentUser.CreateSubKey(path)) {
                key.SetValue("petLanguage","zh");
                key.SetValue("releaseReminders",0);
                key.SetValue("releaseLastNotified","999.0.0");
                key.SetValue("releaseLastCheckUtc",DateTime.UtcNow.ToString("O"));
            }
            Func<Window> launch = () => (Window)Activator.CreateInstance(app.GetType("ShibaPeek.PetWindow"),
                Instance,null,new object[]{path},null);
            pet = launch(); pet.Show(); pet.UpdateLayout();
            var row=pet.ContextMenu.Items.OfType<MenuItem>().Single(i=>Equals(i.Header,"更新到 v999.0.0"));
            Check(!row.IsCheckable && row.Icon is System.Windows.Shapes.Ellipse,"New version marks the menu row, even for an old opt-out");
            Check(!pet.ContextMenu.Items.OfType<MenuItem>().Any(i=>Equals(i.Header,"提醒我有新版本")),"No notification toggle");
        } finally { if(pet!=null)pet.Close(); Registry.CurrentUser.DeleteSubKeyTree(path,false); }
    }

    [STAThread] static int Main(string[] args) {
        try { VerifyPackage(args); return 0; }
        catch (Exception failure) { Console.Error.WriteLine(failure); return 1; }
    }

    static void VerifyPackage(string[] args) {
        var app = Assembly.LoadFrom(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "ShibaPeek.exe"));
        Check(app.GetName().Version == new Version(0, 1, 10, 0), "Wrong Windows executable version");
        LanguageChecks.Verify(app);
        Console.WriteLine("Checking packaged artwork and motion...");
        CheckPackagedArt(app, args.Single());
        AwakeBlinkChecks.Verify(app);
        CuriousTiltChecks.Verify(app);
        CardDismissalChecks.Verify(app);
        DockedHoverChecks.Verify(app);
        WanderArtworkChecks.Verify(app);
        var application = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        Console.WriteLine("Checking head-pat artwork...");
        HeadPatArtworkChecks.Verify(app);
        Console.WriteLine("Checking head-pat input and keyboard...");
        HeadPatInputChecks.Verify(app);
        Console.WriteLine("Checking task preview and footer...");
        TaskPreviewChecks.Verify(app);
        Console.WriteLine("Checking live local and remote badges...");
        LiveBadgeChecks.Verify(app);
        Console.WriteLine("Checking release and language menus...");
        CheckReleaseMenu(app);
        ReleaseMenuChecks.Verify(app);
        string prefs=@"Software\ShibaPeek\Tests\"+Guid.NewGuid().ToString("N");
        Func<Window> newPet=()=>(Window)Activator.CreateInstance(app.GetType("ShibaPeek.PetWindow"),
            Instance,null,new object[]{prefs},null);
        using (var key=Registry.CurrentUser.CreateSubKey(prefs)) {
            key.SetValue("petLanguage","zh");
            key.SetValue("coat","unknown-coat");
        }
        var window = newPet();
        try {
            Check(Equals(Field(window,"coat"),"black"),"Unknown saved coats fall back to black");
            window.Show();
            Click(window,"English");
            var languageMenu=(MenuItem)window.ContextMenu.Items[window.ContextMenu.Items.Count-1];
            Check(Equals(languageMenu.Header,"Language / 语言") && languageMenu.Items.OfType<MenuItem>().Single(i=>i.IsChecked).Header.Equals("English"),"Language selector switches immediately");
            var englishCoats=new[]{"Black","Red","Sesame","White"};
            CheckChoiceRows(window,"Source","Coat",englishCoats,"black");
            CheckLiveCoatKeyboard(window,englishCoats);
            CheckChoiceRows(window,"Source","Coat",englishCoats,"sesame");
            Check(Modes(window.ContextMenu).Any(i=>i.Tag.ToString()=="Edge" && Equals(i.Content,"Dock to edge")),"English mode titles keep their stable tags");
            var localizedPet=newPet();
            try { Check(Modes(localizedPet.ContextMenu).Any(i=>Equals(i.Content,"Dock to edge")) &&
                      Equals(((ListBoxItem)Appearance<ListBox>(localizedPet,"Coat").SelectedItem).Tag,"sesame"),"A new window restores English and the selected Sesame coat"); }
            finally { localizedPet.Close(); }
            Click(window,"Use System Language");
            using (var key=Registry.CurrentUser.OpenSubKey(prefs)) Check(key.GetValue("petLanguage")==null,"Restores system language preference");
            Click(window,"简体中文");
            CheckChoiceRows(window,"任务来源","毛色",new[]{"黑柴","赤柴","胡麻柴","白柴"},"sesame");
            var poll=(DispatcherTimer)Field(window,"poll");
            Check(!poll.IsEnabled && Field(window,"taskSource").ToString()=="Off" && !(bool)Field(window,"polling"),"New installation is a standalone pet");
            Call(window,"OpenCard");Check(Field(window,"card")==null,"Standalone pet does not open Codex tasks");
            var slider=Appearance<Slider>(window);
            Check(slider.Minimum==100 && slider.Maximum==200 && slider.Value==120,"Displayed scale range and default");
            slider.Value=200;Check((double)Field(window,"zoom")==2.5,"200% keeps the supported physical maximum");
            slider.Value=100;Check((double)Field(window,"zoom")==1.25,"100% is the old 125%");
            slider.Value=120;
            Call(window,"SetPetVisible",false);
            Check(!window.IsVisible,"Hide pet from the shared menu");
            Call(window,"OpenTrayMenu");
            try {
                Check(window.ContextMenu.IsOpen && Appearance<ListBox>(window,"Coat").Items.Count==4,"Tray opens the four coat choices while hidden");
                window.ContextMenu.Items.OfType<MenuItem>().Single(i=>Equals(i.Header,"显示桌宠")).RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent));
            } finally { window.ContextMenu.IsOpen=false; }
            Check(window.IsVisible,"Show pet from the tray");
            ChooseCoat(window,"golden");
            Click(window,"找自由");
            var roaming=window.GetType().GetProperty("RoamingActive",Instance);
            var oldArtwork=Field(window,"wanderArt");
            ChooseCoat(window,"sesame");
            Check((bool)roaming.GetValue(window) && !ReferenceEquals(oldArtwork,Field(window,"wanderArt")) &&
                  Equals(Field(Field(window,"wanderArt"),"coat"),"sesame"),"Switching to Sesame refreshes the artwork while wandering");
            CheckWalkingBlink(window);
            Call(window,"DragWandering",window.Left+18,window.Top+5);
            Call(window,"FinishWanderingDrag");
            Check((bool)roaming.GetValue(window),"Dropping a wandering pet preserves its mode");
            Click(window,"趴下休息");
            CheckGaze(window);
            Check(!(bool)roaming.GetValue(window) && (bool)Field(window,"desktop"),"Rest settles and stops wandering");
            Console.WriteLine("Checking native pointer head pat...");
            HeadPatPointerChecks.Verify(window);
            ChooseSource(window,"Codex");
            Check(poll.IsEnabled && poll.Interval==TimeSpan.FromMilliseconds(1200) && Field(window,"taskSource").ToString()=="Codex","Codex starts polling at the native fallback cadence after opt-in");
            ((DispatcherTimer)Field(window,"poll")).Stop();
            WaitFor(window, () => !(bool)Field(window,"polling"), "Initial status poll");
            Console.WriteLine("Checking native single and double clicks with task cards...");
            HeadPatPointerChecks.VerifyTaskCardClicks(window);
            var sign = (TextBlock)Field(window, "sign");
            foreach (var left in new[] {false,true}) foreach (var coat in new[] {"black","golden","sesame","white"}) {
                Click(window,"趴下休息");
                var workArea = SystemParameters.WorkArea;
                window.Left = left ? workArea.Left + 20 : workArea.Right - window.Width - 20;
                Click(window,"一边儿去");
                Click(window,"一边儿去");
                Check((bool)Field(window,"left") == left, "Dock at nearest edge and stay there on repeat");
                ChooseCoat(window, coat);
                Tasks(window,app,"Running","Done");
                Click(window,"趴下休息");
                CheckCuriousPortrait(window,left);
                Click(window,"打个盹");
                Click(window,"打个盹");
                var modes = Modes(window.ContextMenu);
                Check(modes.Select(i=>(string)i.Content).SequenceEqual(new[]{"一边儿去","找自由","趴下休息","打个盹","接球","自己玩球"}) &&
                    modes.Count(i => i.IsChecked==true)==1 && Equals(modes.Single(i=>i.IsChecked==true).Content,"打个盹"),"Six shared modes; only nap selected");
                Check(Frame(window)>0 && sign.Text=="✓", "Completion badge outranks concurrent running work during nap");
                WaitFor(window, () => Frame(window)==8, "Eyes did not close");
                var image = (CroppedBitmap)((Image)Field(window,"fur")).Source;
                string prefix = coat=="black" ? "" : coat+"-";
                string sheet = prefix + (left ? "full-nap-left.png" : "full-nap.png");
                Check(ReferenceEquals(image.Source, Call(Field(window,"art"), "Load", Path.GetFileNameWithoutExtension(sheet))), "Sleep sprite " + sheet);
                Check(image.SourceRect==new Int32Rect(990,189,330,189), "Last closed-eye frame");
                Check(((Image)Field(window,"lids")).Visibility==Visibility.Hidden, "Awake eyes on sleeping dog");
                var marks = (Image)Field(window,"sleepMarks");
                string expectedMarks = left ? "sleep-marks-left.png" : "sleep-marks.png";
                var tile = (CroppedBitmap)marks.Source;
                Check(marks.IsVisible && !marks.IsHitTestVisible && ReferenceEquals(tile.Source, Call(Field(window,"art"), "Load", Path.GetFileNameWithoutExtension(expectedMarks))), "Sleep letters overlay");
                foreach (int target in new[]{28,40,48}) {
                    WaitFor(window, () => TileIndex(marks)%96 >= target && TileIndex(marks)%96 <= target+2, "Animation clock");
                    int alpha = LetterAlpha(window, marks, 0);
                    if (target==28) Check(alpha>220,"Solid Z");
                    if (target==40) Check(alpha>70 && alpha<195 && LetterAlpha(window, marks, 1)>220,"Independent Z fade");
                    if (target==48) Check(alpha<50,"Outgoing Z fades away");
                }
                Tasks(window,app,"Reply","Running","Done");
                Check(sign.Text=="1" && Frame(window)==8, "Pending input during nap");
                Tasks(window,app,"Done");
                Check(sign.Text=="✓" && Frame(window)==8, "Completion during nap");
                if (left) {
                    var dog = (Grid)Field(window,"dog");
                    foreach (var button in new[]{UIElement.MouseLeftButtonDownEvent, UIElement.MouseLeftButtonUpEvent})
                        dog.RaiseEvent(new MouseButtonEventArgs(Mouse.PrimaryDevice,Environment.TickCount,MouseButton.Left){RoutedEvent=button});
                } else Click(window,"趴下休息");
                WaitFor(window, () => Frame(window)==0, "Wake action");
                Check(!marks.IsVisible && sign.Text=="✓" && Field(window,"card")==null,"Waking should keep the badge and card state");
                Console.WriteLine("PASS " + sheet + ": nap, live badge changes, wake");
            }
            var tail = Activator.CreateInstance(app.GetType("ShibaPeek.AwakeTail"), true);
            int bursts=0; bool active=false;
            for (int ms=0; ms<60000; ms+=25) {
                int f=(int)Call(tail,"Sample",(double)ms,true);
                Check(f>=0 && f<145,"Awake tail atlas range");
                if(f!=0 && !active) bursts++;
                active = f!=0;
            }
            Check(bursts>=3 && bursts<=18,"Intermittent awake tail bursts");
            for (int ms=60000;ms<65000;ms+=25) Check((int)Call(tail,"Sample",(double)ms,false)==0,"Tail during sleep/reduced motion");
            for (int ms=65000;ms<68000;ms+=25) Check((int)Call(tail,"Sample",(double)ms,true)==0,"Wake restarts the delay");
            var timer = Activator.CreateInstance(app.GetType("ShibaPeek.Nap"),true);
            Call(timer,"Advance",180001d,true,true,false);
            Check((int)timer.GetType().GetProperty("Frame").GetValue(timer)==0,"Busy automatic nap");
            Call(timer,"Advance",360002d,true,false,false);
            Check((int)timer.GetType().GetProperty("Frame").GetValue(timer)==8,"Quiet automatic nap with reduced motion");
            CheckCompletionPresentation(window,app,newPet);
            Console.WriteLine("Checking task card and hover clicks...");
            CardPointerChecks.Verify(window);
            CardPointerChecks.VerifyDockHover(window);
            Tasks(window,app,"Approval","Running","Done");
            Check(sign.Text=="1","Approval takes priority over running and done");
            ChooseSource(window,"Copilot");
            Check(Field(window,"taskSource").ToString()=="Copilot" && poll.IsEnabled && poll.Interval==TimeSpan.FromSeconds(1) && Field(window,"card")==null && sign.Text!="1", "Switching sources clears Codex rows, badge and card");
            var afterSwitch=newPet();
            try { Check(Field(afterSwitch,"taskSource").ToString()=="Copilot", "Restores Copilot after restart"); }
            finally { afterSwitch.Close(); }
            ChooseSource(window,"Off");
            Check(!poll.IsEnabled && sign.Text.Length==0 && Field(window,"card")==null,"Opt-out stops polling and hides task UI");
            using(var key=Registry.CurrentUser.OpenSubKey(prefs)) {
                Check(Equals(key.GetValue("showCodexTaskStatus"),0) && Equals(key.GetValue("coat"),"white"),"Persisted task setting and coat");
            }
            using(var key=Registry.CurrentUser.CreateSubKey(prefs)) {
                key.SetValue("percent",175); key.DeleteValue("petTaskSource"); key.SetValue("showCodexTaskStatus",1);
            }
            var restored=newPet();
            try { Check(Field(restored,"taskSource").ToString()=="Codex", "Existing opted-in Codex users retain their provider");
                  Check(Appearance<Slider>(restored).Value==140 && (double)Field(restored,"zoom")==1.75,"Legacy scale retains its size after relaunch"); }
            finally { restored.Close(); }
        } finally { window.Close();application.Shutdown();Registry.CurrentUser.DeleteSubKeyTree(prefs,false); }
    }
}
