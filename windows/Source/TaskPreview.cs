using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Ellipse = System.Windows.Shapes.Ellipse;

namespace ShibaPeek {
    internal sealed partial class PetWindow {
        enum TaskPreview { Live, Resting, Working, Attention, Done }
        TaskPreview taskPreview;
        bool menuFromTray, approvalHooksObserved;
        MenuItem previewMenu;
        TaskCardFooter taskFooter;
        bool PreviewingTasks { get { return taskPreview != TaskPreview.Live; } }

        void AddTaskPreviewMenu(ContextMenu menu) {
            previewMenu = null;
            if (!menuFromTray) return;
            previewMenu = new MenuItem { Header=PetLanguage.Text("Preview states", "预览动作"),
                Visibility=taskStatusEnabled ? Visibility.Visible : Visibility.Collapsed };
            AddPreviewState(TaskPreview.Resting, PetLanguage.Text("Resting", "安静趴着"));
            AddPreviewState(TaskPreview.Working, PetLanguage.Text("Working", "正在工作"));
            AddPreviewState(TaskPreview.Attention, PetLanguage.Text("3 tasks need you", "3 个任务需要你"));
            AddPreviewState(TaskPreview.Done, PetLanguage.Text("Done ✅", "完成 ✅"));
            AddPreviewState(TaskPreview.Live, PetLanguage.Text("Live status", "实时状态"));
            menu.Items.Add(previewMenu);
        }

        void AddPreviewState(TaskPreview value, string title) {
            var item = new MenuItem { Header=title, Tag=value, IsCheckable=true, IsChecked=taskPreview==value };
            item.Click += (sender,e) => SetTaskPreview(value);
            previewMenu.Items.Add(item);
        }

        void SetTaskPreview(TaskPreview value) {
            if (!taskStatusEnabled || taskPreview == value) return;
            taskPreview = value;
            usage?.RecordPreview(value==TaskPreview.Resting ? "idle" : value==TaskPreview.Done ? "complete" : value.ToString().ToLowerInvariant());
            RefreshBadge();
            if (card != null) ShowRows();
        }

        void ResetTaskPreview() {
            taskPreview = TaskPreview.Live;
            approvalHooksObserved = false;
            if (previewMenu == null) return;
            previewMenu.Visibility = taskStatusEnabled ? Visibility.Visible : Visibility.Collapsed;
            foreach (var item in previewMenu.Items.OfType<MenuItem>()) item.IsChecked = (TaskPreview)item.Tag == TaskPreview.Live;
        }

        void TrayMenuClosed(object sender, RoutedEventArgs e) {
            menuFromTray = false;
            ContextMenu.Closed -= TrayMenuClosed;
        }

        Activity TaskCardRows() {
            if (!PreviewingTasks) return CompletionLedger.ForOpenCard(activity, completionsShownInCard.Values);
            var sample = new Activity { Connected=true };
            if (taskPreview != TaskPreview.Resting) sample.Entries.Add(new Entry {
                Title=PetLanguage.Text("Sample task · Preview", "示例任务 · 仅预览"),
                State=taskPreview==TaskPreview.Working ? State.Running : taskPreview==TaskPreview.Done ? State.Done : State.Reply
            });
            return sample;
        }

        // The Mac native reader uses a hook event on disk as evidence that the CLI has run trusted hooks.
        static bool CodexHooksObserved(string codexHome) {
            try {
                return Directory.EnumerateFiles(Path.Combine(codexHome,"shiba-peek","events"), "*.json")
                    .Any(path => String.Equals(Path.GetExtension(path), ".json", StringComparison.OrdinalIgnoreCase));
            } catch (Exception e) when (e is IOException || e is UnauthorizedAccessException || e is System.Security.SecurityException) {
                return false;
            }
        }

        sealed class TaskCardFooter : StackPanel {
            readonly TextBlock hint = new TextBlock { Foreground=Brushes.SaddleBrown, FontSize=11,
                TextWrapping=TextWrapping.Wrap, Margin=new Thickness(0,0,0,6) };
            readonly Ellipse dot = new Ellipse { Width=5, Height=5, Margin=new Thickness(0,0,5,0) };
            readonly TextBlock connection = new TextBlock { Foreground=Brushes.DimGray, FontSize=11 };
            readonly TextBlock running = new TextBlock { Foreground=Brushes.DimGray, FontSize=11 };
            readonly TextBlock devBox = new TextBlock { Foreground=Brushes.DimGray, FontSize=11,
                Visibility=Visibility.Collapsed, Margin=new Thickness(10,3,0,0) };

            internal TaskCardFooter() {
                Margin = new Thickness(12,2,12,8);
                Children.Add(new Separator { Margin=new Thickness(0,0,0,6) });
                Children.Add(hint);
                var line = new DockPanel();
                DockPanel.SetDock(running, System.Windows.Controls.Dock.Right);
                line.Children.Add(running);
                line.Children.Add(dot);
                line.Children.Add(connection);
                Children.Add(line);
                Children.Add(devBox);
            }

            internal void ShowDevBox(string alias, bool ready) {
                devBox.Visibility = alias==null ? Visibility.Collapsed : Visibility.Visible;
                devBox.Text = alias==null ? "" : (ready ? PetLanguage.Text("Connected to Dev Box · ", "Dev Box 已连接 · ")
                    : PetLanguage.Text("Waiting for Dev Box · ", "等待 Dev Box · ")) + alias;
            }

            internal void Update(TaskSource source, bool connected, bool observedHooks, bool preview, int runningCount) {
                hint.Visibility = source==TaskSource.Codex && connected && !observedHooks && !preview ? Visibility.Visible : Visibility.Collapsed;
                hint.Text = PetLanguage.Text("Enable approval alerts with /hooks in Codex CLI.", "批准提醒可在 Codex CLI 的 /hooks 中启用");
                dot.Fill = preview || !connected ? Brushes.Gray : Brushes.ForestGreen;
                connection.Text = preview ? PetLanguage.Text("Sample status", "示例状态")
                    : (connected ? PetLanguage.Text("Connected to ", "已连接 ") : PetLanguage.Text("Waiting for ", "等待连接 ")) + source.Title();
                running.Text = runningCount > 0 ? runningCount+PetLanguage.Text(" running", " 个运行中") : "";
            }
        }
    }
}
