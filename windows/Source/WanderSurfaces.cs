using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;

namespace ShibaPeek
{
    // All public-facing coordinates are desktop DIPs in the same space as the pet's Window.Left/Top.
    internal static class WanderSurfaces
    {
        const uint NearestMonitor = 2;
        const uint NextWindow = 2;
        const uint OwnerWindow = 4;
        const uint Child = 0x40000000, Caption = 0x00c00000, SizingFrame = 0x00040000;
        const uint ToolWindow = 0x80, NoActivate = 0x08000000, AppWindow = 0x00040000;
        const uint Layered = 0x00080000, Transparent = 0x20, Alpha = 2;
        const int ExtendedFrameBounds = 9, Cloaked = 14;
        static readonly IntPtr PerMonitorAware = new IntPtr(-3);
        static readonly uint PetProcess = GetCurrentProcessId();

        [StructLayout(LayoutKind.Sequential)] struct NativePoint { public int X, Y; }
        [StructLayout(LayoutKind.Sequential)] struct NativeRect
        {
            public int Left, Top, Right, Bottom;
            public bool HasArea { get { return Right > Left && Bottom > Top; } }
        }
        [StructLayout(LayoutKind.Sequential)] struct MonitorInfo
        {
            public int Size;
            public NativeRect Screen, Work;
            public uint Flags;
        }

        [DllImport("user32.dll")] static extern IntPtr GetTopWindow(IntPtr parent);
        [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr hwnd, uint command);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
        [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hwnd);
        [DllImport("user32.dll")] static extern bool IsZoomed(IntPtr hwnd);
        [DllImport("user32.dll")] static extern IntPtr GetShellWindow();
        [DllImport("user32.dll")] static extern IntPtr GetDesktopWindow();
        [DllImport("kernel32.dll")] static extern uint GetCurrentProcessId();
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
        [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] static extern uint WindowStyle(IntPtr hwnd, int index);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr hwnd, StringBuilder name, int capacity);
        [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd, out NativeRect bounds);
        [DllImport("user32.dll")] static extern bool GetLayeredWindowAttributes(IntPtr hwnd, out uint key, out byte opacity, out uint flags);
        [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
        [DllImport("user32.dll")] static extern uint GetDpiForSystem();
        [DllImport("dwmapi.dll", EntryPoint = "DwmGetWindowAttribute")] static extern int ReadCloaking(IntPtr hwnd, int attribute, out uint value, int size);
        [DllImport("dwmapi.dll", EntryPoint = "DwmGetWindowAttribute")] static extern int ReadExtendedFrame(IntPtr hwnd, int attribute, out NativeRect value, int size);
        [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint fallback);
        [DllImport("user32.dll")] static extern IntPtr MonitorFromPoint(NativePoint point, uint fallback);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);

        internal static Rect WorkArea(Window owner)
        {
            var hwnd = owner == null ? IntPtr.Zero : new WindowInteropHelper(owner).Handle;
            if (hwnd != IntPtr.Zero) return AreaOf(owner, MonitorFromWindow(hwnd, NearestMonitor));
            if (owner != null && IsFinite(owner.Left) && IsFinite(owner.Top))
                return WorkAreaAt(owner, new Point(owner.Left, owner.Top));
            return SystemParameters.WorkArea;
        }

        internal static Rect WorkAreaAt(Window owner, Point desktopPoint)
        {
            if (!IsFinite(desktopPoint.X) || !IsFinite(desktopPoint.Y)) return SystemParameters.WorkArea;
            var dpi = ScaleOf(owner);
            var point = new NativePoint { X = Pixel(desktopPoint.X * dpi.DpiScaleX), Y = Pixel(desktopPoint.Y * dpi.DpiScaleY) };
            return AreaOf(owner, MonitorFromPoint(point, NearestMonitor));
        }

        static bool IsFinite(double n) { return !double.IsNaN(n) && !double.IsInfinity(n); }
        static int Pixel(double n) { return (int)Math.Max(int.MinValue, Math.Min(int.MaxValue, Math.Floor(n))); }
        static DpiScale ScaleOf(Window owner)
        {
            // A disconnected visual can still have its initial 96-DPI value before the HWND is created.
            if (owner != null && PresentationSource.FromVisual(owner) != null) return VisualTreeHelper.GetDpi(owner);
            var scale = GetDpiForSystem() / 96.0;
            return new DpiScale(scale, scale);
        }

        static Rect AreaOf(Window owner, IntPtr monitor)
        {
            var info = new MonitorInfo { Size = Marshal.SizeOf(typeof(MonitorInfo)) };
            if (monitor == IntPtr.Zero || !GetMonitorInfo(monitor, ref info) || !info.Work.HasArea) return SystemParameters.WorkArea;
            var work = info.Work;
            var dpi = ScaleOf(owner);
            return ToDips(work.Left, work.Top, work.Right, work.Bottom, dpi);
        }

