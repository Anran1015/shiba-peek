using System;
using System.Reflection;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Automation.Provider;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using Microsoft.Win32;

internal static class HeadPatInputChecks {
    const BindingFlags Members=BindingFlags.Instance|BindingFlags.NonPublic|BindingFlags.Public;
    static object Field(Window w,string name) { return w.GetType().GetField(name,Members).GetValue(w); }
    static void Set(Window w,string name,object value) { w.GetType().GetField(name,Members).SetValue(w,value); }
    static object Call(Window w,string name,params object[] args) { return w.GetType().GetMethod(name,Members).Invoke(w,args); }
    static void Require(bool ok,string reason) { if (!ok) throw new InvalidOperationException("Head-pat input: "+reason); }

    static void CheckAccessiblePat(Window pet) {
        Call(pet,"ChooseLanguage","en");
        var action=(Button)Field(pet,"headPatAction");
        var peer=UIElementAutomationPeer.CreatePeerForElement(action);
        var invoke=peer.GetPattern(PatternInterface.Invoke) as IInvokeProvider;
        Require(action.IsVisible && action.IsTabStop && !action.IsHitTestVisible && invoke!=null &&
            peer.GetName()=="Pat Shiba’s head" && peer.GetHelpText().Contains("Space"),"Accessible, labeled Invoke action with keyboard instructions");
        invoke.Invoke();
        pet.Dispatcher.Invoke(DispatcherPriority.ApplicationIdle,new Action(()=>{}));
        Require(Field(pet,"headPatStartedAt")!=null && !(bool)Field(pet,"patUsesPointer"),"UI Automation invokes the same pat without a pointer glove");
        Call(pet,"CancelHeadInput");
        pet.Activate(); action.Focus();
        Require(action.IsKeyboardFocused && action.Opacity==1,"Keyboard focus exposes the action on the pet");
        foreach(var key in new[]{Key.Space,Key.Return}) {
            var source=PresentationSource.FromVisual(action);
            action.RaiseEvent(new KeyEventArgs(Keyboard.PrimaryDevice,source,Environment.TickCount,key){RoutedEvent=Keyboard.KeyDownEvent});
            action.RaiseEvent(new KeyEventArgs(Keyboard.PrimaryDevice,source,Environment.TickCount,key){RoutedEvent=Keyboard.KeyUpEvent});
            Require(Field(pet,"headPatStartedAt")!=null && !(bool)Field(pet,"patUsesPointer"),"Focused "+key+" invokes the pat");
            Call(pet,"CancelHeadInput");
        }
        Call(pet,"ChooseLanguage","zh");
        Require(AutomationProperties.GetName(action)=="拍拍脑袋" && peer.GetHelpText().Contains("空格"),"Chinese accessible action switches live");
    }

    public static void Verify(Assembly app) {
        var keyPath=@"Software\ShibaPeek\Tests\HeadPat-"+Guid.NewGuid().ToString("N");
        Window pet=null;
        try {
            using (var key=Registry.CurrentUser.CreateSubKey(keyPath)) {
                key.SetValue("desktop",1);
                key.SetValue("releaseLastCheckUtc",DateTime.UtcNow.ToString("O"));
            }
            var type=app.GetType("ShibaPeek.PetWindow",true);
            pet=(Window)Activator.CreateInstance(type,Members,null,new object[]{keyPath},null);
            pet.Show(); pet.UpdateLayout();
            var dog=(Grid)Field(pet,"dog");
            var timer=(DispatcherTimer)Field(pet,"singleHeadTap");
            var image=(Image)Field(pet,"headPatVisual");
            foreach(var coat in new[]{"black","golden","sesame","white"}) {
                Set(pet,"coat",coat); Set(pet,"art",Activator.CreateInstance(app.GetType("ShibaPeek.Art"),new object[]{coat}));
                foreach(bool left in new[]{false,true}) foreach(double zoom in new[]{1.25,2.50}) {
                    Set(pet,"left",left); Set(pet,"zoom",zoom); Call(pet,"AppearanceChanged"); pet.UpdateLayout();
                    var face=new Point(73*dog.Width/330,82*dog.Height/189);
                    var body=new Point(258*dog.Width/330,125*dog.Height/189);
                    Require((bool)Call(pet,"HitsRestingHead",face) && !(bool)Call(pet,"HitsRestingHead",body) &&
                        !(bool)Call(pet,"HitsRestingHead",new Point(0,0)),"Only the painted face accepts a pat");
                    var screen=dog.PointToScreen(face);
                    var visible=dog.TranslatePoint(face,pet);
                    Require((visible.X>pet.Width/2)==left,"Face follows the actual mirrored visual");
                    Call(pet,"BeginHeadPress",face,1); Call(pet,"FinishHeadPress",face);
                    Require(timer.IsEnabled && Field(pet,"headPatStartedAt")==null,"First face click is deferred");
                    Call(pet,"BeginHeadPress",face,2); Call(pet,"FinishHeadPress",face); pet.UpdateLayout();
                    Require(!timer.IsEnabled && Field(pet,"headPatStartedAt")!=null && image.Visibility==Visibility.Visible && image.Source!=null,
                        "Second native-count click draws the pose and consumes the pending single");
                    Require((screen-dog.PointToScreen(face)).Length<=2,"Pat gutter leaves resting dog at the original screen location");
                    Call(pet,"CancelHeadInput"); pet.UpdateLayout();
                    Require(image.Visibility==Visibility.Collapsed && dog.Cursor!=Cursors.None &&
                        (screen-dog.PointToScreen(face)).Length<=2,"Cancel restores pose, pointer and placement");
                }
            }
            CheckAccessiblePat(pet);
            var head=new Point(73*dog.Width/330,82*dog.Height/189);
            Call(pet,"BeginHeadPress",head,1);Call(pet,"FinishHeadPress",head);
            // WPF supplies count 1 again if the next native button-down is outside its time or distance limit.
            Call(pet,"BeginHeadPress",head,1);Call(pet,"FinishHeadPress",head);
            Require(timer.IsEnabled && Field(pet,"headPatStartedAt")==null,"Two independent single clicks do not start a pat");
            var mode=type.GetNestedType("PetMode",BindingFlags.NonPublic);
            Call(pet,"SelectMode",Enum.Parse(mode,"Nap"));
            Require(!timer.IsEnabled && Field(pet,"headPatStartedAt")==null,"Napping cancels the delayed single");
            Require(!((Button)Field(pet,"headPatAction")).IsVisible,"Sleeping dog withdraws its accessible pat action");
            Call(pet,"BeginHeadPress",head,2);Require(!(bool)Call(pet,"FinishHeadPress",head),"Sleeping face keeps original wake behavior");
            Call(pet,"SelectMode",Enum.Parse(mode,"Edge"));Call(pet,"BeginHeadPress",head,2);
            Require(!(bool)Call(pet,"FinishHeadPress",head),"An edge-docked dog keeps its usual click");
            Console.WriteLine("PASS: head-pat hit/click arbitration, cancellation, mirrored registration and 100/200% for all four coats");
        } finally { if (pet!=null) pet.Close(); Registry.CurrentUser.DeleteSubKeyTree(keyPath,false); }
    }
}
