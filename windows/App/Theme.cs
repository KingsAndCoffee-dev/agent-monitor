using System;
using System.Windows;
using System.Windows.Media;

namespace AgentMonitor.App;

/// Every colour and size, in one place. Same palette as the Mac app.
static class Theme
{
    static SolidColorBrush Brush(uint rgb, byte alpha = 255)
    {
        var b = new SolidColorBrush(Color.FromArgb(alpha, (byte)(rgb >> 16), (byte)(rgb >> 8), (byte)rgb));
        b.Freeze();
        return b;
    }

    public static readonly SolidColorBrush Bg = Brush(0x0E1013, 0xB8);        // tint over the window backdrop
    public static readonly SolidColorBrush Glass = Brush(0xFFFFFF, 0x10);     // lifts a card off the backdrop
    public static readonly SolidColorBrush Highlight = Brush(0xFFFFFF, 0x24); // selected tab, bar track
    public static readonly SolidColorBrush Text = Brush(0xE8EDF2);
    public static readonly SolidColorBrush Muted = Brush(0xBAC3CC);
    public static readonly SolidColorBrush Accent = Brush(0x3DD6C6);
    public static readonly SolidColorBrush Success = Brush(0x6FCB8A);
    public static readonly SolidColorBrush Warning = Brush(0xE0B44A);
    public static readonly SolidColorBrush Danger = Brush(0xE0616A);

    public static Brush For(RunStatus s) => s switch
    {
        RunStatus.Running => Success,
        RunStatus.NotSignedIn => Warning,
        RunStatus.Error => Danger,
        _ => Muted,
    };

    // Width stops at one column; height can grow to the screen. Simple view has one fixed width.
    public const double PanelMaxWidth = 560, PanelMinWidth = 320, PanelMinHeight = 260;
    public const double SimpleWidth = 280, SimpleMinHeight = 80;
    public const double SettingsMinWidth = 360, SettingsMinHeight = 320;

    public static readonly FontFamily Font = new("Segoe UI Variable Text, Segoe UI");
    public static readonly FontFamily Icons = new("Segoe Fluent Icons, Segoe MDL2 Assets");

    /// Timings of the Simple view height fit, the same as on the Mac.
    public static readonly TimeSpan FitDelay = TimeSpan.FromSeconds(0.3), FitDelayAfterDrag = TimeSpan.FromSeconds(0.8),
        FitDuration = TimeSpan.FromSeconds(0.4);

    /// Reduce Motion: Windows calls it "Animation effects".
    public static bool ReduceMotion => !SystemParameters.ClientAreaAnimation;
}
