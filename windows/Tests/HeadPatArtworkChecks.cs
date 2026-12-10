using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Reflection;
using System.Security.Cryptography;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

// Runs on the STA smoke runner against the actual installed atlas loader and WPF renderer.
internal static class HeadPatArtworkChecks {
    const int Width = 378, Height = 253;
    static void Check(bool ok, string detail) { if (!ok) throw new InvalidOperationException("Head pat: " + detail); }

    static byte[] Render(ImageSource image, bool mirror = false, bool fullPortrait = false) {
        var visual = new DrawingVisual();
        RenderOptions.SetBitmapScalingMode(visual, BitmapScalingMode.HighQuality);
        using (var context = visual.RenderOpen()) {
            if (mirror) context.PushTransform(new MatrixTransform(-1, 0, 0, 1, Width, 0));
            context.DrawImage(image, fullPortrait ? new Rect(24, 64, 330, 189) : new Rect(0, 0, Width, Height));
            if (mirror) context.Pop();
        }
        var bitmap = new RenderTargetBitmap(Width, Height, 96, 96, PixelFormats.Pbgra32);
        bitmap.Render(visual);
        var pixels = new byte[Width * Height * 4];
        bitmap.CopyPixels(pixels, Width * 4, 0);
        return pixels;
    }

    static bool EqualPatch(byte[] a, byte[] b, Int32Rect region) {
        for (int y = region.Y; y < region.Y + region.Height; y++) {
            int start = (y * Width + region.X) * 4;
            for (int i = start; i < start + region.Width * 4; i++) if (a[i] != b[i]) return false;
        }
        return true;
    }

    public static void Verify(Assembly app) {
        var type = app.GetType("ShibaPeek.HeadPatArtwork", true);
        var artType = app.GetType("ShibaPeek.Art", true);
        var hashes = new HashSet<string>();
        var head = new Int32Rect(0, 0, 188, 221);
        var tail = new Int32Rect(212, 74, 118, 110);
        foreach (var color in new[] { "black", "golden", "sesame", "white" }) {
            var baseArt = Activator.CreateInstance(artType, new object[] { color });
            var renderer = Activator.CreateInstance(type, new[] { baseArt, color });
            var frame = (Func<double, bool, bool, bool, ImageSource>)Delegate.CreateDelegate(
                typeof(Func<double, bool, bool, bool, ImageSource>), renderer, type.GetMethod("Frame"));
            var seen = (Func<double, bool, bool>)Delegate.CreateDelegate(typeof(Func<double, bool, bool>), renderer, type.GetMethod("HandIsVisible"));
            var duration = (Func<bool, double>)Delegate.CreateDelegate(typeof(Func<bool, double>), renderer, type.GetMethod("Duration"));
            Check(Math.Abs(duration(false) - 2.1783333333333337) < 0.000001 && Math.Abs(duration(true) - .835) < 0.000001, color + " clock");
            var outside = (DrawingImage)frame(duration(false), false, true, false);
            Check(outside.IsFrozen && outside.Drawing.Bounds == new Rect(0, 0, Width, Height), color + " padded registration");
            var expected = (ImageSource)artType.GetMethod("Image").Invoke(baseArt, new object[] { "full" });
            var rest = Render(outside);
            Check(rest.SequenceEqual(Render(expected, false, true)), color + " return to original portrait at endpoint");
            Check(Object.ReferenceEquals(outside, frame(-1, false, false, true)), "before-start fallback");
            Check(!seen(0, false) && seen(.234, false) && !seen(1.2, false) && !seen(duration(false), false), "cursor follows mitten opacity");
            var held = frame(.2, true, true, false);
            Check(Object.ReferenceEquals(held, frame(.75, true, true, false)) && !Object.ReferenceEquals(held, frame(.835, true, true, false)), "single held reduced pose");
            var toward = Render(frame(.234, false, true, false));
            using (var sha = SHA256.Create()) hashes.Add(Convert.ToBase64String(sha.ComputeHash(toward)));
            var still = Render(frame(1.61, false, true, false));
            var shaking = Render(frame(1.134, false, true, false));
            var flick1 = Render(frame(1.741, false, true, false));
            var flick2 = Render(frame(1.956, false, true, false));
            Check(!EqualPatch(shaking, still, head) && EqualPatch(shaking, still, tail), color + " head shake precedes tail");
            Check(EqualPatch(flick1, still, head) && EqualPatch(flick2, still, head) && !EqualPatch(flick1, still, tail) &&
                  !EqualPatch(flick2, still, tail) && !EqualPatch(flick1, flick2, tail), color + " two independent tail flicks");
            // Above the hat the approaching mitten is unobscured. Its on-screen
            // shape translates by 378 - 2 * 108 = 162 px when the dog is mirrored.
            var left = Render(frame(.067, false, true, false));
            var right = Render(frame(.067, false, true, true), true);
            var noHand = Render(frame(.067, false, false, false));
            int ink = 0, differences = 0, hiddenInk = 0;
            for (int y = 0; y < 62; y++) for (int x = 74; x < 184; x++) {
                int p = (y * Width + x) * 4 + 3;
                bool l = left[p] > 127, r = right[p + 162 * 4] > 127;
                if (l) ink++;
                if (l != r) differences++;
                if (noHand[p] > 127) hiddenInk++;
            }
            Check(ink > 500 && differences < ink / 100 + 2 && hiddenInk == 0, color + " right-handed contact on both sides");
            var cached = frame(.234, false, true, false);
            var timer = Stopwatch.StartNew();
            for (int i = 0; i < 1000; i++) Check(Object.ReferenceEquals(frame(.234, false, true, false), cached), "reuse drawing on repeated tick");
            Console.WriteLine("Head pat " + color + ": 1,000 cached ticks " + timer.Elapsed.TotalMilliseconds.ToString("0.0") + " ms.");
        }
        Check(hashes.Count == 4, "four distinct coats");
        var art = Activator.CreateInstance(artType, new object[] { "black" });
        var missing = Activator.CreateInstance(type, new[] { art, "missing-test-coat" });
        Check((double)type.GetMethod("Duration").Invoke(missing, new object[] { false }) == 0 &&
              type.GetMethod("Frame").Invoke(missing, new object[] { .2, false, true, false }) == null, "missing asset disables gesture safely");
        Console.WriteLine("PASS: head pat WPF pixels, both orientations, four coats, reduced motion and resting registration.");
    }
}
