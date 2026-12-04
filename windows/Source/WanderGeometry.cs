using System;
using System.Collections.Generic;
using System.Windows;

namespace ShibaPeek {
    // Front-to-back native window snapshot, expressed in screen DIPs (positive Y down).
    internal sealed class WanderSurface {
        public IntPtr Id;
        public Rect Bounds;
        public bool Targetable;
    }

    internal enum WanderPhase { Walk, Grip, Ascend, Crest, Roof, Uncrest, Descend, Release, RimEnter, RimWall, RimExit }

    // Position, orientation and artwork come from the same clock, including when dragged.
    internal sealed class WanderPose {
        public Rect Bounds;
        public bool Mirror, Inverted;
        public int WalkFrame = -1, LedgeFrame = -1;
        public int Blend = -1; // 0..8: standing artwork to the registered wall grip
        public bool BlendWallRight, BlendWalkRight, BlendCeiling;
        public double BlendWalkY; // offset from top of blend canvas, in bitmap pixels
    }

    internal sealed class WanderGeometry {
        public const double WalkPixel = 44.8 / 172, LedgePixel = 44.8 / (894.0 / 5 * .475);
        public const double WalkUnit = 3 * WalkPixel, LedgeUnit = 1.5 * LedgePixel;
        public readonly Int32Rect[] Ledges;
        public WanderGeometry(Int32Rect[] ledges) {
            if (ledges == null || ledges.Length != 129) throw new ArgumentException("Expected 129 registered ledge frames.", "ledges");
            Ledges = ledges;
        }
        public static double Clamp(double x, double lo, double hi) { return Math.Min(Math.Max(lo,hi), Math.Max(lo,x)); }
        public static double Ease(double t) { return t*t*(3-2*t); }
        public static double Lerp(double a,double b,double t) { return a+(b-a)*t; }
        public static Rect Safe(Rect area) {
            return new Rect(area.Left+2,area.Top+2,Math.Max(0,area.Width-4),Math.Max(0,area.Height-4));
        }
        public static Rect KeepVisible(Rect rect, Rect area) {
            var safe=Safe(area);
            return new Rect(Clamp(rect.X,safe.Left,safe.Right-rect.Width),Clamp(rect.Y,safe.Top,safe.Bottom-rect.Height),rect.Width,rect.Height);
        }
        public static Size WalkSize(double scale) { return new Size(328*WalkPixel*scale,314*WalkPixel*scale); }
        public Size LedgeSize(int frame,double scale) {
            var r=Ledges[frame]; return new Size(r.Width*LedgePixel*scale,r.Height*LedgePixel*scale);
        }
        public Size BlendSize(double scale) {
            var walk=WalkSize(1); var wall=LedgeSize(105,1);
            return new Size(Math.Ceiling(Math.Max(walk.Width,wall.Width)/WalkPixel)*WalkPixel*scale,
                            Math.Ceiling(Math.Max(walk.Height,wall.Height)/WalkPixel)*WalkPixel*scale);
        }
        public static WanderPose Walk(Point foot,double scale,bool right,bool inverted,int frame) {
            var size=WalkSize(scale);
            return new WanderPose { Bounds=new Rect(foot.X-size.Width/2,foot.Y-size.Height,size.Width,size.Height), Mirror=right,Inverted=inverted,WalkFrame=frame };
        }
        public WanderPose Grip(int index,Point corner,bool mirrored,double scale) {
            var r=Ledges[index]; var unit=LedgePixel*scale;
            double dx=mirrored ? 213-r.X-r.Width : r.X-213;
            return new WanderPose { Bounds=new Rect(corner.X+dx*unit,corner.Y+(r.Y-181)*unit,r.Width*unit,r.Height*unit),Mirror=mirrored,LedgeFrame=index };
        }
        public int EntryFrame(double rise,double scale) {
            double unit=LedgePixel*scale;
            if (rise >= (Ledges[0].Y+Ledges[0].Height-181)*unit) return 0;
            double best=double.MaxValue; int index=0;
            for(int i=0;i<=104;i++) {
                var r=Ledges[i]; double error=Math.Abs((r.Y+r.Height-181)*unit-rise);
                if(error<best){best=error;index=i;}
            }
            return index;
        }
    }

    // An app ledge needs an exposed top and BOTH vertical sides: the dog leaves
    // on the far side, at its original foot height. Other foreground surfaces
    // still occlude the route even if they aren't themselves climbable.
    internal sealed class WanderLedge {
        readonly WanderGeometry art;
        readonly IntPtr id;
        readonly double zoom,unit,footY,noseY,entryFootDx,entryMidDx,drop;
        readonly int heading,entryFrame;
        bool far;
        double progress,gait;
        public WanderPhase Phase { get; private set; }
        public bool Finished { get; private set; }

