using System;
using System.Collections.Generic;
using System.Windows;

namespace ShibaPeek {
    // Managed counterpart of the Mac desktop walk, window ledge and inner-screen
    // perimeter. Position is a registered sprite rectangle, not the pet window's
    // rectangle (which also includes a badge).
    internal sealed class WanderRoute {
        readonly WanderGeometry art;
        WanderLedge ledge;
        WanderPhase rim = WanderPhase.Walk;
        bool ceiling, wallRight, goingUp;
        double zoom, gait, progress, footY, startY;
        double? blockedAt;
        public WanderPose Pose { get; private set; }
        public bool HeadingRight { get; private set; }
        public Rect WorkArea { get; private set; }
        public double Zoom { get {return zoom;} }
        public WanderPhase Phase { get { return ledge == null ? rim : ledge.Phase; } }
        public bool NeedsGround { get { return ledge!=null || rim!=WanderPhase.Walk || ceiling || Pose.Inverted; } }

        public WanderRoute(WanderGeometry art,Rect area,double scale,Point foot,bool right) {
            this.art=art;HeadingRight=right; Reset(area,scale,foot);
        }
        void Reset(Rect area,double scale,Point foot) {
            WorkArea=area;zoom=scale;ledge=null;rim=WanderPhase.Walk;ceiling=false;blockedAt=null;
            Pose=WanderGeometry.Walk(foot,zoom,HeadingRight,false,-1); Pose.Bounds=WanderGeometry.KeepVisible(Pose.Bounds,area);
        }
        public void Reconfigure(Rect area,double scale) {
            if(WorkArea==area && scale==zoom)return;
            var r=Pose.Bounds;Reset(area,scale,new Point(r.X+r.Width/2,r.Bottom));
        }
        public void BeginDrag() {
            // Preserve the artwork in the hand, but remove every previous route anchor.
            ledge=null;rim=WanderPhase.Walk;ceiling=false;blockedAt=null;
        }
        public void MoveHeld(Rect area, Point topLeft) {
            WorkArea=area;Pose.Bounds=WanderGeometry.KeepVisible(new Rect(topLeft,Pose.Bounds.Size),area);
        }
        public void Drop(double u,double v) {
            var old=Pose.Bounds; var stand=WanderGeometry.WalkSize(zoom);
            Reset(WorkArea,zoom,new Point(old.X+u*old.Width+(.5-u)*stand.Width,old.Y+v*old.Height+(1-v)*stand.Height));
        }
        public Point RestWindowOrigin(Size resting,double badge) {
            var r=Pose.Bounds;
            double feet=NeedsGround?WorkArea.Bottom-2:r.Bottom;
            return new Point(WanderGeometry.Clamp(r.X+r.Width/2-resting.Width/2,WorkArea.Left,WorkArea.Right-resting.Width),
                             WanderGeometry.Clamp(feet-resting.Height-badge,WorkArea.Top,WorkArea.Bottom-resting.Height-badge));
        }
        public void Pause() { if (Phase==WanderPhase.Walk && Pose.LedgeFrame<0 && Pose.Blend<0) Pose.WalkFrame=-1; }

