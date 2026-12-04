using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace ShibaPeek {
    // Both transparent desktop surfaces use the same painted chip inside the old mouse target.
    internal sealed class TaskStatusBadge : Grid {
        internal const double CompletedHitWidth=34, CompletedHitHeight=30;
        static readonly Brush HitSurface = new SolidColorBrush(Color.FromArgb(1,0,0,0));
        internal readonly Border Face = new Border { CornerRadius=new CornerRadius(7) };
        internal readonly TextBlock Label = new TextBlock { FontWeight=FontWeights.Bold, HorizontalAlignment=HorizontalAlignment.Center, VerticalAlignment=VerticalAlignment.Center };
        readonly double ordinarySize;
        readonly Thickness ordinaryPadding;

        internal TaskStatusBadge(double fontSize, Thickness padding) {
            ordinarySize=fontSize;ordinaryPadding=padding;
            Face.Child=Label;Children.Add(Face);
        }
        internal void Set(string mark, Brush fill, Brush ink) {
            bool done=mark=="✓";
            // A nonzero alpha preserves the layered-window hit area around the smaller chip.
            Background=done?HitSurface:null;
            Width=done?CompletedHitWidth:double.NaN;Height=done?CompletedHitHeight:double.NaN;
            Face.HorizontalAlignment=done?HorizontalAlignment.Center:HorizontalAlignment.Stretch;
            Face.VerticalAlignment=done?VerticalAlignment.Center:VerticalAlignment.Stretch;
            Face.Width=done?26:double.NaN;Face.Height=done?24:double.NaN;
            Face.Padding=done?new Thickness(0):ordinaryPadding;Face.Background=fill;
            Label.Text=mark;Label.FontSize=done?13:ordinarySize;Label.Foreground=done?Brushes.White:ink;
        }
    }
}
