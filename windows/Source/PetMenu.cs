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

        void BuildMenu() {
            var menu = ContextMenu;
            menu.Items.Clear();
            var status = Add(menu, "显示 Codex 任务状态", () => SetTaskStatus(!taskStatusEnabled));
            status.IsCheckable = true;
            status.IsChecked = taskStatusEnabled;
            menu.Items.Add(new Separator());
            AddAppearance(menu);
            menu.Items.Add(new Separator());
            AddMode(menu, "一边儿去", PetMode.Edge);
            AddMode(menu, "趴下休息", PetMode.Rest);
            AddMode(menu, "找自由", PetMode.Wander);
            AddMode(menu, "接球", PetMode.Fetch);
            AddMode(menu, "自己玩球", PetMode.Solo);
            AddMode(menu, "打个盹", PetMode.Nap);
            menu.Items.Add(new Separator());
            var visible = Add(menu, "显示桌宠", () => SetPetVisible(manuallyHidden));
            visible.IsCheckable = true;
            visible.IsChecked = !manuallyHidden;
            releases.AddTo(menu);
            var stats = new MenuItem { Header = "匿名使用统计", IsCheckable = true, IsChecked = usage?.Enabled == true,
                ToolTip = "按天统计桌宠运行和动作次数，配置接收服务后发送。关闭会清空待发送计数。" };
            stats.Click += async (s,e) => {
                if (usage == null) return;
                try { usage.SetEnabled(!usage.Enabled); }
                catch (System.IO.IOException) { MessageBox.Show("无法保存统计设置，请检查本地目录的写入权限。"); }
                catch (UnauthorizedAccessException) { MessageBox.Show("无法保存统计设置，请检查本地目录的写入权限。"); }
                stats.IsChecked = usage.Enabled;
                await usage.Heartbeat();
            };
            menu.Items.Add(stats);
            menu.Items.Add(new Separator());
            Add(menu, "退出柴犬", Close);
        }

        void AddAppearance(ContextMenu menu) {
            const double width = 168;
            var panel = new StackPanel { Width = width };
            var coats = new ListBox { BorderThickness = new Thickness(1), Padding = new Thickness(0),
                SelectionMode = SelectionMode.Single, HorizontalContentAlignment = HorizontalAlignment.Stretch };
            AutomationProperties.SetName(coats, "柴犬颜色");
            var grid = new FrameworkElementFactory(typeof(UniformGrid));
            grid.SetValue(UniformGrid.RowsProperty, 1);
            coats.ItemsPanel = new ItemsPanelTemplate(grid);
            foreach (var pair in new[] {new[]{"black","黑柴"}, new[]{"golden","赤柴"}, new[]{"white","白柴"}}) {
                var choice = new ListBoxItem { Content = pair[1], Tag = pair[0], Padding = new Thickness(3),
                    HorizontalContentAlignment = HorizontalAlignment.Center };
                coats.Items.Add(choice);
                if (pair[0] == coat) coats.SelectedItem = choice;
            }
            coats.SelectionChanged += (sender, e) => {
                var selection = coats.SelectedItem as ListBoxItem;
                if (selection == null || coat == (string)selection.Tag) return;
                coat = (string)selection.Tag;
                art = new Art(coat);
                AppearanceChanged();
            };
            var label = new TextBlock { Margin = new Thickness(0,7,0,1) };
            var slider = new Slider { Minimum = 100, Maximum = 200, Value = Math.Round(100 * zoom / ScaleAt100),
                TickFrequency = 1, IsSnapToTickEnabled = true, SmallChange = 1, LargeChange = 10 };
            AutomationProperties.SetName(slider, "桌宠大小（百分比）");
            label.Text = "大小  " + slider.Value + "%";
            slider.ValueChanged += (sender,e) => {
                zoom = e.NewValue * ScaleAt100 / 100;
                label.Text = "大小  " + Math.Round(e.NewValue) + "%";
                AppearanceChanged();
            };
            panel.Children.Add(coats);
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
