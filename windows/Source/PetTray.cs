using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using Forms = System.Windows.Forms;

namespace ShibaPeek {
    internal sealed class PetTray : IDisposable {
        readonly Forms.NotifyIcon tray = new Forms.NotifyIcon();
        Icon icon;
        string lastMark;

        internal PetTray(Action open) {
            tray.MouseUp += (s,e) => {
                if (e.Button == Forms.MouseButtons.Left || e.Button == Forms.MouseButtons.Right) open();
            };
            Update("", PetLanguage.Text("Shiba Peek desktop pet", "柴犬桌宠"));
            tray.Visible = true;
        }

        internal void Update(string mark, string label) {
            tray.Text = label;
            if (mark == lastMark) return;
            lastMark = mark;
            var next = MakeIcon(mark);
            var previous = icon;
            tray.Icon = icon = next;
            if (previous != null) previous.Dispose();
        }

        [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr handle);
        static Icon MakeIcon(string mark) {
            using (var bitmap = new Bitmap(32,32)) {
                using (var g = Graphics.FromImage(bitmap)) {
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    using (var fill = new SolidBrush(Color.FromArgb(94,71,58)))
                    using (var edge = new Pen(Color.White,1.7f)) {
                        foreach (var r in new[] { new RectangleF(4,8,6,8), new RectangleF(10,3,6,8),
                            new RectangleF(18,3,6,8), new RectangleF(24,9,6,8), new RectangleF(7,14,18,16) }) {
                            g.FillEllipse(fill,r);g.DrawEllipse(edge,r);
                        }
                    }
                    if (mark.Length != 0) {
                        string text = mark == "···" ? "…" : mark == "99+" ? "+" : mark;
                        g.FillEllipse(mark == "✓" ? Brushes.ForestGreen : Brushes.SaddleBrown,13,13,19,19);
                        using (var font = new Font("Segoe UI",text.Length>1?10:14,FontStyle.Bold,GraphicsUnit.Pixel))
                        using (var layout = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center })
                            g.DrawString(text,font,Brushes.White,new RectangleF(12,12,21,20),layout);
                    }
                }
                var handle = bitmap.GetHicon();
                try { using (var borrowed = Icon.FromHandle(handle)) return (Icon)borrowed.Clone(); }
                finally { DestroyIcon(handle); }
            }
        }
        public void Dispose() {
            tray.Visible=false;tray.Dispose();if(icon!=null)icon.Dispose();
        }
    }
}
