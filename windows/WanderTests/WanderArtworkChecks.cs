using System;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.Serialization.Json;
using System.Windows.Media;
using System.Windows.Media.Imaging;

// Run next to a staged Windows executable and Heads directory. No registry or live window is required.
internal static class WanderArtworkChecks {
    static void Check(bool ok,string message) { if(!ok)throw new InvalidOperationException(message); }
    static byte[] Pixels(BitmapSource source) {
        var image=new FormatConvertedBitmap(source,PixelFormats.Pbgra32,null,0);
        var data=new byte[image.PixelWidth*image.PixelHeight*4];image.CopyPixels(data,image.PixelWidth*4,0);return data;
    }
    [STAThread] public static void Main(string[] args) {
        var app=Assembly.LoadFrom(args[0]);
        var type=app.GetType("ShibaPeek.WanderArtwork",true);
        var action=type.GetMethod("Image");var poseType=app.GetType("ShibaPeek.WanderPose",true);
        int[][] rows;
        using(var file=File.OpenRead(Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"Heads","tail-twitch.json")))
            rows=(int[][])new DataContractJsonSerializer(typeof(int[][])).ReadObject(file);
        foreach(string coat in new[]{"black","golden","white"}) {
            var baseArt=Activator.CreateInstance(app.GetType("ShibaPeek.Art",true),new object[]{coat});
            var art=Activator.CreateInstance(type,new object[]{baseArt,coat});
            var pose=Activator.CreateInstance(poseType,true);
            foreach(var key in new[]{0,1,16,24,25,48,75,129,130,153}) {
                poseType.GetField("WalkFrame").SetValue(pose,key<25?key-1:-1);
                poseType.GetField("LedgeFrame").SetValue(pose,key>=25?key-25:-1);
                var original=(BitmapSource)action.Invoke(art,new object[]{pose,0});
                var neutral=Pixels(original);var bounds=rows[key];
                foreach(int tail in new[]{6,11}) {
                    var alternate=(BitmapSource)action.Invoke(art,new object[]{pose,tail});
                    var changed=Pixels(alternate);int count=0;
                    for(int i=0;i<changed.Length;i++)if(changed[i]!=neutral[i]) {
                        int x=i/4%original.PixelWidth,y=i/4/original.PixelWidth;
                        Check(x>=bounds[0]&&x<bounds[0]+bounds[2]&&y>=bounds[1]&&y<bounds[1]+bounds[3],"Patch escaped its registered tail area");count++;
                    }
                    Check(count>10,"Visible tail must move independently: "+coat+" frame "+key);
                }
            }
            poseType.GetField("Blend").SetValue(pose,4);poseType.GetField("BlendWallRight").SetValue(pose,true);poseType.GetField("BlendCeiling").SetValue(pose,true);
            var a=Pixels((BitmapSource)action.Invoke(art,new object[]{pose,6}));var b=Pixels((BitmapSource)action.Invoke(art,new object[]{pose,11}));
            Check(!a.SequenceEqual(b),"Corner keeps registered tail motion");
        }
        Console.WriteLine("PASS: three Windows coats, registered walking/climbing tail patches, ceiling-turn compositing.");
    }
}