        static Rect ToDips(double left, double top, double right, double bottom, DpiScale dpi)
        {
            return new Rect(left / dpi.DpiScaleX, top / dpi.DpiScaleY,
                (right - left) / dpi.DpiScaleX, (bottom - top) / dpi.DpiScaleY);
        }

        internal static List<WanderSurface> Read(Window owner, Rect workArea)
        {
            var result = new List<WanderSurface>();
            if (workArea.IsEmpty || workArea.Width <= 0 || workArea.Height <= 0) return result;
            var dpi = ScaleOf(owner);
            var seen = new HashSet<IntPtr>();
            var className = new StringBuilder(256);
            var desktop = GetDesktopWindow();
            var shell = GetShellWindow();
            // GW_HWNDNEXT explicitly descends Z order. Cache the successor before sampling since windows can close.
            var hwnd = GetTopWindow(IntPtr.Zero);
            while (hwnd != IntPtr.Zero && seen.Count < 4096 && seen.Add(hwnd))
            {
                var next = GetWindow(hwnd, NextWindow);
                if (hwnd != desktop && hwnd != shell && IsWindowVisible(hwnd) && !IsIconic(hwnd))
                {
                    WanderSurface surface;
                    if (TryRead(hwnd, dpi, workArea, className, out surface)) result.Add(surface);
                }
                hwnd = next;
            }
            return result;
        }

        static bool TryRead(IntPtr hwnd, DpiScale dpi, Rect area, StringBuilder className, out WanderSurface surface)
        {
            surface = default(WanderSurface);
            uint pid, cloaked;
            if (GetWindowThreadProcessId(hwnd, out pid) == 0 || pid == PetProcess) return false;
            var style = WindowStyle(hwnd, -16);
            if ((style & Child) != 0 || (ReadCloaking(hwnd, Cloaked, out cloaked, sizeof(uint)) == 0 && cloaked != 0)) return false;
            className.Clear();
            if (GetClassName(hwnd, className, className.Capacity) == 0) return false;
            switch (className.ToString())
            {
                case "Progman": case "WorkerW": case "Shell_TrayWnd": case "Shell_SecondaryTrayWnd": return false;
            }
            var extended = WindowStyle(hwnd, -20);
            uint key, flags; byte opacity;
            if ((extended & Layered) != 0 && GetLayeredWindowAttributes(hwnd, out key, out opacity, out flags) &&
                (flags & Alpha) != 0 && opacity < 21) return false;
            Rect bounds;
            if (!VisibleBounds(hwnd, dpi, out bounds) || bounds.Left >= area.Right || bounds.Right <= area.Left ||
                bounds.Top >= area.Bottom || bounds.Bottom <= area.Top) return false;
            bool coversArea = bounds.Left <= area.Left + 1 && bounds.Top <= area.Top + 1 &&
                bounds.Right >= area.Right - 1 && bounds.Bottom >= area.Bottom - 1;
            bool regular = GetWindow(hwnd, OwnerWindow) == IntPtr.Zero && (extended & (ToolWindow | NoActivate | Transparent)) == 0 &&
                ((style & Caption) == Caption || (style & SizingFrame) != 0 || (extended & AppWindow) != 0);
            surface = new WanderSurface { Id = hwnd, Bounds = bounds, Targetable = regular && !coversArea && !IsZoomed(hwnd) };
            return true;
        }

        static bool VisibleBounds(IntPtr hwnd, DpiScale dpi, out Rect bounds)
        {
            bounds = Rect.Empty;
            NativeRect outer;
            if (!GetWindowRect(hwnd, out outer) || !outer.HasArea) return false;
            bounds = ToDips(outer.Left, outer.Top, outer.Right, outer.Bottom, dpi);
            NativeRect visible;
            if (ReadExtendedFrame(hwnd, ExtendedFrameBounds, out visible, Marshal.SizeOf(typeof(NativeRect))) != 0 || !visible.HasArea) return true;

            // DWM supplies physical pixels. GetWindowRect can be virtualized for our system-DPI-aware process.
            // Map the visible frame's insets back into the caller's coordinate space around THIS window's origin.
            var previous = SetThreadDpiAwarenessContext(PerMonitorAware);
            if (previous == IntPtr.Zero) return true;
            NativeRect physical;
            try { if (!GetWindowRect(hwnd, out physical) || !physical.HasArea) return true; }
            finally { SetThreadDpiAwarenessContext(previous); }
            if (visible.Left < physical.Left || visible.Top < physical.Top || visible.Right > physical.Right || visible.Bottom > physical.Bottom)
                return true; // The window can move between native reads. Retry with the next sample.
            double xRatio = (double)(outer.Right - outer.Left) / (physical.Right - physical.Left);
            double yRatio = (double)(outer.Bottom - outer.Top) / (physical.Bottom - physical.Top);
            bounds = ToDips(outer.Left + (visible.Left - physical.Left) * xRatio, outer.Top + (visible.Top - physical.Top) * yRatio,
                outer.Right - (physical.Right - visible.Right) * xRatio, outer.Bottom - (physical.Bottom - visible.Bottom) * yRatio, dpi);
            return true;
        }
    }
}
