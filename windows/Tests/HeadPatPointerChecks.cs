using System;
using System.Linq;
using System.Reflection;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;

// Exercises the real WPF menu popup, native double-click detection and composed pet surface.
internal static class HeadPatPointerChecks {
    const BindingFlags Fields=BindingFlags.Instance|BindingFlags.NonPublic;
    static object Field(Window window,string name) { return window.GetType().GetField(name,Fields).GetValue(window); }
    static void Check(bool value,string message) { if (!value) throw new InvalidOperationException(message); }

    static Point Forehead(Grid dog) { return new Point(80*dog.ActualWidth/330,67*dog.ActualHeight/189); }

    static void ChooseMode(Window pet,Grid dog,string id) {
        CardPointerChecks.ClickNative(pet,dog,Forehead(dog),right:true);
        var menu=pet.ContextMenu;
        CardPointerChecks.WaitFor(pet,()=>menu.IsOpen,"Right-click opens the pet's native menu");
        menu.UpdateLayout();
        var grid=menu.Items.OfType<MenuItem>().Select(row=>row.Header).OfType<UniformGrid>()
            .Single(panel=>AutomationProperties.GetAutomationId(panel)=="Modes");
        var button=grid.Children.OfType<RadioButton>().Single(item=>AutomationProperties.GetAutomationId(item)==id);
        CardPointerChecks.ClickNative(pet,button,new Point(button.ActualWidth/2,button.ActualHeight/2));
        CardPointerChecks.WaitFor(pet,()=>!menu.IsOpen,"Choosing a mode closes the native menu");
    }

    // At rest and with task status off, only the mitten can paint above the dog's top edge.
    static bool MittenVisible(Canvas scene,Grid dog) {
        int width=(int)Math.Ceiling(scene.ActualWidth);
        int height=(int)Math.Ceiling(scene.ActualHeight);
        int above=Math.Max(0,Math.Min(height,(int)Math.Floor(dog.TranslatePoint(new Point(),scene).Y)));
        if (width==0 || above==0) return false;
        var bitmap=new RenderTargetBitmap(width,height,96,96,PixelFormats.Pbgra32);
        bitmap.Render(scene);
        byte[] pixels=new byte[width*above*4];
        bitmap.CopyPixels(new Int32Rect(0,0,width,above),pixels,width*4,0);
        int solid=0;
        for(int i=3;i<pixels.Length;i+=4) if (pixels[i]>100 && ++solid>=4) return true;
        return false;
    }

    internal static void Verify(Window pet) {
        var dog=(Grid)Field(pet,"dog");
        var scene=(Canvas)pet.Content;
        var pat=(Image)Field(pet,"headPatVisual");
        var fur=(Image)Field(pet,"fur");
        var nap=Field(pet,"nap");
        var sleeping=nap.GetType().GetProperty("Sleeping");
        var asleep=nap.GetType().GetProperty("Asleep");
        CardPointerChecks.WithSavedPointer(()=>{
            ChooseMode(pet,dog,"ModeNap");
            Check((bool)sleeping.GetValue(nap),"Native mode selection starts the nap");
            ChooseMode(pet,dog,"ModeRest");
            CardPointerChecks.WaitFor(pet,()=>!(bool)asleep.GetValue(nap),"Native rest mode wakes the dog");
            Check(!MittenVisible(scene,dog),"The space above the resting dog is empty");
            Point restingAnchor=dog.PointToScreen(Forehead(dog));
            CardPointerChecks.ClickNative(pet,dog,Forehead(dog),count:2);
            bool painted=false;
            CardPointerChecks.WaitFor(pet,()=>{
                if (!painted && Field(pet,"headPatStartedAt")!=null && pat.IsVisible && pat.Source!=null &&
                    fur.Opacity==0 && dog.Cursor==Cursors.None && MittenVisible(scene,dog)) painted=true;
                return painted;
            },"A real double-click paints the mitten above the dog and hides the system cursor");
            Check((dog.PointToScreen(Forehead(dog))-restingAnchor).Length<=1.5,"Playing the pat preserves the dog's screen anchor");
            CardPointerChecks.WaitFor(pet,()=>Field(pet,"headPatStartedAt")==null && !pat.IsVisible && fur.Opacity==1,
                "Head pat finishes and the original resting dog reappears");
            Check(dog.Cursor!=Cursors.None && !MittenVisible(scene,dog) && Field(pet,"card")==null,
                "Finishing restores the cursor and rest surface without opening a task card");
            Check((dog.PointToScreen(Forehead(dog))-restingAnchor).Length<=1.5,"Finishing the pat preserves the screen anchor");
        });
    }

    internal static void VerifyTaskCardClicks(Window pet) {
        var dog=(Grid)Field(pet,"dog");
        CardPointerChecks.WithSavedPointer(()=>{
            CardPointerChecks.ClickNative(pet,dog,Forehead(dog));
            CardPointerChecks.WaitFor(pet,()=>Field(pet,"card") is Window && ((Window)Field(pet,"card")).IsVisible,
                "A single forehead click still opens the task card when a source is enabled");
            var collapse=(Button)Field(pet,"cardCollapse");
            CardPointerChecks.ClickNative(pet,collapse,new Point(collapse.ActualWidth/2,collapse.ActualHeight/2));
            CardPointerChecks.WaitFor(pet,()=>Field(pet,"card")==null,"The task card closes");
            CardPointerChecks.ClickNative(pet,dog,Forehead(dog),count:2);
            CardPointerChecks.WaitFor(pet,()=>Field(pet,"headPatStartedAt")!=null,"Double-click starts a pat with task status enabled");
            Check(Field(pet,"card")==null,"The double-click suppresses the delayed single-click action");
            CardPointerChecks.WaitFor(pet,()=>Field(pet,"headPatStartedAt")==null,"Timed pose completes");
            Check(Field(pet,"card")==null,"Completing the pat never replays the card click");
        });
    }
}
