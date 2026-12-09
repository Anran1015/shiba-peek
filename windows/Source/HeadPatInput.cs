using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;

namespace ShibaPeek {
    internal sealed partial class PetWindow {
        readonly Image headPatVisual = new Image { IsHitTestVisible = false, Stretch = Stretch.Fill,
            Visibility = Visibility.Collapsed };
        readonly DispatcherTimer singleHeadTap = new DispatcherTimer(DispatcherPriority.Background);
        // A native Button provides Tab, Space/Enter and UI Automation Invoke. Pointer input stays on the portrait.
        readonly Button headPatAction = new Button { IsHitTestVisible=false, Opacity=0, Visibility=Visibility.Collapsed,
            Padding=new Thickness(4,1,4,1), MaxWidth=160 };
        Art headPatOwner;
        HeadPatArtwork headPatArt;
        bool headPressed, secondHeadPress, showPatHand, patReduced, patUsesPointer;
        double? headPatStartedAt;

        bool CanPatHead { get { return desktop && !RoamingActive && !GameOpen && !manuallyHidden && IsVisible &&
            !closed && WindowState != WindowState.Minimized && !(held && dragged) && !nap.Asleep && !nap.Sleeping && !ContextMenu.IsOpen; } }

        void SetUpHeadPat() {
            var layer = new Canvas { IsHitTestVisible = false };
            RenderOptions.SetBitmapScalingMode(headPatVisual,BitmapScalingMode.HighQuality);
            layer.Children.Add(headPatVisual);
            dog.Children.Add(layer);
            AutomationProperties.SetAutomationId(headPatAction,"PatHead");
            UpdateHeadPatActionLabel();
            headPatAction.Click += (s,e) => { CancelHeadInput(); StartHeadPat(false); };
            headPatAction.IsKeyboardFocusedChanged += (s,e) => headPatAction.Opacity=headPatAction.IsKeyboardFocused ? 1 : 0;
            scene.Children.Add(headPatAction);
            dog.MouseLeave += (s,e) => { if (showPatHand) RenderDog(); };
            singleHeadTap.Tick += (s,e) => FinishSingleHeadTap();
        }
        void UpdateHeadPatActionLabel() {
            string title=PetLanguage.Text("Pat Shiba’s head","拍拍脑袋");
            headPatAction.Content=title;
            AutomationProperties.SetName(headPatAction,title);
            AutomationProperties.SetHelpText(headPatAction,PetLanguage.Text("Press Enter or Space to pat Shiba’s head.","按回车或空格轻拍柴犬的脑袋。"));
        }
        void FocusHeadPatAfterKeyboardSelection() {
            if (!(InputManager.Current.MostRecentInputDevice is KeyboardDevice)) return;
            Dispatcher.BeginInvoke(DispatcherPriority.Input,new Action(() => {
                if (!CanPatHead) return;
                headPatAction.Visibility=Visibility.Visible;
                Activate(); headPatAction.Focus();
            }));
        }
        // GetPosition(dog) already undoes the parent's left/right mirror and DPI scaling.
        bool HitsRestingHead(Point p) {
            if (!(dog.Width > 0 && dog.Height > 0) || !InPortrait(p)) return false;
            bool tilted = curiousRotation.Angle != 0;
            if (tilted) p=curiousRotation.Inverse.Transform(p);
            return ContainsPixel(art.Image(tilted ? "curious-head" : "full-face-mask"),
                p.X*CuriousWidth/dog.Width,p.Y*CuriousHeight/dog.Height,curiousPixel);
        }

        void BeginHeadPress(Point p, int clickCount) {
            bool hit=CanPatHead && HitsRestingHead(p);
            // WPF's click count incorporates this user's double-click time and physical distance.
            secondHeadPress=hit && singleHeadTap.IsEnabled && clickCount>1;
            if (secondHeadPress) singleHeadTap.Stop();
            else if (singleHeadTap.IsEnabled) FinishSingleHeadTap();
            headPressed=hit;
        }
        bool FinishHeadPress(Point p) {
            if (!headPressed) return false;
            headPressed=false;
            if (CanPatHead && HitsRestingHead(p)) {
                if (secondHeadPress) StartHeadPat(true);
                else {
                    singleHeadTap.Interval=TimeSpan.FromMilliseconds(System.Windows.Forms.SystemInformation.DoubleClickTime);
                    singleHeadTap.Start();
                }
            }
            secondHeadPress=false;
            return true;
        }
        void FinishSingleHeadTap() {
            singleHeadTap.Stop();
            if (CanPatHead) PerformPetTap();
        }
        void StartHeadPat(bool fromPointer) {
            if (!CanPatHead) return;
            if (headPatOwner!=art) { headPatArt=new HeadPatArtwork(art,coat); headPatOwner=art; }
            patReduced=!SystemParameters.ClientAreaAnimation;
            if (headPatArt.Duration(patReduced)<=0) { if (fromPointer) PerformPetTap(); return; }
            var now=clock.Elapsed.TotalMilliseconds;
            nap.Wake(now);
            ResetGameIdle(); CancelBlink();
            patUsesPointer=fromPointer;
            usage?.Record(UsageAction.HeadPat);
            headPatStartedAt=now;
            LayoutPet();
            RenderDog();
        }
        void CancelHeadInput() {
            singleHeadTap.Stop();
            if (headPressed && held) { held=false; dog.ReleaseMouseCapture(); }
            headPressed=secondHeadPress=false;
            EndHeadPat();
        }
        void EndHeadPat() {
            if (!headPatStartedAt.HasValue) return;
            headPatStartedAt=null;
            showPatHand=false;
            dog.ClearValue(FrameworkElement.CursorProperty);
            headPatVisual.Visibility=Visibility.Collapsed;
            headPatVisual.Source=null;
            dog.ClearValue(Panel.BackgroundProperty);
            fur.Opacity=1;
            if (!closed) LayoutPet();
            SetBlinkCadence();
        }
        bool RenderHeadPat(double now) {
            if (!headPatStartedAt.HasValue) return false;
            var seconds=(now-headPatStartedAt.Value)/1000;
            if (!CanPatHead || patReduced==SystemParameters.ClientAreaAnimation || seconds>=headPatArt.Duration(patReduced)) {
                EndHeadPat(); return false;
            }
            showPatHand=patUsesPointer && dog.IsMouseOver && HitsRestingHead(Mouse.GetPosition(dog)) && headPatArt.HandIsVisible(seconds,patReduced);
            dog.Cursor=showPatHand ? Cursors.None : null;
            // The overlay paints the entire pose. Keep its input on the normal dog, and the badge above it.
            dog.Background=Brushes.Transparent;
            fur.Opacity=0;
            backing.Visibility=pupilsClip.Visibility=lids.Visibility=Visibility.Hidden;
            headPatVisual.Source=headPatArt.Frame(seconds,patReduced,showPatHand,left);
            headPatVisual.Visibility=Visibility.Visible;
            SetBlinkCadence();
            return true;
        }
    }
}
