using System;
using System.Reflection;

// Runs against the packaged executable. The clock accepts a deterministic delay source.
internal static class AwakeBlinkChecks {
    static void Check(bool ok,string detail) { if (!ok) throw new InvalidOperationException(detail); }

    public static void Verify(Assembly application) {
        var type = application.GetType("ShibaPeek.AwakeBlink",true);
        foreach (double unit in new[]{0.0,0.5,1.0}) {
            var clock = Activator.CreateInstance(type,BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance,
                                                 null,new object[]{new Func<double>(()=>unit)},null);
            var sample = type.GetMethod("Sample");
            Func<double,bool,bool,int> at = (t,enabled,automatic) => (int)sample.Invoke(clock,new object[]{t,enabled,automatic});
            Func<bool> active = () => (bool)type.GetProperty("Active").GetValue(clock);
            double due = 3000 + 5000*unit;
            Check(at(0,true,true)==0 && at(due-1,true,true)==0 && !active(),"Early spontaneous blink");
            int[] times={0,19,20,44,45,69,70,109,110,149,150,189,190};
            int[] phases={0,0,1,1,2,2,3,3,4,4,5,5,0};
            for(int i=0;i<times.Length;i++) Check(at(due+times[i],true,true)==phases[i],"Blink phase at "+times[i]);
            Check(!active(),"Blink ends at 190 ms");
            double next = 2*due+190;
            Check(at(next-1,true,true)==0 && !active(),"Fresh delay after blink");
            at(next,true,true);Check(active(),"The next random blink starts");
            type.GetMethod("Trigger").Invoke(clock,new object[]{next+50});
            Check(at(next+75,true,true)==3 && at(next+190,true,true)==0,"Hover coalesces with spontaneous blink");
            at(next+191,false,false);Check(!active(),"Hidden/sleeping/reduced motion clears the clock");
            at(next+192,true,true);Check(at(next+192+due-1,true,true)==0 && !active(),"Wake waits again");
            at(next+192+due,true,true);Check(active(),"Awake after fresh interval");
            at(next+193+due,true,false);Check(!active(),"Head-only pose cancels spontaneous blinks");
            double hover=next+200+due;
            type.GetMethod("Trigger").Invoke(clock,new object[]{hover});
            Check(at(hover+80,true,false)==3 && at(hover+190,true,false)==0,"Head-only hover still blinks");
            at(hover+1000,true,false);at(hover+11000,true,false);Check(!active(),"No random docked blink");
            type.GetMethod("Trigger").Invoke(clock,new object[]{hover+11001});
            Check(at(hover+11082,false,false)==0 && !active(),"Sleep/reduced motion immediately cancels a hover blink");
        }
        Console.WriteLine("PASS: random 3–8 s blink, five 190 ms phases, hover, suppression and reset");
    }
}
