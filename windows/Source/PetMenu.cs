using System;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;

namespace ShibaPeek {
    internal sealed partial class PetWindow {
        enum PetMode { Edge, Rest, Wander, Fetch, Solo, Nap }
        static readonly string[] CoatKeys = { "black", "golden", "sesame", "white" };
        const double ScaleAt100 = 1.25;
        bool manuallyHidden;
        int committedSize;

        PetMode CurrentMode {
            get {
                if (GameOpen) return SoloMode ? PetMode.Solo : PetMode.Fetch;
                if (RoamingActive) return PetMode.Wander;
                if (!desktop) return PetMode.Edge;
                return nap.Sleeping ? PetMode.Nap : PetMode.Rest;
            }
        }

        void SelectMode(PetMode mode) {
            CancelHeadInput();
            ResetGameIdle();
            if (manuallyHidden) SetPetVisible(true);
            if (mode == PetMode.Rest) FocusHeadPatAfterKeyboardSelection();
            if (mode == CurrentMode) {
                // A manual selection takes over the current solo session without replaying it.
                if (mode == PetMode.Solo) StartDesktopGame(true);
                return;
            }
            var center = GameFootScreen ?? new Point(Left + Width / 2, Top + Height / 2);
            if (GameOpen) StopDesktopGame();
            if (RoamingActive) StopWandering();
            if (card != null) card.Close();
            var now = clock.Elapsed.TotalMilliseconds;
            nap.Wake(now);
            if (mode == PetMode.Edge) {
                var area = WanderSurfaces.WorkAreaAt(this, center);
                Dock(center.X < area.Left + area.Width / 2, area);
                usage?.Record(UsageAction.Dock);
                return;
            }
            // Fetch borrows the docked pet; only dragging the idle game dog moves its home.
            if (!desktop && mode != PetMode.Fetch) { desktop = true; x = Left; y = Top; }
            LayoutPet();
            switch (mode) {
                case PetMode.Rest: usage?.Record(UsageAction.Rest); break;
                case PetMode.Wander:
                    StartWandering();
                    if (RoamingActive) usage?.Record(UsageAction.Wander);
                    break;
                case PetMode.Fetch:
                case PetMode.Solo: StartDesktopGame(mode == PetMode.Solo); break;
                case PetMode.Nap:
                    nap.Start(now);
                    usage?.Record(UsageAction.Nap);
                    break;
            }
            RenderDog();
            Save();
        }

        void SetPetVisible(bool visible) {
            manuallyHidden = !visible;
            if (visible) { Show(); LayoutPet(); return; }
            if (GameOpen) StopDesktopGame();
            if (card != null) card.Close();
            Hide();
        }

        static MenuItem Add(ContextMenu menu, string title, Action run) {
            var item = new MenuItem { Header = title };
            item.Click += (s,e) => run();
            menu.Items.Add(item);
            return item;
        }

        const double MenuControlWidth = 224;

        static readonly Lazy<ResourceDictionary> menuStyles = new Lazy<ResourceDictionary>(() => {
            using (var stream=typeof(PetWindow).Assembly.GetManifestResourceStream("ShibaPeek.PetMenuStyles.xaml"))
                return (ResourceDictionary)System.Windows.Markup.XamlReader.Load(stream);
        });

        static void SetMenuStyles(ContextMenu menu) {
            if (!menu.Resources.MergedDictionaries.Contains(menuStyles.Value))
                menu.Resources.MergedDictionaries.Add(menuStyles.Value);
            foreach (var key in new[]{"Honey", "Gold", "Ink", "FocusGold", "CoatRingBrush"}) menu.Resources.Remove(key);
            if (SystemParameters.HighContrast) {
                menu.Resources["Honey"] = SystemColors.HighlightBrush;
                menu.Resources["Gold"] = SystemColors.ControlTextBrush;
                menu.Resources["Ink"] = SystemColors.HighlightTextBrush;
                menu.Resources["FocusGold"] = SystemColors.ControlTextBrush;
                menu.Resources["CoatRingBrush"] = SystemColors.HighlightBrush;
            }
        }

