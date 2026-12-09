using System;

namespace ShibaPeek {
    // One monotonic clock for spontaneous and hover-triggered blinks. Sleeping,
    // hidden or reduced-motion pets wake with a fresh delay, never a queued blink.
    internal sealed class AwakeBlink {
        const double DurationMs = 190;
        readonly Func<double> random;
        double? next, start, last;
        bool spontaneous;

        public AwakeBlink() : this(new Random().NextDouble) { }
        internal AwakeBlink(Func<double> random) { this.random = random; }
        public bool Active { get { return start.HasValue; } }

        public void Reset() { next = start = last = null; spontaneous = false; }

        public bool Trigger(double now) {
            // An interaction during an existing blink must not close the eyes twice.
            bool started = !start.HasValue || now < start.Value || now - start.Value >= DurationMs;
            if (started) start = now;
            next = null;
            last = now;
            spontaneous = false;
            return started;
        }

        public int Sample(double now, bool enabled, bool automatic) {
            if (!enabled || double.IsNaN(now) || double.IsInfinity(now)) { Reset(); return 0; }
            if (last.HasValue && (now < last.Value || now - last.Value > 10000)) Reset();
            last = now;
            if (!automatic) {
                next = null;
                if (spontaneous) { start = null; spontaneous = false; }
            }
            if (start.HasValue && now - start.Value >= DurationMs) { start = null; spontaneous = false; }
            if (automatic && !start.HasValue) {
                if (!next.HasValue) next = now + 3000 + 5000 * random();
                else if (now >= next.Value) { start = now; next = null; spontaneous = true; }
            }
            if (!start.HasValue) return 0;
            double t = now - start.Value;
            if (t < 20) return 0;
            if (t < 45) return 1;
            if (t < 70) return 2;
            if (t < 110) return 3;
            return t < 150 ? 4 : 5;
        }
    }
}
