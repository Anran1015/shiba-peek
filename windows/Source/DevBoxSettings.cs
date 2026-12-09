using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using Microsoft.Win32;

namespace ShibaPeek {
    internal sealed partial class PetWindow {
        const string DevBoxPreference = "codexApprovalSshAlias";
        string selectedDevBox;
        MenuItem devBoxMenu;

        void AddDevBoxSettings(ContextMenu menu) {
            devBoxMenu = Add(menu, PetLanguage.Text("Dev Box approvals…", "Dev Box 审批…"), EditDevBox);
            devBoxMenu.Visibility = taskSource == TaskSource.Codex ? Visibility.Visible : Visibility.Collapsed;
        }
        void EditDevBox() {
            var dialog = new Window { Title=PetLanguage.Text("Dev Box approvals", "Dev Box 审批"), Width=365,
                SizeToContent=SizeToContent.Height, ResizeMode=ResizeMode.NoResize, Topmost=true,
                WindowStartupLocation=WindowStartupLocation.CenterScreen };
            var panel = new StackPanel { Margin=new Thickness(16) };
            var label = new TextBlock { Text=PetLanguage.Text("SSH host alias used by Codex", "Codex 使用的 SSH 主机别名") };
            var input = new TextBox { Text=selectedDevBox ?? "", Margin=new Thickness(0,5,0,9), MaxLength=253 };
            AutomationProperties.SetLabeledBy(input,label);
            var help = new TextBlock { TextWrapping=TextWrapping.Wrap, Text=PetLanguage.Text(
                "While Codex is connected, allow Shiba Peek to use your SSH profile for this host to check its pending approvals. Clear the alias to turn this off.",
                "Codex 连接这台主机期间，允许柴柴使用这个 SSH 配置读取待审批任务。清空别名即可关闭。") };
            var actions = new StackPanel { Orientation=Orientation.Horizontal, HorizontalAlignment=HorizontalAlignment.Right, Margin=new Thickness(0,14,0,0) };
            var cancel = new Button { Content=PetLanguage.Text("Cancel", "取消"), MinWidth=68, IsCancel=true };
            var save = new Button { Content=PetLanguage.Text("Save", "保存"), MinWidth=68, Margin=new Thickness(8,0,0,0), IsDefault=true };
            Action validate=()=>save.IsEnabled=input.Text.Trim().Length==0 || ExplicitDevBoxApprovals.ValidAlias(input.Text.Trim());
            input.TextChanged+=(s,e)=>validate(); validate();
            save.Click+=(s,e)=>dialog.DialogResult=true;
            actions.Children.Add(cancel);actions.Children.Add(save);
            panel.Children.Add(label);panel.Children.Add(input);panel.Children.Add(help);panel.Children.Add(actions);
            dialog.Content=panel;dialog.ContentRendered+=(s,e)=>{input.Focus();input.SelectAll();};
            if (dialog.ShowDialog()==true) SetSelectedDevBox(input.Text.Trim());
        }
        void SetSelectedDevBox(string alias) {
            if (!string.IsNullOrEmpty(alias) && !ExplicitDevBoxApprovals.ValidAlias(alias)) return;
            string next=string.IsNullOrEmpty(alias) ? null : alias;
            if (next==selectedDevBox) return;
            using (var key=Registry.CurrentUser.CreateSubKey(Prefs)) {
                if (next==null) key.DeleteValue(DevBoxPreference,false);
                else key.SetValue(DevBoxPreference,next);
            }
            StopSelectedDevBox();
            selectedDevBox=next;
            if (taskSource == TaskSource.Codex && !closed) {
                PublishCodexStatus();
                StartSelectedDevBox();
            }
        }
    }
}