        public void Step(double dt,IList<WanderSurface> surfaces) {
            if(dt<=0 || double.IsNaN(dt) || double.IsInfinity(dt))return;
            dt=Math.Min(.065,dt);
            var safe=WanderGeometry.Safe(WorkArea);
            if(ledge!=null) {
                Pose=ledge.Advance(WorkArea,surfaces,Pose,dt);
                Pose.Bounds=WanderGeometry.KeepVisible(Pose.Bounds,WorkArea);
                if(ledge.Finished)ledge=null;
                return;
            }
            if(rim!=WanderPhase.Walk) {AdvanceRim(safe,dt); return;}
            var from=Pose.Bounds;
            double unit=zoom*WanderGeometry.WalkUnit;
            double x=WanderGeometry.Clamp(from.X+(HeadingRight?1:-1)*24*unit*dt,safe.Left,safe.Right-from.Width);
            bool blocked;
            ledge=WanderLedge.Contact(art,WorkArea,surfaces,from,x-from.X,zoom,ceiling,out blocked);
            if(ledge!=null) {Pose=ledge.Advance(WorkArea,surfaces,Pose,0);blockedAt=null;return;}
            if(blocked) {
                // A narrow pocket with obstructions on both sides must not flicker between headings.
                if(!blockedAt.HasValue||Math.Abs(blockedAt.Value-from.X)>.001)HeadingRight=!HeadingRight;
                blockedAt=from.X;Pose=WanderGeometry.Walk(new Point(from.X+from.Width/2,from.Bottom),zoom,HeadingRight,ceiling,-1); return;
            }
            gait+=Math.Abs(x-from.X)/unit;
            Pose=WanderGeometry.Walk(new Point(x+from.Width/2,from.Bottom),zoom,HeadingRight,ceiling,(int)(gait/11.83*24)%24);
            if(blockedAt.HasValue && Math.Abs(x-blockedAt.Value)>2)blockedAt=null;
            bool atEdge=HeadingRight?Pose.Bounds.Right>=safe.Right-.001:Pose.Bounds.Left<=safe.Left+.001;
            if(!atEdge)return;
            var blend=art.BlendSize(zoom);
            if(safe.Width<blend.Width+10*zoom || safe.Height<blend.Height+12*zoom) {HeadingRight=!HeadingRight;return;}
            wallRight=HeadingRight;goingUp=!ceiling;progress=0;footY=startY=from.Bottom;gait=0;rim=WanderPhase.RimEnter;
        }
        Rect Aligned(Rect safe,Size size,double foot,double inward) {
            return new Rect(wallRight?safe.Right-size.Width-inward:safe.Left+inward,foot-size.Height,size.Width,size.Height);
        }
        void AdvanceRim(Rect safe,double dt) {
            var wall=art.LedgeSize(105,zoom);var walk=WanderGeometry.WalkSize(zoom);var blend=art.BlendSize(zoom);
            double wallTop=safe.Top+wall.Height,walkTop=safe.Top+walk.Height;
            if(rim==WanderPhase.RimWall) {
                double destination=goingUp?wallTop:safe.Bottom,unit=zoom*WanderGeometry.LedgeUnit;
                double delta=Math.Min(Math.Abs(destination-footY),24*unit*dt);
                footY+=goingUp?-delta:delta;gait+=delta/unit;
                int step=(int)Math.Floor(gait/20*24)%24;
                Pose=new WanderPose { Bounds=Aligned(safe,wall,footY,0),Mirror=wallRight,LedgeFrame=105+(goingUp?step:(24-step)%24) };
                if(Math.Abs(footY-destination)<.001){rim=WanderPhase.RimExit;startY=destination;progress=0;}
                return;
            }
            bool entering=rim==WanderPhase.RimEnter;
            progress=Math.Min(1,progress+dt/.32);
            double t=WanderGeometry.Ease(progress);
            bool walkRight=entering?wallRight:!wallRight;
            double end=entering?WanderGeometry.Clamp(startY+(goingUp?-6:6)*WanderGeometry.LedgeUnit*zoom,wallTop,safe.Bottom)
                               :(goingUp?walkTop:safe.Bottom);
            footY=WanderGeometry.Lerp(startY,end,t);
            double inward=entering?0:t*6*WanderGeometry.WalkUnit*zoom;
            if(progress>=1) {
                if(entering) {
                    rim=WanderPhase.RimWall;Pose=new WanderPose{Bounds=Aligned(safe,wall,footY,0),Mirror=wallRight,LedgeFrame=105};
                } else {
                    rim=WanderPhase.Walk;ceiling=goingUp;HeadingRight=walkRight;
                    Pose=new WanderPose{Bounds=Aligned(safe,walk,footY,inward),Mirror=walkRight,Inverted=ceiling};
                }
                return;
            }
            Rect canvas=Aligned(safe,blend,Math.Max(footY,safe.Top+blend.Height),inward);
            Pose=new WanderPose { Bounds=canvas, Blend=(int)Math.Round((entering?t:1-t)*8),
                BlendWalkRight=walkRight,BlendWallRight=wallRight,BlendCeiling=entering?ceiling:goingUp,
                BlendWalkY=(footY-walk.Height-canvas.Top)/(zoom*WanderGeometry.WalkPixel) };
        }
    }
}
