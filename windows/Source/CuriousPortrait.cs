using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace ShibaPeek {
    internal sealed partial class PetWindow {
        const int CuriousWidth = 330, CuriousHeight = 189, TailSeam = 181;
        readonly CuriousHeadTilt curious = new CuriousHeadTilt();
        readonly Grid curiousFace = new Grid { IsHitTestVisible = false };
        readonly Image curiousBody = new Image { Stretch = Stretch.Fill, IsHitTestVisible = false, Visibility = Visibility.Hidden };
        readonly Image curiousHead = new Image { Stretch = Stretch.Fill, IsHitTestVisible = false, Visibility = Visibility.Hidden };
        readonly RotateTransform curiousRotation = new RotateTransform();
        readonly RectangleGeometry tailSlice = new RectangleGeometry();
        readonly RectangleGeometry bodySlice = new RectangleGeometry();
        readonly byte[] curiousPixel = new byte[4];

        void SetUpPortrait() {
            RenderOptions.SetBitmapScalingMode(curiousBody,BitmapScalingMode.HighQuality);
            RenderOptions.SetBitmapScalingMode(curiousHead,BitmapScalingMode.HighQuality);
            curiousFace.RenderTransform = curiousRotation;
            curiousBody.Clip = bodySlice;
            dog.Children.Add(fur);
            dog.Children.Add(curiousBody);
            dog.Children.Add(curiousFace);
            curiousFace.Children.Add(curiousHead);
            curiousFace.Children.Add(backing);
            curiousFace.Children.Add(pupilsClip); pupilsClip.Children.Add(pupils);
            curiousFace.Children.Add(lids);
            dog.MouseMove += (s,e) => ObserveCurious(e.GetPosition(dog),clock.Elapsed.TotalMilliseconds);
            dog.MouseLeave += (s,e) => {
                var p = e.GetPosition(dog);
                if (InPortrait(p) && !ContainsCuriousPixel(p)) ObserveCurious(p,clock.Elapsed.TotalMilliseconds);
                else curious.Leave(); // Outside the sprite canvas or over a different HWND.
            };
        }
        bool CanTilt { get { return desktop && !RoamingActive && !held && CanBlink && !ContextMenu.IsOpen; } }
        static bool ContainsPixel(BitmapSource bitmap, double x, double y, byte[] pixel) {
            if (bitmap == null || !(x>=0 && y>=0 && x<bitmap.PixelWidth && y<bitmap.PixelHeight)) return false;
            if (bitmap.Format != PixelFormats.Bgra32 && bitmap.Format != PixelFormats.Pbgra32)
                bitmap = new FormatConvertedBitmap(bitmap,PixelFormats.Bgra32,null,0);
            bitmap.CopyPixels(new Int32Rect((int)x,(int)y,1,1),pixel,4,0);
            return pixel[3] > 51;
        }
        // WPF gives positions in dog-local (already unmirrored) DIPs. During a
        // tilt, sample the immobile body and the head in its own rotated coordinates.
        bool ContainsCuriousPixel(Point p) {
            if (!(dog.Width>0 && dog.Height>0)) return false;
            double sx=CuriousWidth/dog.Width, sy=CuriousHeight/dog.Height;
            if (!(p.X >= 0 && p.X < dog.Width && p.Y >= 0 && p.Y < dog.Height)) return false;
            if (curiousRotation.Angle == 0 || p.X*sx>=TailSeam)
                return ContainsPixel(fur.Source as BitmapSource,p.X*sx,p.Y*sy,curiousPixel);
            var unrotated = curiousRotation.Inverse.Transform(p);
            return ContainsPixel(curiousBody.Source as BitmapSource,p.X*sx,p.Y*sy,curiousPixel) ||
                   ContainsPixel(curiousHead.Source as BitmapSource,unrotated.X*sx,unrotated.Y*sy,curiousPixel);
        }
        bool InPortrait(Point p) {
            return p.X>=0 && p.Y>=0 && p.X<dog.Width && p.Y<dog.Height;
        }
        void ObserveCurious(Point p,double now) {
            if (!CanTilt || !InPortrait(p)) { curious.Leave(); return; }
            bool animating=curious.Animating(now);
            curious.Observe(p.X*CuriousWidth/dog.Width,p.Y*CuriousHeight/dog.Height,now,ContainsCuriousPixel(p));
            if (!animating && curious.Animating(now)) usage?.Record(UsageAction.Tilt);
        }
        void SetCuriousAngle(double screenDegrees) {
            if (screenDegrees <= 0) {
                if (curiousRotation.Angle != 0) {
                    curiousRotation.Angle=0; fur.Clip=null;
                    curiousHead.Visibility=curiousBody.Visibility=Visibility.Hidden;
                }
                return;
            }
            curiousBody.Source=art.Image("curious-underlay");
            curiousHead.Source=art.Image("curious-head");
            double seam=dog.Width*TailSeam/CuriousWidth;
            bodySlice.Rect=new Rect(0,0,seam,dog.Height);
            tailSlice.Rect=new Rect(seam,0,dog.Width-seam,dog.Height);
            fur.Clip=tailSlice;
            curiousHead.Visibility=curiousBody.Visibility=Visibility.Visible;
            curiousRotation.CenterX=dog.Width*76/CuriousWidth;
            curiousRotation.CenterY=dog.Height*132/CuriousHeight;
            curiousRotation.Angle=left ? -screenDegrees : screenDegrees;
        }
        void CancelCurious() { curious.Cancel(); SetCuriousAngle(0); }
    }
}
