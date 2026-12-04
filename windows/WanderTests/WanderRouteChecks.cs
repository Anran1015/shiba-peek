using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.Serialization.Json;
using System.Windows;

namespace ShibaPeek {
    // Exercises production geometry in DIPs, with independent window snapshots.
    internal static class WanderRouteChecks {
        static readonly Rect Area = new Rect(-300,-100,1550,1000);
        static readonly WanderSurface Target = new WanderSurface{Id=new IntPtr(23),Bounds=new Rect(160,160,510,370),Targetable=true};
        static readonly List<WanderSurface> Empty = new List<WanderSurface>();
        static WanderGeometry art;
        static void Check(bool ok,string detail){if(!ok)throw new InvalidOperationException(detail);}
        static bool Near(double a,double b){return Math.Abs(a-b)<.001;}
        static List<WanderSurface> Rows(params WanderSurface[] rows){return new List<WanderSurface>(rows);}
        static WanderRoute Approach(bool right,double y,double z=1.5) {
            double wall=right?Target.Bounds.Left:Target.Bounds.Right;
            double dx=WanderGeometry.WalkSize(z).Width*.24+1;
            return new WanderRoute(art,Area,z,new Point(wall+(right?-dx:dx),y),right);
        }
        static void WalkAndSettle(double z,bool right) {
            var route=new WanderRoute(art,Area,z,new Point(350,550),right);var first=route.Pose.Bounds;
            for(int i=0;i<80;i++)route.Step(.04,Empty);
            Check(route.Phase==WanderPhase.Walk && Near(route.Pose.Bounds.Bottom,first.Bottom),"constant foot line");
            Check(right ? route.Pose.Bounds.X>first.X : route.Pose.Bounds.X<first.X,"heading");
            var rest=route.RestWindowOrigin(new Size(110*z,63*z),28);
            Check(Near(rest.Y+63*z+28,first.Bottom),"flat rest kept foot height");
        }
        static void Cross(bool right,double y) {
            var route=Approach(right,y);var rows=Rows(Target);var stages=new HashSet<WanderPhase>();
            double near=right?Target.Bounds.Left:Target.Bounds.Right,far=right?Target.Bounds.Right:Target.Bounds.Left;
            bool touched=false,crestSeen=false,opposite=false;int count=0;
            for(;count<9000;count++) {
                route.Step(.04,rows);var pose=route.Pose;stages.Add(route.Phase);
                if(route.Phase!=WanderPhase.Walk)touched=true;
                if(route.Phase==WanderPhase.Crest && pose.LedgeFrame>5) {crestSeen=true;Check(pose.Mirror==right,"near wall orientation");}
                if(route.Phase==WanderPhase.Uncrest && pose.LedgeFrame>=0) {opposite=true;Check(pose.Mirror!=right,"far wall orientation");}
                if(touched&&route.Phase==WanderPhase.Walk)break;
            }
            var r=route.Pose.Bounds;Check(count<9000&&stages.Contains(WanderPhase.Roof)&&crestSeen&&opposite,"complete crossing");
            Check(Near(r.Bottom,y)&&route.HeadingRight==right,"release at original foot line and heading");
            Check(right ? r.X+r.Width/2>far : r.X+r.Width/2<far,"far side release");
            Check(Math.Abs(r.X+r.Width/2-near)>Target.Bounds.Width,"no return to approach edge");
        }
        static void Occlusion(bool right) {
            double far=right?Target.Bounds.Right:Target.Bounds.Left;
            var obstacle=new WanderSurface {Id=new IntPtr(42),Bounds=new Rect(far-12,210,25,90),Targetable=false};
            var blocked=Approach(right,440);for(int i=0;i<12;i++)blocked.Step(.04,Rows(obstacle,Target));
            Check(blocked.Phase==WanderPhase.Walk&&blocked.HeadingRight!=right,"far wall blocked: visible dead end");
            var cover=new WanderSurface {Id=new IntPtr(45),Bounds=new Rect(Target.Bounds.X-10,Target.Bounds.Y-10,Target.Bounds.Width+20,Target.Bounds.Height+20),Targetable=false};
            var hidden=Approach(right,440);for(int i=0;i<40;i++)hidden.Step(.04,Rows(cover,Target));
            Check(hidden.Phase==WanderPhase.Walk&&hidden.HeadingRight==right,"hidden near edge was ignored");
            var outside=Approach(right,760);for(int i=0;i<45;i++)outside.Step(.04,Rows(Target));
            Check(outside.Phase==WanderPhase.Walk&&outside.HeadingRight==right&&Near(outside.Pose.Bounds.Bottom,760),"off-path target");
        }
        static void MoveDisappearAndDrag(bool right) {
            var route=Approach(right,445);double z=route.Zoom;
            for(int i=0;i<5000&&route.Phase!=WanderPhase.Crest;i++)route.Step(.04,Rows(Target));
            Check(route.Phase==WanderPhase.Crest,"climb to horizontal corner");
            var moved=new WanderSurface{Id=Target.Id,Bounds=new Rect(Target.Bounds.X+20,Target.Bounds.Y-9,Target.Bounds.Width,Target.Bounds.Height),Targetable=true};
            route.Step(.04,Rows(moved));var pose=route.Pose;
            var anchored=art.Grip(pose.LedgeFrame,new Point(right?moved.Bounds.Left:moved.Bounds.Right,moved.Bounds.Top),right,z);
            Check(Near(anchored.Bounds.X,pose.Bounds.X)&&Near(anchored.Bounds.Y,pose.Bounds.Y),"moved real corner");
            var rest=route.RestWindowOrigin(new Size(110*z,63*z),28);
            Check(Near(rest.Y+63*z+28,Area.Bottom-2),"climbing settles at work-area floor");
            double feet=route.Pose.Bounds.Bottom;route.Step(.04,Empty);
            Check(route.Phase==WanderPhase.Walk && Near(route.Pose.Bounds.Bottom,feet) && route.HeadingRight==right,"removed anchor release");
            route=Approach(right,445);for(int i=0;i<5000&&route.Phase!=WanderPhase.Ascend;i++)route.Step(.04,Rows(Target));
            int held=route.Pose.LedgeFrame;route.BeginDrag();route.MoveHeld(Area,new Point(0,200));
            Check(route.Pose.LedgeFrame==held,"held original sprite");var hand=route.Pose.Bounds;
            route.Drop(.4,.6);var dropped=route.Pose.Bounds;
            Check(Near(hand.X+hand.Width*.4,dropped.X+dropped.Width*.4)&&Near(hand.Y+hand.Height*.6,dropped.Y+dropped.Height*.6),"release retains fractional grasp");
            route.Step(.04,Empty);Check(Near(route.Pose.Bounds.Bottom,dropped.Bottom)&&route.HeadingRight==right&&!route.NeedsGround,"flat resume after drag");
        }
        static void Perimeter(double z,bool right) {
            var safe=WanderGeometry.Safe(Area);var size=WanderGeometry.WalkSize(z);
            double firstX=right?safe.Left+size.Width/2:safe.Right-size.Width/2;
            var route=new WanderRoute(art,Area,z,new Point(firstX,safe.Bottom),right);
            var seen=new HashSet<int>();bool top=false,finished=false;int enters=0;var previous=route.Phase;
            for(int i=0;i<14000;i++) {
                route.Step(.065,Empty);var p=route.Pose;var b=p.Bounds;
                Check(b.X>=safe.X-.001&&b.Right<=safe.Right+.001&&b.Y>=safe.Y-.001&&b.Bottom<=safe.Bottom+.001,"perimeter clipping");
                if(p.LedgeFrame>=105)seen.Add(p.LedgeFrame);
                if(route.Phase==WanderPhase.RimEnter&&previous!=WanderPhase.RimEnter)enters++;
                if(route.Phase==WanderPhase.Walk&&p.Inverted){top=true;Check(Near(b.Top,safe.Top),"feet against ceiling");}
                if(top&&enters==2&&route.Phase==WanderPhase.Walk&&!p.Inverted){finished=true;break;}
                previous=route.Phase;
            }
            Check(finished&&seen.Count>=20&&route.HeadingRight==right&&Near(route.Pose.Bounds.Bottom,safe.Bottom),"complete two-sided circuit");
        }
        public static void Main(string[] args) {
            using(var file=File.OpenRead(args[0])) {
                int[][] rows=(int[][])new DataContractJsonSerializer(typeof(int[][])).ReadObject(file);
                var b=new Int32Rect[rows.Length];for(int i=0;i<b.Length;i++)b[i]=new Int32Rect(rows[i][0],rows[i][1],rows[i][2],rows[i][3]);
                art=new WanderGeometry(b);
            }
            foreach(bool right in new[]{false,true}) {
                foreach(double zoom in new[]{1.25,1.5,2.5}){WalkAndSettle(zoom,right);Perimeter(zoom,right);}
                Cross(right,450);Cross(right,245);Occlusion(right);MoveDisappearAndDrag(right);
            }
            Console.WriteLine("PASS: flat travel, two-sided real-window route, exposure, loss, corner following, drag/drop, safe rest and full perimeter at all zoom endpoints.");
        }
    }
}