        static bool CanCross(Rect screen, IList<WanderSurface> rows,int i,double footY,double noseY,double u) {
            var candidate=rows[i]; var r=candidate.Bounds;
            double room=116*u;
            if(!candidate.Targetable || candidate.Id==IntPtr.Zero || r.Width<128*u || r.Height<50*u ||
               noseY<r.Top || noseY>r.Bottom || r.Top-room-24*u<screen.Top ||
               r.Left-room<screen.Left || r.Right+room>screen.Right || footY<=r.Top) return false;
            var left=new Rect(r.Left-room,r.Top-12*u,room+2*u,footY-r.Top+12*u);
            var right=new Rect(r.Right-2*u,r.Top-12*u,room+2*u,footY-r.Top+12*u);
            var roof=new Rect(r.Left-51*u,r.Top-room+5*u,r.Width+102*u,room);
            for(int j=0;j<i;j++) {
                var front=rows[j].Bounds;
                if(front.IntersectsWith(left)||front.IntersectsWith(right)||front.IntersectsWith(roof)) return false;
            }
            return true;
        }
        public static WanderLedge Contact(WanderGeometry art,Rect screen,IList<WanderSurface> windows,Rect from,double dx,
                                           double zoom,bool inverted,out bool blocked) {
            blocked=false; if(dx==0)return null;
            int direction=dx>0?1:-1; double nose=from.Left+from.Width*(direction>0?.74:.26);
            double noseY=from.Top+from.Height*(inverted?.58:.42);
            int hit=-1; double nearest=double.MaxValue;
            for(int i=0;i<windows.Count;i++) {
                var target=windows[i]; var rect=target.Bounds; if(!target.Targetable||target.Id==IntPtr.Zero||rect.IsEmpty)continue;
                double x=direction>0?rect.Left:rect.Right, gap=(x-nose)*direction;
                if(gap<0||gap>Math.Abs(dx)||gap>=nearest||noseY<rect.Top||noseY>rect.Bottom)continue;
                var point=new Point(x,noseY); bool exposed=true;
                for(int j=0;j<i;j++)if(windows[j].Bounds.Contains(point)){exposed=false;break;}
                if(exposed){hit=i;nearest=gap;}
            }
            if(hit<0)return null;
            if(!CanCross(screen,windows,hit,from.Bottom,noseY,zoom*WanderGeometry.LedgeUnit)){blocked=true;return null;}
            return new WanderLedge(art,windows[hit],from,direction,noseY,zoom);
        }
        WanderLedge(WanderGeometry art,WanderSurface window,Rect from,int direction,double nose,double scale) {
            this.art=art;id=window.Id;heading=direction;zoom=scale;unit=scale*WanderGeometry.LedgeUnit;footY=from.Bottom;noseY=nose;
            entryFootDx=-direction*.24*from.Width;
            entryFrame=art.EntryFrame(footY-window.Bounds.Top,zoom);
            var box=art.Ledges[entryFrame];
            entryMidDx=(box.X+.5*box.Width-213)*WanderGeometry.LedgePixel*scale*(-direction);
            drop=(box.Y+box.Height-181)*WanderGeometry.LedgePixel*scale;
            Phase=WanderPhase.Grip;
        }
        void Enter(WanderPhase phase){Phase=phase;progress=0;}
        public WanderPose Advance(Rect screen,IList<WanderSurface> windows,WanderPose previous,double dt) {
            int i=0;while(i<windows.Count&&windows[i].Id!=id)i++;
            if(i==windows.Count||!CanCross(screen,windows,i,footY,noseY,unit)) {
                Finished=true;
                return WanderGeometry.Walk(new Point(previous.Bounds.X+previous.Bounds.Width/2,previous.Bounds.Bottom),zoom,heading>0,false,-1);
            }
            var r=windows[i].Bounds; int side=far?-heading:heading; double wall=side==1?r.Left:r.Right;
            double start=Math.Max(r.Top,footY-drop),span=start-r.Top;
            if(Phase==WanderPhase.Grip||Phase==WanderPhase.Release) {
                bool enter=Phase==WanderPhase.Grip; progress=Math.Min(1,progress+dt/.27);
                double t=WanderGeometry.Ease(enter?progress:1-progress);
                var corner=new Point(wall+(enter?1:-1)*(entryFootDx-entryMidDx)*(1-t),WanderGeometry.Lerp(footY-drop,start,t));
                var pose=art.Grip(entryFrame,corner,side==1,zoom);
                if(progress>=1) {
                    if(!enter) { Finished=true;return WanderGeometry.Walk(new Point(wall-entryFootDx,footY),zoom,heading>0,false,-1); }
                    if(span>.01 && entryFrame==0) Enter(WanderPhase.Ascend);
                    else {Enter(WanderPhase.Crest);progress=entryFrame/104.0;}
                }
                return pose;
            }
            if(Phase==WanderPhase.Ascend||Phase==WanderPhase.Descend) {
                bool up=Phase==WanderPhase.Ascend; progress=Math.Min(1,progress+24*unit*dt/Math.Max(.001,span));
                double y=WanderGeometry.Lerp(start,r.Top,up?progress:1-progress), remaining=(y-r.Top)/unit;
                int step=(int)Math.Floor(Math.Max(0,remaining)/20*24)%24;
                int frame=remaining<1?0:105+(24-step)%24;
                if(progress>=1)Enter(up?WanderPhase.Crest:WanderPhase.Release);
                return art.Grip(frame,new Point(wall,y),side==1,zoom);
            }
            if(Phase==WanderPhase.Crest||Phase==WanderPhase.Uncrest) {
                bool up=Phase==WanderPhase.Crest;progress=Math.Min(1,progress+dt*25/104);
                double at=up?progress:Math.Max(entryFrame/104.0,1-progress);
                int frame=(int)Math.Round(104*at);
                if(up&&progress>=1)Enter(WanderPhase.Roof);
                else if(!up&&104*at<=entryFrame+.00001)Enter(span>.01 && entryFrame==0?WanderPhase.Descend:WanderPhase.Release);
                return art.Grip(frame,new Point(wall,r.Top),side==1,zoom);
            }
            double inset=23.333333*unit, distance=Math.Max(.001,r.Width-2*inset);
            double old=progress;progress=Math.Min(1,progress+24*unit*dt/distance);gait+=distance*(progress-old)/(zoom*WanderGeometry.WalkUnit);
            double footX=wall+heading*(inset+distance*progress);
            if(progress>=1){far=true;Enter(WanderPhase.Uncrest);}
            return WanderGeometry.Walk(new Point(footX,r.Top),zoom,heading>0,false,(int)(gait/11.83*24)%24);
        }
    }
}