        void AddModes(ContextMenu menu) {
            var grid = new UniformGrid { Rows = 3, Columns = 2, Width = MenuControlWidth };
            AutomationProperties.SetAutomationId(grid,"Modes");
            AutomationProperties.SetName(grid, PetLanguage.Text("Activities", "活动模式"));
            var style = (Style)menu.FindResource("ModeButton");
            var modes = new[] { PetMode.Edge, PetMode.Wander, PetMode.Rest, PetMode.Nap, PetMode.Fetch, PetMode.Solo };
            string[] titles = { PetLanguage.Text("Dock to edge", "一边儿去"), PetLanguage.Text("Wandering", "找自由"),
                PetLanguage.Text("Rest here", "趴下休息"), PetLanguage.Text("Take a nap", "打个盹"),
                PetLanguage.Text("Play fetch", "接球"), PetLanguage.Text("Solo play", "自己玩球") };
            for (int i = 0; i < modes.Length; i++) {
                var mode = modes[i];
                var button = new RadioButton { Content=titles[i], Tag=mode, Style=style, IsChecked=mode==CurrentMode,
                    Height=26, Margin=new Thickness(i%2==0?0:3,2,i%2==0?3:0,2) };
                AutomationProperties.SetAutomationId(button,"Mode"+mode);
                AutomationProperties.SetName(button,titles[i]);
                button.Click += (sender,e) => { menu.IsOpen=false; SelectMode(mode); };
                button.PreviewKeyDown += (sender,e) => {
                    int offset;
                    switch (e.Key) {
                        case Key.Left: offset=-1; break;
                        case Key.Right: offset=1; break;
                        case Key.Up: offset=-2; break;
                        case Key.Down: offset=2; break;
                        case Key.Enter: menu.IsOpen=false; SelectMode(mode); e.Handled=true; return;
                        default: return;
                    }
                    int dest=grid.Children.IndexOf(button)+offset;
                    if (dest>=0 && dest<grid.Children.Count) grid.Children[dest].Focus();
                    e.Handled=true;
                };
                grid.Children.Add(button);
            }
            menu.Items.Add(new MenuItem { Header=grid, StaysOpenOnClick=true });
        }

        void BuildMenu() { PopulateMenu(false); }

        void PopulateMenu(bool languageChange) {
            var menu = ContextMenu;
            menu.Items.Clear();
            SetMenuStyles(menu);
            AddSelectors(menu);
            menu.Items.Add(new Separator());
            AddModes(menu);
            menu.Items.Add(new Separator());
            var visible = Add(menu, PetLanguage.Text("Show pet", "显示桌宠"), () => { SetPetVisible(manuallyHidden); usage?.Record(manuallyHidden ? UsageAction.Hide : UsageAction.Show); });
            visible.IsCheckable = true;
            visible.IsChecked = !manuallyHidden;
            AddTaskPreviewMenu(menu);
            if (languageChange) releases.RefreshLanguage(menu); else releases.AddTo(menu);
            menu.Items.Add(new Separator());
            Add(menu, PetLanguage.Text("Quit Shiba Peek", "退出柴犬"), () => { usage?.Record(UsageAction.Quit); Close(); });
            menu.Items.Add(new Separator());
            var languages = new MenuItem { Header = "Language / 语言" };
            foreach (var choice in new[] { PetLanguage.SystemChoice, "en", "zh" }) {
                var item = new MenuItem { Header = choice == "en" ? "English" : choice == "zh" ? "简体中文" : PetLanguage.Text("Use System Language", "跟随系统"),
                    Tag = choice, IsCheckable = true, IsChecked = PetLanguage.Choice == choice };
                item.Click += (sender, e) => ChooseLanguage(choice);
                languages.Items.Add(item);
            }
            menu.Items.Add(languages);
        }

        static TextBlock SettingLabel(string title) {
            return new TextBlock { Text=title, Width=60, VerticalAlignment=VerticalAlignment.Center };
        }

