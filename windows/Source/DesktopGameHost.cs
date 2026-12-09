using System;
using System.Collections.Generic;
using System.Windows;

namespace ShibaPeek {
    internal sealed partial class PetWindow {
        DesktopGame game;
        readonly Random gameRandom = new Random();
        double? quietSince, playDelay;
        bool restAfterGame;

        internal bool GameOpen { get { return game != null; } }
        internal bool SoloMode { get { return game != null && game.Solo; } }
        internal Point? GameFootScreen { get { return game != null && game.Ready ? (Point?)game.Foot : null; } }
        internal void ResetGameIdle() { quietSince = null; }

        bool AllowsAutomaticGame {
            get { return desktop && !RoamingActive && card == null && !held && !tasksActive &&
                !nap.Asleep && !nap.Sleeping && SystemParameters.ClientAreaAnimation; }
        }
        internal void AdvanceGameIdle() {
            if (GameOpen) { SyncDesktopGame(); return; }
            if (nap.Sleeping) restAfterGame = false;
            if (!IsVisible || !AllowsAutomaticGame || dog.IsMouseOver || (ContextMenu != null && ContextMenu.IsOpen)) {
                ResetGameIdle(); return;
            }
            double now = clock.Elapsed.TotalMilliseconds;
            if (!quietSince.HasValue) {
                quietSince = now;
                playDelay = !restAfterGame && gameRandom.Next(2) == 0 ? (double?)(120000 + gameRandom.Next(45001)) : null;
            }
            double idle = now - quietSince.Value;
            if (playDelay.HasValue && idle >= playDelay.Value && idle < 180000) StartDesktopGame(true, true);
        }

        internal async void StartDesktopGame(bool solo, bool automatic = false) {
            if (game != null && game.Solo == solo) {
                if (!automatic) game.MakeManual();
                return;
            }
            if (game != null) StopDesktopGame();
            if (closed || (automatic && !AllowsAutomaticGame)) return;
            CancelHeadInput();
            if (card != null) card.Close();
            if (solo && !desktop) { desktop = true; x = double.NaN; LayoutPet(); Save(); }
            nap.Wake(clock.Elapsed.TotalMilliseconds); ResetGameIdle();
            DesktopGame session = null;
            try {
                session = new DesktopGame(this, solo, automatic);
                game = session;
                await session.Start();
            } catch (Exception ex) {
                if (session != null) GameFailed(session, ex);
                else { restAfterGame = true; if (!automatic && !closed) ReportGameError(ex); }
            }
        }

        internal void GameFailed(DesktopGame session, Exception ex) {
            if (game != session) return;
            bool tell = !session.Automatic;
            StopDesktopGame();
            if (tell && !closed) ReportGameError(ex);
        }
        static void ReportGameError(Exception ex) {
            Console.Error.WriteLine(ex);
            var message = new System.Windows.Controls.TextBlock {
                Margin=new Thickness(16), TextWrapping=TextWrapping.Wrap,
                Text=PetLanguage.Text("Could not open the game. Install Microsoft Edge WebView2 Runtime and extract the entire ZIP.",
                    "无法打开玩球窗口。请确认 Microsoft Edge WebView2 Runtime 已安装，并保留完整 ZIP 的内容。") + Environment.NewLine + ex.Message
            };
            new Window {Title="Shiba Peek",Width=360,SizeToContent=SizeToContent.Height,Content=message,Topmost=true}.Show();
        }

        internal void StopDesktopGame() {
            var session = game;
            if (session == null) return;
            game = null;
            var moved = session.Automatic ? null : session.MovedHome;
            session.Dispose();
            restAfterGame = true; ResetGameIdle(); nap.Wake(clock.Elapsed.TotalMilliseconds);
            if (closed) return;
            if (moved.HasValue) {
                desktop = true;
                double scale = 44.8 * zoom / 86;
                double face = moved.Value.X + (left ? 1 : -1) * 38 * scale;
                x = left ? face + 24*zoom - 110*zoom : face - 24*zoom;
                y = moved.Value.Y - BadgeHeight - (189-14)*zoom/3;
            }
            LayoutPet();
            if (moved.HasValue) Save();
            if (!IsVisible) Show();
            RenderDog();
        }

        internal void SyncDesktopGame() {
            var session = game;
            if (session == null) return;
            if (session.Automatic && !AllowsAutomaticGame) { StopDesktopGame(); return; }
            session.Sync(coat, 44.8*zoom/86, tasksActive && activity.Attention>0,
                bubble.Visibility == Visibility.Visible ? sign.Text : "", bubble.Face.Background, sign.Foreground);
        }

        internal Rect GameWorkArea() {
            return WanderSurfaces.WorkAreaAt(this, new Point(Left+Width/2,Top+Height/2));
        }
        internal Dictionary<string,object> GameConfiguration(Rect area, bool solo, bool automatic) {
            double scale = 44.8*zoom/86;
            double face = Left + (left ? Width-24*zoom : 24*zoom);
            double anchorY = Top + BadgeHeight + dog.Height - 14*zoom/3;
            return new Dictionary<string,object> {
                {"width",area.Width},{"height",area.Height},{"scale",scale},{"mirrored",!left},
                {"anchorX",face + (left ? -38 : 38)*scale - area.Left},{"anchorY",anchorY-area.Top},
                {"coat",coat},{"mode",solo ? (automatic ? "automaticSolo" : "manualSolo") : "fetch"}
            };
        }
        internal void GameReady(DesktopGame session) {
            if (session != game) return;
            usage?.Record(!session.Solo ? UsageAction.Fetch : session.Automatic ? UsageAction.AutomaticSolo : UsageAction.Solo);
            Hide(); SyncDesktopGame();
        }
        internal void GameAction(DesktopGame session, UsageAction action) {
            if (session == game && session.Ready) usage?.Record(action);
        }
        internal void GameFinished(DesktopGame session) { if (game == session) StopDesktopGame(); }
        internal void GameBadgeClicked() { StopDesktopGame(); OpenCard(); }
    }
}
