using System;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;

namespace ShibaPeek {
    internal sealed partial class PetWindow {
        enum PetMode { Edge, Rest, Wander, Fetch, Solo, Nap }
        const double ScaleAt100 = 1.25;
        bool manuallyHidden;

        PetMode CurrentMode {
            get {
                if (GameOpen) return SoloMode ? PetMode.Solo : PetMode.Fetch;
                if (RoamingActive) return PetMode.Wander;
                if (!desktop) return PetMode.Edge;
                return nap.Sleeping ? PetMode.Nap : PetMode.Rest;
            }
        }

        void SelectMode(PetMode mode) {
            ResetGameIdle();
            if (manuallyHidden) SetPetVisible(true);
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
                return;
            }
            if (!desktop) { desktop = true; x = Left; y = Top; }
            LayoutPet();
            switch (mode) {
                case PetMode.Wander: StartWandering(); break;
                case PetMode.Fetch:
                case PetMode.Solo: StartDesktopGame(mode == PetMode.Solo); break;
                case PetMode.Nap: nap.Start(now); break;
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

        void AddMode(ContextMenu menu, string title, PetMode mode) {
            var item = Add(menu, title, () => {
                SelectMode(mode);
                foreach (var choice in menu.Items.OfType<MenuItem>().Where(i => i.Tag is PetMode))
                    choice.IsChecked = (PetMode)choice.Tag == CurrentMode;
            });
            item.Tag = mode;
            item.IsCheckable = true;
            item.IsChecked = mode == CurrentMode;
        }

        void BuildMenu() { PopulateMenu(false); }

        void PopulateMenu(bool languageChange) {
            var menu = ContextMenu;
            menu.Items.Clear();
            AddSelectors(menu);
            menu.Items.Add(new Separator());
            AddMode(menu, PetLanguage.Text("Dock to edge", "一边儿去"), PetMode.Edge);
            AddMode(menu, PetLanguage.Text("Rest here", "趴下休息"), PetMode.Rest);
            AddMode(menu, PetLanguage.Text("Wandering", "找自由"), PetMode.Wander);
            AddMode(menu, PetLanguage.Text("Play fetch", "接球"), PetMode.Fetch);
            AddMode(menu, PetLanguage.Text("Solo play", "自己玩球"), PetMode.Solo);
            AddMode(menu, PetLanguage.Text("Take a nap", "打个盹"), PetMode.Nap);
            menu.Items.Add(new Separator());
            var visible = Add(menu, PetLanguage.Text("Show pet", "显示桌宠"), () => SetPetVisible(manuallyHidden));
            visible.IsCheckable = true;
            visible.IsChecked = !manuallyHidden;
            if (languageChange) releases.RefreshLanguage(menu); else releases.AddTo(menu);
            menu.Items.Add(new Separator());
            Add(menu, PetLanguage.Text("Quit Shiba Peek", "退出柴犬"), Close);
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

        static void AddChoiceRow<T>(StackPanel panel, string title, string id, T selected, T[] values,
            Func<T,string> displayName, Func<T,string> fullName, Action<T> select) {
            var label = new TextBlock { Text=title, Margin=new Thickness(0,0,0,2) };
            var selector = new ListBox { Height=27, BorderThickness=new Thickness(1), Padding=new Thickness(0),
                Margin=new Thickness(0,0,0,5), SelectionMode=SelectionMode.Single,
                HorizontalContentAlignment=HorizontalAlignment.Stretch };
            AutomationProperties.SetAutomationId(selector,id);
            AutomationProperties.SetLabeledBy(selector,label);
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
            panel.Children.Add(label);
            panel.Children.Add(selector);
        }

        void AddSelectors(ContextMenu menu) {
            var panel = new StackPanel { Width=168 };
            AddChoiceRow(panel,PetLanguage.Text("Source", "任务来源"),"TaskSource",taskSource,
                new[]{TaskSource.Off,TaskSource.Codex,TaskSource.Copilot},
                source=>source==TaskSource.Copilot ? "GHCP" : source.Title(),source=>source.Title(),SetTaskSource);
            Func<string,string> coatName = value => value=="black" ? PetLanguage.Text("Black","黑柴")
                : value=="golden" ? PetLanguage.Text("Red","赤柴") : PetLanguage.Text("White","白柴");
            AddChoiceRow(panel,PetLanguage.Text("Coat","毛色"),"Coat",coat,new[]{"black","golden","white"},coatName,coatName,value=>{
                if (value==coat) return;
                coat=value;
                art=new Art(coat);
                AppearanceChanged();
            });
            var label = new TextBlock { Margin = new Thickness(0,7,0,1) };
            var slider = new Slider { Minimum = 100, Maximum = 200, Value = Math.Round(100 * zoom / ScaleAt100),
                TickFrequency = 1, IsSnapToTickEnabled = true, SmallChange = 1, LargeChange = 10 };
            AutomationProperties.SetName(slider, PetLanguage.Text("Pet size (percent)", "桌宠大小（百分比）"));
            label.Text = PetLanguage.Text("Size  ", "大小  ") + slider.Value + "%";
            slider.ValueChanged += (sender,e) => {
                zoom = e.NewValue * ScaleAt100 / 100;
                label.Text = PetLanguage.Text("Size  ", "大小  ") + Math.Round(e.NewValue) + "%";
                AppearanceChanged();
            };
            panel.Children.Add(label);
            panel.Children.Add(slider);
            menu.Items.Add(new MenuItem { Header = panel, StaysOpenOnClick = true });
        }

        void AppearanceChanged() {
            LayoutPet();
            SyncDesktopGame();
            RenderDog();
            Save();
        }

        void OpenTrayMenu() {
            if (closed) return;
            ContextMenu.Placement = PlacementMode.MousePoint;
            ContextMenu.PlacementTarget = IsVisible ? this : null;
            ContextMenu.IsOpen = true;
        }
    }
}
