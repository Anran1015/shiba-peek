using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace ShibaPeek {
    internal sealed partial class PetWindow {
        WanderRoute wanderRoute;
        WanderArtwork wanderArt;
        Art wanderArtOwner;
        double lastWanderTime, nextWanderScan;
        List<WanderSurface> wanderRows = new List<WanderSurface>();
        bool movingWanderByHand, lastWanderHeading;
        double heldHeader, heldFractionX, heldFractionY;

        internal bool RoamingActive { get { return wanderRoute != null; } }
        internal bool WanderHeadingRight { get { return RoamingActive ? wanderRoute.HeadingRight : lastWanderHeading; } }
        internal void StartWandering() { StartWandering(left); }
        internal void StartWandering(bool headingRight) {
            if(RoamingActive)return;
            CancelCurious();
            if(card!=null)card.Close();
            double now=clock.Elapsed.TotalMilliseconds;
            nap.Wake(now); nap.Advance(now,false,false,SystemParameters.ClientAreaAnimation);
            EnsureWanderArtwork();
            var area=WanderSurfaces.WorkArea(this);var stand=WanderGeometry.WalkSize(zoom);
            double oldBottom=Top+Canvas.GetTop(dog)+dog.Height;
            if(double.IsNaN(oldBottom))oldBottom=area.Top+area.Height*.55;
            double center;
            if(desktop && !double.IsNaN(Left+dog.Width))center=Left+Canvas.GetLeft(dog)+dog.Width/2;
            else center=headingRight?area.Left+stand.Width/2+24:area.Right-stand.Width/2-24;
            wanderRoute=new WanderRoute(wanderArt.Geometry,area,zoom,new Point(center,oldBottom),headingRight);
            desktop=true;hover=false;movingWanderByHand=false;lastWanderHeading=headingRight;
            lastWanderTime=now;nextWanderScan=0;wanderRows.Clear();
            DrawWanderPose(now);Save();
        }

        internal void StopWandering() {
            if(!RoamingActive)return;
            var resting=art.Image("full");
            var origin=wanderRoute.RestWindowOrigin(new Size(resting.PixelWidth*zoom/3,resting.PixelHeight*zoom/3),BadgeHeight);
            lastWanderHeading=wanderRoute.HeadingRight;wanderRoute=null;movingWanderByHand=false;wanderRows.Clear();
            x=origin.X;y=origin.Y;
            desktop=true;nap.Wake(clock.Elapsed.TotalMilliseconds);
            LayoutPet();RenderDog();Save();
        }
        void EnsureWanderArtwork() {
            if(wanderArtOwner==art && wanderArt!=null)return;
            wanderArt=new WanderArtwork(art,coat);wanderArtOwner=art;
        }

        internal void LayoutWandering() {
            if(!RoamingActive)return;
            EnsureWanderArtwork();
            var area=movingWanderByHand?wanderRoute.WorkArea:WanderSurfaces.WorkArea(this);
            if(area!=wanderRoute.WorkArea || zoom!=wanderRoute.Zoom) {
                wanderRoute.Reconfigure(area,zoom);nextWanderScan=0;wanderRows.Clear();
            }
            DrawWanderPose(clock.Elapsed.TotalMilliseconds);
        }
        internal void RenderWandering(double elapsedMs) {
            if(!RoamingActive)return;
            double dt=(elapsedMs-lastWanderTime)/1000;lastWanderTime=elapsedMs;
            bool motion=SystemParameters.ClientAreaAnimation;
            // Wandering is awake even when the desktop has no tasks. Explicit nap
            // settles the pet through StopWandering before the resting nap starts.
            nap.Advance(elapsedMs,false,tasksActive,motion);
            if(!IsVisible || WindowState==WindowState.Minimized)return;
            EnsureWanderArtwork();
            bool pause=!motion || movingWanderByHand || held || card!=null || (ContextMenu!=null && ContextMenu.IsOpen);
            if(!pause) {
                if(elapsedMs>=nextWanderScan) {
                    var area=WanderSurfaces.WorkArea(this);
                    wanderRoute.Reconfigure(area,zoom);
                    wanderRows=WanderSurfaces.Read(this,area);nextWanderScan=elapsedMs+450;
                }
                wanderRoute.Step(dt,wanderRows);
            } else if(!movingWanderByHand)wanderRoute.Pause();
            DrawWanderPose(elapsedMs);
        }

        void DrawWanderPose(double elapsedMs) {
            var pose=wanderRoute.Pose;var rect=pose.Bounds;
            bool below=rect.Top-BadgeHeight < wanderRoute.WorkArea.Top;
            double header=below?0:BadgeHeight;
            dog.Width=rect.Width;dog.Height=rect.Height;Width=rect.Width;Height=rect.Height+BadgeHeight;
            Left=rect.Left;Top=rect.Top-header;x=Left;y=Top;
            Canvas.SetLeft(dog,0);Canvas.SetTop(dog,header);
            dog.RenderTransform=new ScaleTransform(pose.Mirror?-1:1,pose.Inverted?-1:1);
            int tail=awakeTail.Sample(elapsedMs,IsVisible && SystemParameters.ClientAreaAnimation);
            fur.Source=wanderArt.Image(pose,tail);
            backing.Visibility=pupilsClip.Visibility=lids.Visibility=sleepMarks.Visibility=Visibility.Hidden;
            bool walking = pose.LedgeFrame < 0 && pose.Blend < 0;
            int phase = SampleBlink(elapsedMs, walking, walking);
            if (phase == 0) walkLids.Visibility = Visibility.Hidden;
            else {
                Point offset;
                var tile = wanderArt.Eyelids(pose.WalkFrame, phase, out offset);
                double sx = rect.Width / 328, sy = rect.Height / 314;
                walkLids.Source = tile;
                walkLids.Width = tile.PixelWidth * sx;
                walkLids.Height = tile.PixelHeight * sy;
                walkLids.Margin = new Thickness(offset.X * sx, offset.Y * sy, 0, 0);
                walkLids.Visibility = Visibility.Visible;
            }
            bubble.Measure(new Size(double.PositiveInfinity,BadgeHeight));double bw=bubble.DesiredSize.Width;
            double anchor=Width*(pose.LedgeFrame>=0||pose.Blend>=0?.5:(pose.Mirror?.74:.26));
            Canvas.SetLeft(bubble,WanderGeometry.Clamp(anchor-bw/2,0,Width-bw));Canvas.SetTop(bubble,below?rect.Height+2:2);
            if(releases.Badge!=null) {
                var pin=wanderArt.BeretPin(pose,zoom);
                PlaceReleaseStar(pin.X,header+pin.Y);
            }
            if(card!=null)PlaceCard();
        }

        internal void DragWandering(double windowLeft,double windowTop) {
            if(!RoamingActive)return;
            if(!movingWanderByHand) {
                var r=wanderRoute.Pose.Bounds;heldHeader=Canvas.GetTop(dog);
                heldFractionX=WanderGeometry.Clamp((down.X-r.Left)/r.Width,0,1);
                heldFractionY=WanderGeometry.Clamp((down.Y-r.Top)/r.Height,0,1);
                if(card!=null)card.Close();
                movingWanderByHand=true;wanderRoute.BeginDrag();nextWanderScan=0;wanderRows.Clear();
            }
            var point=new Point(windowLeft,windowTop+heldHeader);var size=wanderRoute.Pose.Bounds.Size;
            var mouse=new Point(point.X+heldFractionX*size.Width,point.Y+heldFractionY*size.Height);
            wanderRoute.MoveHeld(WanderSurfaces.WorkAreaAt(this,mouse),point);
            DrawWanderPose(clock.Elapsed.TotalMilliseconds);
        }
        internal void FinishWanderingDrag() {
            if(!RoamingActive || !movingWanderByHand)return;
            wanderRoute.Drop(heldFractionX,heldFractionY);movingWanderByHand=false;
            lastWanderTime=clock.Elapsed.TotalMilliseconds;nextWanderScan=0;
            DrawWanderPose(lastWanderTime);Save();
        }
        internal bool HitWanderingDog(Point windowPoint) {
            if(!RoamingActive)return false;
            var pose=wanderRoute.Pose;
            double u=(windowPoint.X-Canvas.GetLeft(dog))/dog.Width,v=(windowPoint.Y-Canvas.GetTop(dog))/dog.Height;
            if(u<0||u>=1||v<0||v>=1)return false;
            var bitmap=fur.Source as BitmapSource;if(bitmap==null)return false;
            int sx=Math.Min(bitmap.PixelWidth-1,(int)((pose.Mirror?1-u:u)*bitmap.PixelWidth));
            int sy=Math.Min(bitmap.PixelHeight-1,(int)((pose.Inverted?1-v:v)*bitmap.PixelHeight));
            if(bitmap.Format!=PixelFormats.Pbgra32 && bitmap.Format!=PixelFormats.Bgra32)bitmap=new FormatConvertedBitmap(bitmap,PixelFormats.Pbgra32,null,0);
            var pixel=new byte[4];bitmap.CopyPixels(new Int32Rect(sx,sy,1,1),pixel,4,0);return pixel[3]>51;
        }
    }
}
