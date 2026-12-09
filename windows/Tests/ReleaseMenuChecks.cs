using System;
using System.Net.Http;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using Microsoft.Win32;

internal static class ReleaseMenuChecks {
    static void Check(bool ok,string message) { if (!ok) throw new Exception(message); }
    internal static void Verify(Assembly app) {
        var owner = new Window(); var type=app.GetType("ShibaPeek.ReleaseReminder");
        string path=@"Software\ShibaPeek\Tests\"+Guid.NewGuid().ToString("N");
        var available=new Version(999,0,0); var newer=new Version(999,0,1);
        var deferred=new TaskCompletionSource<Version>(); int installs=0, quits=0, requests=0;
        Func<CancellationToken,Task<Version>> query=token=>{requests++;return deferred.Task;};
        Func<Version,Action<string>,CancellationToken,Task> install=(version,status,token)=>{
            Check(version == newer,"The newest stable release is installed if the cached offer changed");installs++;return Task.CompletedTask;
        };
        Action quit=()=>quits++;
        const BindingFlags flags=BindingFlags.Instance | BindingFlags.NonPublic;
        var reminder=(IDisposable)Activator.CreateInstance(type,flags,null,new object[]{owner,path,query,install,quit},null);
        // Force dispatcher continuations to run exactly as they do for a real WPF menu click.
        var previous=SynchronizationContext.Current;
        SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext());
        try {
            Func<MenuItem> open=()=>{var menu=new ContextMenu();type.GetMethod("AddTo",flags).Invoke(reminder,new object[]{menu});return (MenuItem)menu.Items[0];};
            Action<MenuItem> click=r=>r.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent,r));
            Action drain=()=>Dispatcher.CurrentDispatcher.Invoke(new Action(()=>{}),DispatcherPriority.ApplicationIdle);
            var row=open();Check(Equals(row.Header,"检查更新") && row.StaysOpenOnClick,"Manual update row stays open");
            click(row);click(row);Check(requests==1 && !row.IsEnabled && Equals(row.Header,"正在检查更新…"),"Checking is visible and repeated clicks join");
            deferred.SetResult(new Version(0,0,0));drain();Check(Equals(row.Header,"已是最新版本") && installs==0,"Latest status without installation");
            row=open();Check(Equals(row.Header,"检查更新"),"Reopen resets latest feedback");
            deferred=new TaskCompletionSource<Version>();click(row);deferred.SetException(new HttpRequestException("offline"));drain();
            Check(Equals(row.Header,"检查失败，点击重试") && row.IsEnabled,"Failure can be retried");
            deferred=new TaskCompletionSource<Version>();click(row);deferred.SetResult(available);drain();
            Check(Equals(row.Header,"更新到 v999.0.0") && row.Icon!=null && installs==0 && quits==0,"First click reports available release with red dot");
            deferred=new TaskCompletionSource<Version>();click(row);deferred.SetResult(newer);drain();Check(installs==1 && quits==1,"Second click authorizes exactly one install and restart");
        } finally {SynchronizationContext.SetSynchronizationContext(previous);reminder.Dispose();owner.Close();Registry.CurrentUser.DeleteSubKeyTree(path,false);}
    }
}
