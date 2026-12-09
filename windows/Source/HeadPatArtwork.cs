using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace ShibaPeek {
    // Coordinates follow the Mac head-pat canvas. The host mirrors the whole dog;
    // only the mitten is counter-mirrored here, about the moving contact point.
    internal sealed class HeadPatArtwork {
        static readonly Rect Canvas = new Rect(0, 0, 378, 253);
        static readonly Rect Body = new Rect(24, 0, 330, 189);
        static readonly Rect Expression = new Rect(8, 0, 176, 154);
        static readonly Rect Shake = new Rect(10, 0, 170, 152);
        static readonly Rect Tail = new Rect(212, 10, 118, 110);
        static readonly Rect Mitten = new Rect(0, 0, 80, 60);
        static readonly Lazy<Motion> Clock = new Lazy<Motion>(ReadMotion);
        readonly Lazy<bool> available;
        readonly Art art;
        readonly string coat;
        BitmapSource full, underlay, mitten;
        Sheet expressions, shakes, tails;
        Motion clock;
        Geometry bodyWithoutTail;
        // Frozen drawings share bitmaps/crops. Repeated display ticks and subsequent
        // pats reuse the same drawing, including the single reduced-motion pose.
        readonly Dictionary<int, DrawingImage> frames = new Dictionary<int, DrawingImage>();

        public HeadPatArtwork(Art art, string coat) {
            this.art = art;
            this.coat = coat;
            available = new Lazy<bool>(Load);
        }

        public double Duration(bool reducedMotion) {
            return available.Value ? (reducedMotion ? clock.reducedDuration : clock.duration) : 0;
        }

        int Index(double elapsed, bool reducedMotion) {
            if (!(elapsed >= 0 && elapsed < Duration(reducedMotion))) return -1;
            return reducedMotion ? clock.steps.Length : Math.Min(clock.steps.Length - 1, (int)(elapsed * clock.fps));
        }

        Step At(int index) { return index == clock.steps.Length ? clock.reduced : clock.steps[index]; }

        public bool HandIsVisible(double elapsed, bool reducedMotion) {
            int index = Index(elapsed, reducedMotion);
            return index >= 0 && At(index).opacity > 0.01;
        }

        public ImageSource Frame(double elapsed, bool reducedMotion, bool showHand, bool mirrored) {
            if (!available.Value) return null;
            int index = Index(elapsed, reducedMotion);
            var pose = index >= 0 ? At(index) : null;
            bool hand = pose != null && showHand && pose.opacity > 0;
            int key = (index + 1) * 3 + (hand ? (mirrored ? 2 : 1) : 0);
            DrawingImage result;
            if (frames.TryGetValue(key, out result)) return result;
            var drawing = new DrawingGroup { ClipGeometry = new RectangleGeometry(Canvas) };
            using (var context = drawing.Open()) {
                // A transparent canvas registers the same bounds even with no visible hand.
                context.DrawRectangle(Brushes.Transparent, null, Canvas);
                context.PushTransform(new TranslateTransform(0, 64));
                if (pose == null) context.DrawImage(full, Body);
                else Draw(context, pose, hand, mirrored);
                context.Pop();
            }
            result = new DrawingImage(drawing);
            result.Freeze();
            frames.Add(key, result);
            return result;
        }

        void Draw(DrawingContext context, Step pose, bool hand, bool mirrored) {
            if (pose.tail > 0) context.PushClip(bodyWithoutTail);
            context.DrawImage(underlay, Body);
            if (pose.tail > 0) {
                context.Pop();
                context.DrawImage(tails.Cell(pose.tail), Tail);
            }
            if (pose.shake >= 0) context.DrawImage(shakes.Cell(pose.shake), Shake);
            else {
                context.PushTransform(new MatrixTransform(pose.HeadMatrix));
                context.DrawImage(expressions.Cell(pose.expression), Expression);
                context.Pop();
            }
            if (!hand) return;
            var transform = pose.HandMatrix;
            if (mirrored) {
                double contactX = pose.HeadMatrix.Transform(new Point(108, 40)).X;
                transform.Append(new Matrix(-1, 0, 0, 1, 2 * contactX, 0));
            }
            context.PushOpacity(pose.opacity);
            context.PushTransform(new MatrixTransform(transform));
            context.DrawImage(mitten, Mitten);
            context.Pop();
            context.Pop();
        }

        bool Load() {
            try {
                clock = Clock.Value;
                expressions = new Sheet(art, coat, "expression", 6, Expression);
                shakes = new Sheet(art, coat, "shake", 7, Shake);
                tails = new Sheet(art, coat, "tail", 9, Tail);
                foreach (var pose in clock.steps) CheckPose(pose);
                CheckPose(clock.reduced);
                full = art.Image("full");
                underlay = art.Image("curious-underlay");
                mitten = art.LoadAsset("head-pat-mitten");
                bodyWithoutTail = new CombinedGeometry(GeometryCombineMode.Exclude,
                    new RectangleGeometry(Body), new RectangleGeometry(Tail));
                bodyWithoutTail.Freeze();
                return true;
            } catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException || ex is InvalidDataException ||
                    ex is SerializationException || ex is FormatException || ex is NotSupportedException ||
                    ex is ArgumentException || ex is Win32Exception || ex is COMException) {
                // A partial install can still display and interact with the ordinary pet.
                Trace.TraceWarning("Head-pat artwork unavailable for {0}: {1}", coat, ex.Message);
                return false;
            }
        }

        void CheckPose(Step pose) {
            if (pose == null || !ValidMatrix(pose.head) || !ValidMatrix(pose.hand) ||
                !(pose.opacity >= 0 && pose.opacity <= 1) || pose.expression < 0 || pose.expression >= expressions.Count ||
                pose.shake < -1 || pose.shake >= shakes.Count || pose.tail < 0 || pose.tail >= tails.Count)
                throw new InvalidDataException("Invalid head-pat pose.");
        }

        static bool ValidMatrix(double[] value) {
            if (value == null || value.Length != 6) return false;
            foreach (double component in value) if (double.IsNaN(component) || double.IsInfinity(component)) return false;
            return true;
        }

        static Motion ReadMotion() {
            var path = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "Heads", "head-pat-motion.json");
            using (Stream stream = File.Exists(path + ".lzms")
                ? (Stream)new MemoryStream(PackedArtwork.Expand(File.ReadAllBytes(path + ".lzms")), false)
                : File.OpenRead(path)) {
                var result = (Motion)new DataContractJsonSerializer(typeof(Motion)).ReadObject(stream);
                if (result == null || result.steps == null || result.steps.Length == 0 || result.reduced == null ||
                    !(result.fps > 0 && result.fps < double.PositiveInfinity) ||
                    !(result.duration > 0 && result.duration < double.PositiveInfinity) ||
                    !(result.reducedDuration > 0 && result.reducedDuration < double.PositiveInfinity))
                    throw new InvalidDataException("Invalid head-pat clock.");
                return result;
            }
        }

        sealed class Sheet {
            readonly Art art;
            readonly string name;
            readonly int columns, rows;
            public int Count { get { return columns * rows; } }
            public Sheet(Art art, string coat, string kind, int columns, Rect cell) {
                this.art = art;
                this.columns = columns;
                name = "head-pat-" + coat + "-" + kind;
                var image = art.LoadAsset(name);
                int height = (int)cell.Height;
                if (image.PixelWidth != columns * (int)cell.Width || image.PixelHeight < height || image.PixelHeight % height != 0)
                    throw new InvalidDataException("Invalid head-pat atlas: " + name);
                rows = image.PixelHeight / height;
            }
            public BitmapSource Cell(int index) { return art.CropTile(name, index % columns, index / columns, columns, rows); }
        }

        [DataContract] sealed class Motion {
            [DataMember(IsRequired=true)] public Step[] steps { get; set; }
            [DataMember(IsRequired=true)] public Step reduced { get; set; }
            [DataMember(IsRequired=true)] public double fps { get; set; }
            [DataMember(IsRequired=true)] public double duration { get; set; }
            [DataMember(IsRequired=true)] public double reducedDuration { get; set; }
        }
        [DataContract] sealed class Step {
            [DataMember(IsRequired=true)] public int expression { get; set; }
            [DataMember(IsRequired=true)] public int shake { get; set; }
            [DataMember(IsRequired=true)] public int tail { get; set; }
            [DataMember(IsRequired=true)] public double[] head { get; set; }
            [DataMember(IsRequired=true)] public double[] hand { get; set; }
            [DataMember(IsRequired=true)] public double opacity { get; set; }
            public Matrix HeadMatrix { get { return MatrixFrom(head); } }
            public Matrix HandMatrix { get { return MatrixFrom(hand); } }
            static Matrix MatrixFrom(double[] v) { return new Matrix(v[0], v[1], v[2], v[3], v[4], v[5]); }
        }
    }
}
