using System;
using System.Windows;
using System.Windows.Input;

namespace ShibaPeek {
    // One opening per visit to the painted pixels. Interrupting a dwell never
    // spends it; dismissing a card with the pointer still there does.
    internal sealed class DockedTaskHover {
        double? entered;
        bool used;

        public bool Sample(double now, bool eligible, bool onDog, bool open) {
            if (!eligible || !onDog || open) {
                entered = null;
                if (open) used = true;
                else if (eligible && !onDog) used = false;
                return false;
            }
            if (used) return false;
            if (!entered.HasValue || now < entered.Value) entered = now;
            if (now-entered.Value < 350) return false;
            used = true;
            entered = null;
            return true;
        }
        public void Interrupt() { entered = null; }
        public void RearmAfterClose(bool stillOnDog) { entered = null; used = stillOnDog; }
    }

    internal sealed partial class PetWindow {
        readonly DockedTaskHover dockedTaskHover = new DockedTaskHover();
        bool dockedPreview;

        bool OnVisibleDockPixels(bool requireTopmost = true) {
            if (!(dog.Width>0 && dog.Height>0) || (requireTopmost && (!dog.IsMouseOver || bubble.IsMouseOver))) return false;
            var local = Mouse.GetPosition(this);
            if (local.X<0 || local.Y<0 || local.X>=ActualWidth || local.Y>=ActualHeight) return false;
            var sprite = art.Image(Pose);
            var p = Mouse.GetPosition(dog); // WPF already inverted the left-edge mirror.
            return ContainsPixel(sprite,p.X*sprite.PixelWidth/dog.Width,p.Y*sprite.PixelHeight/dog.Height,curiousPixel);
        }
        void TrackDockedTasks(double now) {
            bool eligible = taskStatusEnabled && !desktop && !RoamingActive && !GameOpen && !held &&
                            !releaseStar.IsMouseOver && !manuallyHidden && IsVisible && WindowState!=WindowState.Minimized && !ContextMenu.IsOpen &&
                            Mouse.LeftButton==MouseButtonState.Released && Mouse.RightButton==MouseButtonState.Released;
            if (dockedTaskHover.Sample(now,eligible,eligible && OnVisibleDockPixels(),card!=null)) ShowTaskCard(true);
        }
    }
}
