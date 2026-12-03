using System;

namespace ShibaPeek {
    internal sealed class Nap {
        const double IdleDelay = 180000;
        double lastTouch, lastFrame, progress;
        bool requested;
        public int Frame { get; private set; }
        public bool Asleep { get { return requested || Frame > 0; } }

        public void Wake(double now) {
            requested = false;
            lastTouch = now;
        }

        public void Start(double now) {
            requested = true;
            lastTouch = now;
            lastFrame = now;
            progress = Math.Max(progress, 1.0 / 8);
            Frame = Math.Max(Frame, 1);
        }

        public void Advance(double now, bool parked, bool busy, bool animate) {
            double elapsed = Math.Max(0, Math.Min(80, now - lastFrame));
            lastFrame = now;
            if (!parked) {
                Wake(now);
                progress = 0;
                Frame = 0;
                return;
            }
            if (busy) lastTouch = now;
            bool sleeping = requested || now - lastTouch >= IdleDelay;
            if (!animate) progress = sleeping ? 1 : 0;
            else if (sleeping) progress = Math.Min(1, progress + elapsed / 790);
            else progress = Math.Max(0, progress - elapsed / 300);
            Frame = (int)Math.Round(progress * 8);
        }
    }
}