        static ListBox AddChoiceRow<T>(StackPanel panel, string title, string id, T selected, T[] values,
            Func<T,string> displayName, Func<T,string> fullName, Action<T> select) {
            var label = SettingLabel(title);
            var selector = new ListBox { Height=27, BorderThickness=new Thickness(1), Padding=new Thickness(0),
                SelectionMode=SelectionMode.Single,
                HorizontalContentAlignment=HorizontalAlignment.Stretch };
            AutomationProperties.SetAutomationId(selector,id);
            AutomationProperties.SetLabeledBy(selector,label);
            KeyboardNavigation.SetTabNavigation(selector, KeyboardNavigationMode.Once);
            ScrollViewer.SetVerticalScrollBarVisibility(selector,ScrollBarVisibility.Disabled);
            ScrollViewer.SetHorizontalScrollBarVisibility(selector,ScrollBarVisibility.Disabled);
            var grid = new FrameworkElementFactory(typeof(UniformGrid));
            grid.SetValue(UniformGrid.RowsProperty,1);
            grid.SetValue(UniformGrid.ColumnsProperty,values.Length);
            selector.ItemsPanel=new ItemsPanelTemplate(grid);
            foreach (var value in values) {
                string full = fullName(value);
                var item = new ListBoxItem { Content=displayName(value), Tag=value, ToolTip=full,
                    Height=23, BorderThickness=new Thickness(1), Padding=new Thickness(2,0,2,0),
                    HorizontalAlignment=HorizontalAlignment.Stretch, VerticalAlignment=VerticalAlignment.Center,
                    HorizontalContentAlignment=HorizontalAlignment.Center,
                    VerticalContentAlignment=VerticalAlignment.Center };
                AutomationProperties.SetName(item,full);
                selector.Items.Add(item);
                if (Equals(value,selected)) selector.SelectedItem=item;
            }
            selector.SelectionChanged += (sender,e) => {
                var item=selector.SelectedItem as ListBoxItem;
                if (item != null) select((T)item.Tag);
            };
            var row = new DockPanel { Margin=new Thickness(0,0,0,5) };
            row.Children.Add(label);
            row.Children.Add(selector);
            panel.Children.Add(row);
            return selector;
        }

        static string CoatName(string value) {
            switch (value) {
                case "black": return PetLanguage.Text("Black", "黑柴");
                case "golden": return PetLanguage.Text("Red", "赤柴");
                case "sesame": return PetLanguage.Text("Sesame", "胡麻柴");
                case "white": return PetLanguage.Text("White", "白柴");
                default: throw new ArgumentOutOfRangeException(nameof(value));
            }
        }

        static void CoatKeyDown(object sender, KeyEventArgs e) {
            if (Keyboard.Modifiers != ModifierKeys.None) return;
            var selector = (ListBox)sender;
            var focused = e.OriginalSource as ListBoxItem;
            int index = focused == null ? selector.SelectedIndex : selector.Items.IndexOf(focused);
            switch (e.Key) {
                case Key.Left: index = Math.Max(0, index - 1); break;
                case Key.Right: index = Math.Min(selector.Items.Count - 1, index + 1); break;
                case Key.Home: index = 0; break;
                case Key.End: index = selector.Items.Count - 1; break;
                case Key.Enter: case Key.Space: break;
                default: return;
            }
            e.Handled = true;
            selector.SelectedIndex = index;
            ((ListBoxItem)selector.SelectedItem).Focus();
        }

