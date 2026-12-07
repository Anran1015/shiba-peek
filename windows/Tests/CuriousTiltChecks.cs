using System;
using System.Reflection;

internal static class CuriousTiltChecks {
    static void Check(bool ok,string detail) { if (!ok) throw new InvalidOperationException(detail); }

    public static void Verify(Assembly app) {
        var type=app.GetType("ShibaPeek.CuriousHeadTilt",true);
        var state=Activator.CreateInstance(type,true);
        Action<double,double,double,bool> move = (x,y,t,inside)=>type.GetMethod("Observe").Invoke(state,new object[]{x,y,t,inside});
        Func<double,double> angle=t=>(double)type.GetMethod("Angle").Invoke(state,new object[]{t});
        Action cancel=()=>type.GetMethod("Cancel").Invoke(state,null);
        Func<double,bool> active=t=>(bool)type.GetMethod("Animating").Invoke(state,new object[]{t});
        move(0,0,0,true);move(4,0,25,true);move(8,0,50,true);move(4,0,75,true);move(0,0,100,true);
        Check(active(100) && angle(100)==0 && angle(340)==7 && angle(580)==14 && angle(2580)==14 && angle(2755)==7 && !active(2930),"480 ms in, 2 s hold, 350 ms out");
        for (int i=1;i<=90;i++) move(i%2==0?0:12,0,100+100*i,true);
        Check(!active(9100),"Sustained motion must not repeat");
        move(10,0,9900,true);move(0,0,10000,true);Check(active(10000),"A quiet 750 ms rearms without leaving");
        move(0,0,10100,false);Check(angle(10500)==14,"Leaving must not shorten a triggered response");
        move(0,15,15000,true);move(0,5,15100,true);move(0,15,15200,true);Check(active(15200),"Fresh vertical shake after leaving");
        cancel();move(0,0,0,true);move(7,0,100,true);move(0,0,200,true);Check(!active(201),"Short jitter");
        cancel();move(0,0,0,true);move(10,0,100,true);move(10,10,190,true);Check(!active(191),"Perpendicular motion");
        cancel();move(0,0,0,true);move(12,0,100,true);
        for(int i=1;i<=8;i++)move(12-i,0,100+100*i,true);
        Check(!active(900),"Slow, steadily sampled return must also obey the 550 ms limit");
        cancel();move(0,0,0,true);move(12,0,100,true);move(0,0,660,true);Check(!active(660),"Slow reversal");
        cancel();move(0,0,0,true);move(12,0,100,true);move(5,0,150,false);move(0,0,180,true);Check(!active(181),"Travel outside the dog breaks the gesture");
        cancel();move(10,10,0,true);move(20,10,40,true);move(14,3,95,true);Check(active(95),"Diagonal reversal beyond 115 degrees");
        cancel();Check(!active(100)&&angle(100)==0,"Mode changes cancel without continuing the old pose");
        Console.WriteLine("PASS: shake reversal, timing, latch, rearm, transparency resets and cancel");
    }
}
