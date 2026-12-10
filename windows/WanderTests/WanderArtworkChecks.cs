using System;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.Serialization.Json;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

// Run next to a staged Windows executable and Heads directory. No registry or live window is required.
internal static class WanderArtworkChecks {
    static void Check(bool ok,string message) { if(!ok)throw new InvalidOperationException(message); }
    static byte[] Pixels(BitmapSource source) {
        var image=new FormatConvertedBitmap(source,PixelFormats.Pbgra32,null,0);
        var data=new byte[image.PixelWidth*image.PixelHeight*4];image.CopyPixels(data,image.PixelWidth*4,0);return data;
    }
    public static void Verify(Assembly app) {
        var type=app.GetType("ShibaPeek.WanderArtwork",true);
        var action=type.GetMethod("Image");var poseType=app.GetType("ShibaPeek.WanderPose",true);
        int[][] rows;
        using(var file=File.OpenRead(Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"Heads","tail-twitch.json")))
            rows=(int[][])new DataContractJsonSerializer(typeof(int[][])).ReadObject(file);
        foreach(string coat in new[]{"black","golden","sesame","white"}) {
            var baseArt=Activator.CreateInstance(app.GetType("ShibaPeek.Art",true),new object[]{coat});
            var art=Activator.CreateInstance(type,new object[]{baseArt,coat});
            var pose=Activator.CreateInstance(poseType,true);
            var blink=type.GetMethod("Eyelids");
            var sheet=(BitmapSource)baseArt.GetType().GetMethod("LoadAsset").Invoke(baseArt,new object[]{coat+"-walk-blink"});
            Check(sheet.PixelWidth%5==0 && sheet.PixelHeight%25==0,"Invalid eye sheet dimensions");
            var dataFile=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"Heads","walk-blink-offsets.json");
            int[][] offsets;
            using(var file=File.OpenRead(dataFile)) offsets=(int[][])new DataContractJsonSerializer(typeof(int[][])).ReadObject(file);
            for(int row=0; row<25; row++) {
                for(int phase=1; phase<=5; phase++) {
                    var args=new object[]{row-1,phase,null};
                    var result=(BitmapSource)blink.Invoke(art,args);var offset=(Point)args[2];
                    int w=sheet.PixelWidth/5, h=sheet.PixelHeight/25;
                    Check(offset.X==offsets[row][0] && offset.Y==offsets[row][1] && offset.X>=0 && offset.Y>=0
                          && offset.X+w<=328 && offset.Y+h<=314,"Walking eye placement");
                    var expected=new CroppedBitmap(sheet,new Int32Rect((phase-1)*w,row*h,w,h));
                    var actual=Pixels(result);
                    Check(actual.SequenceEqual(Pixels(expected)) && actual.Any(channel=>channel!=0),"Wrong walking eye frame");
                }
            }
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
        Console.WriteLine("PASS: four Windows coats, registered walking/climbing tail patches, ceiling-turn compositing.");
    }
}
