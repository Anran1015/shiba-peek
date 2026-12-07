using System;
using System.Reflection;

internal static class CardDismissalChecks {
    public static void Verify(Assembly app) {
        var choose=app.GetType("ShibaPeek.CardClickTarget",true).GetMethod("CloseForTarget",BindingFlags.Static|BindingFlags.NonPublic);
        var owner=new IntPtr(10);var card=new IntPtr(11);var external=new IntPtr(12);
        Func<int,IntPtr,bool> closes=(message,hit)=>(bool)choose.Invoke(null,new object[]{message,hit,card,owner});
        foreach(int down in new[]{0x201,0x204,0x207,0x20b}) {
            if(!closes(down,external)||!closes(down,IntPtr.Zero)||closes(down,card)) throw new Exception("Outside/inside button-down routing");
            if(closes(down,owner)!=(down!=0x201)) throw new Exception("Owner left click must complete its local gesture");
        }
        foreach(int other in new[]{0x200,0x202,0x20a,0x20e})
            if(closes(other,external)||closes(other,card)||closes(other,owner)) throw new Exception("Motion, wheel or release must not dismiss");
        Console.WriteLine("PASS button routing for card, owner, desktop and other windows");
    }
}
