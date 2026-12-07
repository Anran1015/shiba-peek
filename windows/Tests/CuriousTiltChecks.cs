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
        Action leave=()=>type.GetMethod("Leave").Invoke(state,null);
        Func<double,bool> active=t=>(bool)type.GetMethod("Animating").Invoke(state,new object[]{t});

        move(40,40,0,true);move(46,40,100,true);move(40,40,200,true);
        Check(active(200) && angle(200)==0 && angle(440)==7 && angle(680)==14 && angle(2680)==14 && angle(2855)==7 && !active(3030),"6 px shake and 480/2000/350ms response");
        for(int i=1;i<=70;i++)move(i%2==0?40:46,40,200+50*i,true);
        Check(!active(3700),"Holding a continuous shake does not repeat after animation");
        move(46,40,4049,true);move(40,40,4100,true);Check(!active(4100),"349 ms is not a new gesture");
        move(46,40,4450,true);move(40,40,4520,true);Check(active(4520),"350 ms of quiet rearms a new independent shake");
        leave();Check(angle(5000)==14,"Leaving does not shorten a triggered animation");
        move(40,40,8000,true);move(40,46,8100,true);move(40,40,8200,true);Check(active(8200),"Independent vertical gesture after exit");

        cancel();move(0,0,0,true);move(4.9,0,100,true);move(0,0,150,true);Check(!active(150),"Both strokes require five source pixels");
        cancel();move(0,0,0,true);move(6,0,50,true);move(25,0,680,true);move(19,0,1380,true);
        Check(active(1380),"Exactly 700 ms from the actual vertex, not the initial threshold");
        cancel();move(0,0,0,true);move(10,0,100,true);
        for(int i=1;i<=5;i++)move(10-i,0,100+145*i,true);
        Check(!active(825),"A slow sampled return exceeds the vertex deadline");
        foreach(double degrees in new[]{90.0,104.9,105.0,106.0,180.0}) {
            cancel();move(20,20,0,true);move(26,20,70,true);
            double a=degrees*Math.PI/180;move(26+6*Math.Cos(a),20+6*Math.Sin(a),180,true);
            Check(active(180)==(degrees>=105),"Turn angle "+degrees);
        }

        cancel();move(40,40,0,true);move(47,40,70,true);move(45,40,80,false);
        move(43,40,180,true);Check(!active(180),"Re-entry jump alone never triggers");
        move(38,40,220,true);Check(active(220),"A real on-dog reversal survives a 100 ms transparent gap");
        cancel();move(40,40,0,true);move(46,40,50,true);move(27,40,65,false);move(25,40,130,true);
        move(24,40,150,true);Check(!active(150),"Travel inside the gap is not part of either stroke");
        cancel();move(40,40,0,true);move(46,40,50,true);move(43,40,60,false);move(43,40,161,true);
        move(37,40,200,true);Check(!active(200),"101 ms outside discards previous travel");
        cancel();move(40,40,0,true);move(46,40,50,true);move(68.1,40,70,false);move(44,40,100,true);
        move(38,40,130,true);Check(!active(130),"A far departure cannot be hidden by returning nearby");
        cancel();move(40,40,0,true);move(46,40,50,true);leave();move(44,40,60,true);
        move(38,40,110,true);Check(!active(110),"Leaving the canvas immediately abandons the outgoing stroke");
        cancel();Check(!active(100)&&angle(100)==0,"Mode changes cancel immediately");
        Console.WriteLine("PASS: small shakes, true reversal vertex, angle threshold, independent rearm, transparent gaps and original tilt timing");
    }
}
