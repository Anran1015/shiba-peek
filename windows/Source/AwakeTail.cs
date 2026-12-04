using System;

namespace ShibaPeek {
    // Frame ranges are neutral-ended bursts from the registered reclining atlas.
    internal sealed class AwakeTail {
        static readonly int[] First = { 0, 45, 102 };
        static readonly int[] Last = { 40, 98, 144 };
        readonly Random random = new Random();
        double? start, last;
        int choice;
        double rate;

        public int Sample(double milliseconds, bool enabled) {
            double now = milliseconds / 1000;
            if (!enabled || double.IsNaN(now) || double.IsInfinity(now)) { start = last = null; return 0; }
            if (last.HasValue && (now < last.Value || now - last.Value > 2)) start = null;
            last = now;
            if (start.HasValue) {
                if (now < start.Value) return 0;
                int frame = First[choice] + (int)((now - start.Value) * rate);
                if (frame <= Last[choice]) return frame;
            }
            start = now + 3 + random.NextDouble() * 6;
            choice = random.Next(3);
            rate = 29 + random.NextDouble() * 10;
            return 0;
        }
    }
}