        void AddSelectors(ContextMenu menu) {
            var panel = new StackPanel { Width=MenuControlWidth };
            var sources = AddChoiceRow(panel,PetLanguage.Text("Source", "任务来源"),"TaskSource",taskSource,
                new[]{TaskSource.Off,TaskSource.Codex,TaskSource.Copilot},
                source=>source==TaskSource.Copilot ? "GHCP" : source.Title(),source=>source.Title(),SetTaskSource);
            var coats = AddChoiceRow(panel,PetLanguage.Text("Coat","毛色"),"Coat",coat,CoatKeys,CoatName,CoatName,value=>{
                if (value==coat) return;
                coat=value;
                art=new Art(coat);
                AppearanceChanged();
                usage?.RecordCoat(coat);
            });
            coats.ItemContainerStyle = (Style)menu.FindResource("CoatSwatch");
            coats.BorderThickness = new Thickness(0);
            coats.Background = SystemParameters.HighContrast ? SystemColors.WindowBrush : System.Windows.Media.Brushes.Transparent;
            if (SystemParameters.HighContrast) {
                foreach (ListBoxItem item in coats.Items) item.BorderBrush = SystemColors.WindowTextBrush;
            }
            coats.PreviewKeyDown += CoatKeyDown;
            coats.SelectionChanged += (sender,e) => {
                if (coats.SelectedItem == null && e.RemovedItems.Count > 0) coats.SelectedItem = e.RemovedItems[0];
            };
            var label = SettingLabel(PetLanguage.Text("Size", "大小"));
            var percent = new TextBlock { Width=36, TextAlignment=TextAlignment.Right, VerticalAlignment=VerticalAlignment.Center };
            var slider = new Slider { Minimum = 100, Maximum = 200, Value = Math.Round(100 * zoom / ScaleAt100),
                TickFrequency = 1, IsSnapToTickEnabled = true, SmallChange = 1, LargeChange = 10 };
            if (!SystemParameters.HighContrast) slider.Style=(Style)menu.FindResource("SizeSlider");
            AutomationProperties.SetName(slider, PetLanguage.Text("Pet size (percent)", "桌宠大小（百分比）"));
            percent.Text=slider.Value+"%";
            bool adjusting = false;
            Action commit = () => {
                int value = (int)Math.Round(slider.Value);
                if (committedSize == value) return;
                committedSize = value;
                usage?.RecordSize(value);
            };
            slider.PreviewMouseLeftButtonDown += (sender,e) => adjusting=true;
            MouseButtonEventHandler finish = (sender,e) => { adjusting=false; commit(); };
            slider.AddHandler(Mouse.MouseUpEvent, finish, true);
            slider.LostMouseCapture += (sender,e) => { adjusting=false; commit(); };
            slider.Unloaded += (sender,e) => { if (adjusting) { adjusting=false; commit(); } };
            slider.ValueChanged += (sender,e) => {
                zoom = e.NewValue * ScaleAt100 / 100;
                percent.Text=Math.Round(e.NewValue)+"%";
                AppearanceChanged();
                if (!adjusting) commit();
            };
            var sizeRow = new DockPanel();
            sizeRow.Children.Add(label);
            DockPanel.SetDock(percent,System.Windows.Controls.Dock.Right);
            sizeRow.Children.Add(percent);
            sizeRow.Children.Add(slider);
            panel.Children.Add(sizeRow);
            var appearance = new MenuItem { Header = panel, StaysOpenOnClick = true };
            AutomationProperties.SetName(appearance, PetLanguage.Text("Pet settings", "桌宠设置"));
            KeyboardNavigation.SetTabNavigation(appearance, KeyboardNavigationMode.Continue);
            appearance.PreviewKeyDown += (sender,e) => {
                if (ReferenceEquals(e.OriginalSource, appearance) && (e.Key == Key.Enter || e.Key == Key.Space)) {
                    e.Handled = true;
                    ((ListBoxItem)(sources.SelectedItem ?? sources.Items[0])).Focus();
                }
            };
            menu.Items.Add(appearance);
        }

        void AppearanceChanged() {
            CancelHeadInput();
            LayoutPet();
            SyncDesktopGame();
            RenderDog();
            Save();
        }

        void OpenTrayMenu() {
            if (closed) return;
            if (ContextMenu.IsOpen) ContextMenu.IsOpen=false;
            menuFromTray=true;
            ContextMenu.Closed+=TrayMenuClosed;
            ContextMenu.Placement = PlacementMode.MousePoint;
            ContextMenu.PlacementTarget = IsVisible ? this : null;
            ContextMenu.IsOpen = true;
        }
    }
}
