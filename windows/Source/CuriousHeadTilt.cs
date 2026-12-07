using System;

namespace ShibaPeek {
    // Pointer samples are in the unmirrored 330 x 189 portrait, not in screen DIPs.
    internal sealed class CuriousHeadTilt {
        const double Segment = 5, ReversalMs = 700, RearmMs = 350;
        const double GapMs = 100, GapRadius = 22;
        static readonly double ReversalCos = Math.Cos(105 * Math.PI / 180);
        double? start, gapStart;
        bool inside, locked, outgoing;
        double lastMovement, originX, originY, axisX, axisY, tipX, tipY, tipAt, lastX, lastY;
        double paintedX, paintedY;

        public void Cancel() { start = null; Leave(); }
        public void Leave() { inside = outgoing = locked = false; gapStart = null; }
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
            inside = true; outgoing = false; gapStart = null;
            originX = lastX = paintedX = x; originY = lastY = paintedY = y; lastMovement = now;
        }
        void UpdateTip(double x, double y, double now) {
            double dx = x-originX, dy = y-originY, span = Math.Sqrt(dx*dx+dy*dy);
            axisX = dx/span; axisY = dy/span;
            tipX = x; tipY = y; tipAt = now; outgoing = true;
        }
        public void Observe(double x, double y, double now, bool onDog) {
            double dx = x-lastX, dy = y-lastY, travel = dx*dx+dy*dy;
            double px = x-paintedX, py = y-paintedY;
            bool tooFar = px*px + py*py > GapRadius*GapRadius;
            if (!onDog) {
                if (!inside) return;
                if (!gapStart.HasValue) gapStart = now;
                if (now < gapStart.Value || now-gapStart.Value > GapMs || tooFar) Leave();
                return;
            }
            if (!inside) { Baseline(x,y,now); return; }
            if (gapStart.HasValue) {
                if (now < gapStart.Value || now-gapStart.Value > GapMs || tooFar) {
                    Leave(); Baseline(x,y,now); return;
                }
                // Keep the measured on-dog strokes and vertex time, but subtract
                // all motion through transparent pixels, including the re-entry jump.
                originX += dx; originY += dy; tipX += dx; tipY += dy;
                lastX = paintedX = x; lastY = paintedY = y; gapStart = null;
                return;
            }
            paintedX = x; paintedY = y;
            if (travel < 1) return; // accumulate subpixel movement, ignore idle jitter
            double quiet = now-lastMovement;
            if (quiet < 0 || quiet > ReversalMs || (locked && quiet >= RearmMs)) {
                locked = false; Baseline(lastX,lastY,now);
            }
            paintedX = lastX = x; paintedY = lastY = y; lastMovement = now;
            if (Animating(now)) { locked = true; outgoing = false; return; }
            if (locked) return;
            if (outgoing) {
                dx = x-tipX; dy = y-tipY;
                double length = Math.Sqrt(dx*dx+dy*dy), forward = dx*axisX+dy*axisY;
                if (forward > 0) { UpdateTip(x,y,now); return; }
                if (length < Segment) return;
                if (forward <= ReversalCos*length + 1e-10 && now-tipAt <= ReversalMs) {
                    start = now; locked = true; outgoing = false; return;
                }
                originX = tipX; originY = tipY; outgoing = false;
            }
            dx=x-originX; dy=y-originY;
            if (dx*dx+dy*dy >= Segment*Segment) UpdateTip(x,y,now);
        }
    }
}
