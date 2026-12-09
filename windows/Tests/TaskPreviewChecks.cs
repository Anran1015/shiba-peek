using System;
using System.Collections;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using Microsoft.Win32;

internal static class TaskPreviewChecks {
    const BindingFlags Members=BindingFlags.Instance|BindingFlags.Public|BindingFlags.NonPublic;
    static object Field(object obj, string name) { return obj.GetType().GetField(name,Members).GetValue(obj); }
    static void Set(object obj, string name, object value) { obj.GetType().GetField(name,Members).SetValue(obj,value); }
    static object Call(object obj, string name, params object[] args) { return obj.GetType().GetMethod(name,Members).Invoke(obj,args); }
    static void Check(bool ok, string detail) { if (!ok) throw new InvalidOperationException(detail); }
    static void Pump(Window pet) { pet.Dispatcher.Invoke(new Action(()=>{}),DispatcherPriority.ApplicationIdle); }
    static void WaitFor(Window pet, Func<bool> test, string detail) {
        var elapsed=Stopwatch.StartNew();
        while (!test() && elapsed.ElapsedMilliseconds<4000) { Pump(pet);Thread.Sleep(10); }
        Check(test(),detail);
    }
    static void Select(Window pet, string method, string value) {
        var entry=pet.GetType().GetMethod(method,Members);
        entry.Invoke(pet,new[]{Enum.Parse(entry.GetParameters()[0].ParameterType,value)});
    }
    static MenuItem TrayPreview(Window pet) {
        Call(pet,"OpenTrayMenu");
        Pump(pet);
        return pet.ContextMenu.Items.OfType<MenuItem>().Single(i=>Equals(i.Header,"Preview states"));
    }
    static void Source(Window pet, string source) {
        Select(pet,"SetTaskSource",source);
        // Synthetic snapshots below own the timeline and avoid races with the empty fixture home.
        ((DispatcherTimer)Field(pet,"poll")).Stop();
        Call(pet,"CancelStatusRead");
    }
    static TextBlock Footer(Window pet, string label) { return (TextBlock)Field(Field(pet,"taskFooter"),label); }
    static object Snapshot(Assembly assembly) {
        Func<string,object> create=name=>Activator.CreateInstance(assembly.GetType("ShibaPeek."+name,true),true);
        var snapshot=create("Activity");
        Set(snapshot,"Connected",true);
        for(int i=1;i<=2;i++) {
            var entry=create("Entry");
            Set(entry,"Id",Guid.NewGuid());Set(entry,"Title","Live worker "+i);
            Set(entry,"State",Enum.Parse(entry.GetType().GetField("State").FieldType,"Running"));
            ((IList)Field(snapshot,"Entries")).Add(entry);
        }
        var turn=create("CompletionTurn");Set(turn,"Id","unread-turn");Set(turn,"Ordinal",1L);
        var sample=create("CompletionSample");Set(sample,"Turn",turn);Set(sample,"Title","Live receipt");Set(sample,"CurrentUnread",true);
        ((IDictionary)Field(snapshot,"CompletionSamples")).Add(Guid.NewGuid(),sample);
        return snapshot;
    }

    internal static void Verify(Assembly assembly) {
        string token=Guid.NewGuid().ToString("N");
        string prefs=@"Software\ShibaPeek\Tests\"+token;
        string home=Path.Combine(Path.GetTempPath(),"shiba-preview-"+token);
        string oldCodex=Environment.GetEnvironmentVariable("CODEX_HOME"),oldCopilot=Environment.GetEnvironmentVariable("COPILOT_HOME");
        Window pet=null;
        try {
            Directory.CreateDirectory(home);
            Environment.SetEnvironmentVariable("CODEX_HOME",home);
            Environment.SetEnvironmentVariable("COPILOT_HOME",home);
            using(var key=Registry.CurrentUser.CreateSubKey(prefs)) {
                key.SetValue("petLanguage","en");key.SetValue("releaseLastCheckUtc",DateTime.UtcNow.ToString("O"));
            }
            var type=assembly.GetType("ShibaPeek.PetWindow",true);
            var hookCheck=type.GetMethod("CodexHooksObserved",BindingFlags.Static|BindingFlags.NonPublic);
            Func<bool> hooks=()=>(bool)hookCheck.Invoke(null,new object[]{home});
            Check(!hooks(),"Missing hook directory is optional");
            var events=Directory.CreateDirectory(Path.Combine(home,"shiba-peek","events")).FullName;
            File.WriteAllText(Path.Combine(events,"ignored.jsonl"),"{}");Check(!hooks(),"Only JSON hook events count");
            File.WriteAllText(Path.Combine(events,Guid.NewGuid()+".json"),"{}");Check(hooks(),"An actual JSON hook event is recognized");

            pet=(Window)Activator.CreateInstance(type,Members,null,new object[]{prefs},null);
            pet.Show();Pump(pet);
            Check(TrayPreview(pet).Visibility==Visibility.Collapsed,"Task preview is hidden with tasks off");
            Source(pet,"Codex");
            var submenu=(MenuItem)Field(pet,"previewMenu");
            Check(submenu.Visibility==Visibility.Visible && submenu.Items.Count==5,"Enabling a source exposes all tray preview choices immediately");
            var choice=submenu.Items.OfType<MenuItem>().Single(i=>Equals(i.Header,"3 tasks need you"));
            choice.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent,choice));
            pet.ContextMenu.IsOpen=false;Pump(pet);
            var sign=(TextBlock)Field(pet,"sign");
            Check(sign.Text=="3","Tray selection previews three attention requests");
            pet.ContextMenu.PlacementTarget=pet;pet.ContextMenu.IsOpen=true;Pump(pet);
            Check(!pet.ContextMenu.Items.OfType<MenuItem>().Any(i=>Equals(i.Header,"Preview states")),"Pet menu excludes the tray preview");
            pet.ContextMenu.IsOpen=false;Pump(pet);

