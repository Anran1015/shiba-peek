using System;
using System.IO;
using System.Runtime.Serialization.Json;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace ShibaPeek {
    // Draw and hit-test the registered Mac PNG crops, in the same 44.8-DIP head baseline.
    internal sealed class WanderArtwork {
        public readonly WanderGeometry Geometry;
        readonly int[][] patches;
        readonly Art art;
        readonly string coat;
        int lastKey = -1, lastTwist; BitmapSource lastBitmap;
        int blendStep = -1, blendY, blendTwist; bool blendRight,blendWalkRight,blendCeiling; BitmapSource blendBitmap;
        static readonly int[] Degrees = {
            0, -2, -3, 2, 8, 13, 14, 10, 3, -5, -11, -11, -6, 1, 9, 14,
            16, 14, 8, 0, -6, -8, -5, -1, 3, 6, 6, 5, 3, 1, -1, -2,
            -1, -1, 0, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, -1,
            -4, -6, -6, 0, 7, 12, 12, 6, -4, -12, -14, -8, 1, 10, 16, 16,
            10, 2, -7, -11, -8, -2, 5, 10, 12, 11, 7, 2, -4, -7, -7, -5,
            -2, 1, 3, 4, 4, 2, 0, -1, -1, -1, 0, 0, 1, 1, 1, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 3, 6, 8, 7, 2, -5, -10, -12,
            -8, -2, 5, 11, 15, 15, 10, 4, -4, -9, -9, -7, -3, 2, 5, 7,
            7, 6, 4, 2, -1, -2, -3, -2, 0, 1, 1, 1, 1, 0, 0, 0,
            0
        };
        static int[][] ReadTable(string file,int rows,int columns) {
            using(var stream=File.OpenRead(Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"Heads",file))) {
                var table=(int[][])new DataContractJsonSerializer(typeof(int[][])).ReadObject(stream);
                if(table==null||table.Length!=rows)throw new InvalidDataException("Invalid artwork table: "+file);
                foreach(var row in table)if(row==null||row.Length!=columns)throw new InvalidDataException("Invalid artwork row: "+file);
                return table;
            }
        }
        static readonly Lazy<WanderGeometry> SharedGeometry=new Lazy<WanderGeometry>(() => {
            var rows=ReadTable("ledge-bounds.json",129,4); var bounds=new Int32Rect[rows.Length];
            for(int i=0;i<rows.Length;i++)bounds[i]=new Int32Rect(rows[i][0],rows[i][1],rows[i][2],rows[i][3]);
            return new WanderGeometry(bounds);
        });
        static readonly Lazy<int[][]> SharedPatches=new Lazy<int[][]>(()=>ReadTable("tail-twitch.json",154,6));
        public WanderArtwork(Art art,string coat) {this.art=art;this.coat=coat;Geometry=SharedGeometry.Value;patches=SharedPatches.Value;}
        static readonly Lazy<int[][]> BeretPins = new Lazy<int[][]>(() => ReadTable("beret-pins.json",154,2));
        public Point BeretPin(WanderPose pose, double zoom) {
            Func<int,bool,bool,bool,bool,double,Point> point = (frame,ledge,mirror,inverted,alignRight,offset) => {
                var pin = BeretPins.Value[ledge ? 25+frame : 1+frame];
                var size = ledge ? Geometry.LedgeSize(frame,zoom) : WanderGeometry.WalkSize(zoom);
                double unit = zoom * (ledge ? WanderGeometry.LedgePixel : WanderGeometry.WalkPixel);
                double x = alignRight ? pose.Bounds.Width-size.Width : 0;
                return new Point(x + (mirror ? size.Width-pin[0]*unit : pin[0]*unit),
                                 offset + (inverted ? size.Height-pin[1]*unit : pin[1]*unit));
            };
            if(pose.Blend>=0) {
                var walk=point(-1,false,pose.BlendWalkRight,pose.BlendCeiling,pose.BlendWallRight,pose.BlendWalkY*zoom*WanderGeometry.WalkPixel);
                var grip=point(105,true,pose.BlendWallRight,false,pose.BlendWallRight,pose.Bounds.Height-Geometry.LedgeSize(105,zoom).Height);
                return walk + (grip-walk)*(pose.Blend/8.0);
            }
            bool climbing=pose.LedgeFrame>=0;
            return point(climbing?pose.LedgeFrame:pose.WalkFrame,climbing,pose.Mirror,pose.Inverted,false,0);
        }
        static readonly Lazy<int[][]> BlinkOffsets = new Lazy<int[][]>(() => ReadTable("walk-blink-offsets.json",25,2));
        public BitmapSource Eyelids(int walkFrame, int phase, out Point offset) {
            int row = walkFrame + 1; // stand, then walk-00 through walk-23
            var xy = BlinkOffsets.Value[row];
            offset = new Point(xy[0], xy[1]);
            return art.CropTile(coat + "-walk-blink", phase-1, row, 5, 25);
        }
        public BitmapSource Image(WanderPose pose,int tailFrame) {
            int degrees=Degrees[Math.Min(Degrees.Length-1,Math.Max(0,tailFrame))];
            int twist=(int)Math.Round(WanderGeometry.Clamp(degrees/7.5,-2,2),MidpointRounding.AwayFromZero);
            if(pose.Blend>=0)return Corner(pose,twist);
            return Sprite(pose.LedgeFrame>=0 ? 25+pose.LedgeFrame : pose.WalkFrame+1,twist);
        }
        static BitmapSource Pixels(BitmapSource source) {
            if(source.Format==PixelFormats.Pbgra32)return source;
            var converted=new FormatConvertedBitmap(source,PixelFormats.Pbgra32,null,0);converted.Freeze();return converted;
        }
        BitmapSource Sprite(int key,int twist) {
            if(key==lastKey && twist==lastTwist)return lastBitmap;
            BitmapSource source;
            if(key<25)source=art.LoadAsset(coat+(key==0?"-stand":"-walk-"+(key-1).ToString("00",System.Globalization.CultureInfo.InvariantCulture)));
            else {
                int index=key-25, page=index/24, tile=index%24;
                var sheet=art.LoadAsset(coat+"-ledge-"+page);
                var r=Geometry.Ledges[index];r.X+=tile%6*(sheet.PixelWidth/6);r.Y+=tile/6*(sheet.PixelHeight/4);
                var crop=new CroppedBitmap(sheet,r);crop.Freeze();source=crop;
            }
            if(twist!=0) {
                var row=patches[key];int variant=twist<0?twist+2:twist+1;
                var patchRect=new Int32Rect(row[4]+variant*row[2],row[5],row[2],row[3]);
                var patch=new CroppedBitmap(art.LoadAsset(coat+"-tail-twitch"),patchRect);patch.Freeze();
                int stride=row[2]*4;var bytes=new byte[stride*row[3]];Pixels(patch).CopyPixels(bytes,stride,0);
                var copy=new WriteableBitmap(Pixels(source));copy.WritePixels(new Int32Rect(row[0],row[1],row[2],row[3]),bytes,stride,0);
                copy.Freeze();source=copy;
            }
            lastKey=key;lastTwist=twist;lastBitmap=source;return source;
        }
        static byte[] DrawLayer(BitmapSource image,int w,int h,double width,double height,double x,double y,bool right,bool inverted) {
            var visual=new DrawingVisual();
            RenderOptions.SetBitmapScalingMode(visual,BitmapScalingMode.HighQuality);
            using(var context=visual.RenderOpen()) {
                context.PushTransform(new MatrixTransform(right?-1:1,0,0,inverted?-1:1,x+(right?width:0),y+(inverted?height:0)));
                context.DrawImage(image,new Rect(0,0,width,height));context.Pop();
            }
            var buffer=new RenderTargetBitmap(w,h,96,96,PixelFormats.Pbgra32);buffer.Render(visual);
            var rgba=new byte[w*h*4];buffer.CopyPixels(rgba,w*4,0);return rgba;
        }
        BitmapSource Corner(WanderPose pose,int twist) {
            int offset=(int)Math.Round(pose.BlendWalkY),step=pose.Blend;
            if(step==blendStep&&twist==blendTwist&&offset==blendY&&blendRight==pose.BlendWallRight&&blendWalkRight==pose.BlendWalkRight&&blendCeiling==pose.BlendCeiling)return blendBitmap;
            double unit=WanderGeometry.WalkPixel;var size=Geometry.BlendSize(1);int w=(int)Math.Round(size.Width/unit),h=(int)Math.Round(size.Height/unit);
            var wall=Geometry.LedgeSize(105,1);double ww=wall.Width/unit,wh=wall.Height/unit;
            var a=DrawLayer(Sprite(0,twist),w,h,328,314,pose.BlendWallRight?w-328:0,offset,pose.BlendWalkRight,pose.BlendCeiling);
            var b=DrawLayer(Sprite(130,twist),w,h,ww,wh,pose.BlendWallRight?w-ww:0,h-wh,pose.BlendWallRight,false);
            for(int i=0;i<a.Length;i++)a[i]=(byte)((a[i]*(8-step)+b[i]*step+4)/8);
            blendBitmap=BitmapSource.Create(w,h,96,96,PixelFormats.Pbgra32,null,a,w*4);blendBitmap.Freeze();
            blendStep=step;blendTwist=twist;blendY=offset;blendRight=pose.BlendWallRight;blendWalkRight=pose.BlendWalkRight;blendCeiling=pose.BlendCeiling;
            return blendBitmap;
        }
    }
}
