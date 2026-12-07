using System;

namespace ShibaPeek {
    // Pointer samples are in the unmirrored 330 x 189 portrait, not in screen DIPs.
    internal sealed class CuriousHeadTilt {
        const double Segment = 8, ReversalMs = 550, RearmMs = 750;
        static readonly double ReversalCos = Math.Cos(115 * Math.PI / 180);
        double? start;
        bool inside, locked, outgoing;
        double lastMovement, originX, originY, axisX, axisY, tipX, tipY, tipAt, lastX, lastY;

        public void Cancel() { start = null; inside = locked = outgoing = false; }
        public bool Animating(double now) { return start.HasValue && now >= start.Value && now-start.Value < 2830; }
        public double Angle(double now) {
            if (!Animating(now)) return 0;
            double elapsed = now-start.Value;
            if (elapsed < 480) return 14 * Ease(elapsed/480);
            if (elapsed < 2480) return 14;
            return 14 * (1-Ease((elapsed-2480)/350));
        }
        static double Ease(double t) { return t*t*(3-2*t); }
        void Baseline(double x, double y, double now) {
            inside = true; outgoing = false;
            originX = lastX = x; originY = lastY = y; lastMovement = now;
        }
        public void Observe(double x, double y, double now, bool onDog) {
            if (!onDog) { inside = outgoing = locked = false; return; }
            if (!inside) { Baseline(x,y,now); return; }
            double dx = x-lastX, dy = y-lastY;
            // Ignore subpixel jitter; small moves accumulate until a full pixel is crossed.
            if (dx*dx+dy*dy < 1) return;
            double gap = now-lastMovement;
            if (gap < 0 || gap > ReversalMs) {
                if (gap < 0 || gap >= RearmMs) locked = false;
                Baseline(lastX,lastY,now);
            }
            lastX = x; lastY = y; lastMovement = now;
            if (locked || Animating(now)) {
                // Never carry pointer travel measured during a previous response into the next gesture.
                originX=x; originY=y; outgoing=false; return;
            }
            if (outgoing) {
                dx = x-tipX; dy = y-tipY;
                double length = Math.Sqrt(dx*dx+dy*dy), forward = dx*axisX+dy*axisY;
                if (forward > 0) { tipX=x; tipY=y; tipAt=now; return; }
                if (length < Segment) return;
                if (forward <= ReversalCos*length && now-tipAt <= ReversalMs) {
                    start = now;
                    locked = true; outgoing = false; return;
                }
                // A turn through a shallower angle begins a new straight segment.
                originX=tipX; originY=tipY; outgoing=false;
            }
            dx=x-originX; dy=y-originY;
            double span=Math.Sqrt(dx*dx+dy*dy);
            if (span >= Segment) {axisX=dx/span; axisY=dy/span; tipX=x; tipY=y; tipAt=now; outgoing=true;}
        }
    }
}