            var snapshot=Snapshot(assembly);
            Call(pet,"ApplyStatusSnapshot",snapshot);Call(pet,"OpenCard");Pump(pet);
            WaitFor(pet,()=>(bool)Field(pet,"cardRendered"),"Sample card reached ContentRendered");
            var rows=(StackPanel)Field(pet,"rows");
            Func<int> pending=()=> (int)Field(pet,"completions").GetType().GetProperty("PendingCount",Members).GetValue(Field(pet,"completions"));
            Check(rows.Children.OfType<TextBlock>().Any(x=>x.Text=="Preview mode") &&
                !rows.Children.OfType<Button>().Single().IsEnabled && Footer(pet,"connection").Text=="Sample status" &&
                Footer(pet,"hint").Visibility==Visibility.Collapsed && sign.Text=="3" && pending()==1,
                "Sample rows are labeled and inert, and an arriving completion stays unread");
            foreach(var pair in new[]{new[]{"Resting",""},new[]{"Working","···"},new[]{"Done","✓"}}) {
                Select(pet,"SetTaskPreview",pair[0]);Pump(pet);
                Check(sign.Text==pair[1] && pending()==1,"Sample badge with unchanged real receipt: "+pair[0]);
            }
            ((Window)Field(pet,"card")).Close();Select(pet,"SetTaskPreview","Live");
            Check(sign.Text=="✓" && pending()==1,"Live status restores the unread completion before viewing it");
            Call(pet,"OpenCard");Pump(pet);
            WaitFor(pet,()=>pending()==0,"Viewing the live card acknowledges the real completion");
            Check(Footer(pet,"connection").Text=="Connected to Codex" && Footer(pet,"running").Text=="2 running" &&
                Footer(pet,"hint").Visibility==Visibility.Visible,"Live footer shows connection, running count and approval setup");
            Set(pet,"approvalHooksObserved",true);Call(pet,"ShowRows");
            Check(Footer(pet,"hint").Visibility==Visibility.Collapsed,"Observed hooks remove the approval hint with unchanged rows");
            Select(pet,"SetTaskPreview","Working");Source(pet,"Copilot");
            Check(Field(pet,"taskPreview").ToString()=="Live" && Field(pet,"card")==null,"Changing providers exits the sample");
            Call(pet,"OpenCard");Pump(pet);
            Check(Footer(pet,"connection").Text=="Waiting for GitHub Copilot" && Footer(pet,"running").Text=="" &&
                Footer(pet,"hint").Visibility==Visibility.Collapsed,"Disconnected Copilot footer");
            Call(pet,"ApplyStatusSnapshot",snapshot);Call(pet,"ChooseLanguage","zh");
            Check(Footer(pet,"connection").Text=="已连接 GitHub Copilot" && Footer(pet,"running").Text=="2 个运行中" &&
                Footer(pet,"hint").Visibility==Visibility.Collapsed,"Chinese live labels and no Codex approval hint for Copilot");
            Source(pet,"Off");Check(sign.Text=="" && Field(pet,"card")==null,"Turning off hides the task UI");
        } finally {
            if(pet!=null)pet.Close();
            Environment.SetEnvironmentVariable("CODEX_HOME",oldCodex);
            Environment.SetEnvironmentVariable("COPILOT_HOME",oldCopilot);
            Registry.CurrentUser.DeleteSubKeyTree(prefs,false);
            if(Directory.Exists(home))Directory.Delete(home,true);
        }
    }
}
