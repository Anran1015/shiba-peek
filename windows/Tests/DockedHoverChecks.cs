using System;
using System.Reflection;

internal static class DockedHoverChecks {
    public static void Verify(Assembly app) {
        var type=app.GetType("ShibaPeek.DockedTaskHover",true);
        var state=Activator.CreateInstance(type,true);
        var observe=type.GetMethod("Sample");
        Func<double,bool,bool,bool,bool> at=(t,enabled,visiblePixel,card)=>(bool)observe.Invoke(state,new object[]{t,enabled,visiblePixel,card});
        Action<bool> close=over=>type.GetMethod("RearmAfterClose").Invoke(state,new object[]{over});
        Action<bool,string> check=(ok,message)=>{if(!ok)throw new Exception(message);};
        check(!at(0,true,true,false)&&!at(349,true,true,false)&&at(350,true,true,false),"350ms continuous dwell");
        check(!at(360,true,false,true)&&!at(2000,true,false,true),"Leaving for the card/gap must not open another card");
        close(true);check(!at(2300,true,true,false)&&!at(8000,true,true,false),"Same position cannot reopen after dismissal");
        check(!at(8010,true,false,false)&&!at(8020,true,true,false)&&at(8370,true,true,false),"Exit and re-entry rearm");
        close(false);check(!at(9000,true,true,false)&&!at(9250,true,false,false)&&!at(9260,true,true,false)&&!at(9500,true,true,false),"Transparency and travel break dwell");
        check(!at(9510,false,true,false)&&!at(11000,false,true,false)&&!at(11010,true,true,false)&&at(11360,true,true,false),"Opt-in/mode/menu/drag inhibition resets partial dwell");
        close(false);check(!at(12000,true,true,false),"Fresh visit");type.GetMethod("Interrupt").Invoke(state,null);
        check(!at(20000,true,true,false)&&at(20350,true,true,false),"Hide/menu clears timer before it can expire in background");
    }
}
