using System;
using System.Collections.Generic;
using System.IO;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;
using Microsoft.Win32;

namespace AgentMonitor.App;

/// The notification-area cup. Steam shows while a job runs; red or amber only for Error and Not signed in.
sealed class Tray : IDisposable
{
    readonly NotifyIcon icon = new() { Visible = true, Text = "Agent Monitor" };
    readonly Dictionary<(int, bool, bool), Icon> cache = new();
    (RunStatus, IconState)? drawn;

    public Tray(Action toggle, Action settings, Action quit)
    {
        var menu = new ContextMenuStrip();
        menu.Items.Add("Show or hide", null, (_, _) => toggle());
        menu.Items.Add("Settings", null, (_, _) => settings());
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Quit", null, (_, _) => quit());
        icon.ContextMenuStrip = menu;
        icon.MouseClick += (_, e) => { if (e.Button == MouseButtons.Left) toggle(); };
        Update(RunStatus.Unknown, IconState.Idle, "Agent Monitor");
    }

    public void Update(RunStatus status, IconState state, string tooltip)
    {
        icon.Text = tooltip.Length > 63 ? tooltip[..63] : tooltip;     // the notification area limit
        if (drawn == (status, state)) return;
        drawn = (status, state);
        var tint = status switch { RunStatus.Error => 1, RunStatus.NotSignedIn => 2, _ => 0 };
        var key = (tint, state == IconState.Running, LightTaskbar());
        if (!cache.TryGetValue(key, out var made)) cache[key] = made = Draw(key.Item1, key.Item2, key.Item3);
        icon.Icon = made;
    }

    public void Balloon(string title, string text) => icon.ShowBalloonTip(5000, title, text, ToolTipIcon.None);

    static bool LightTaskbar()
    {
        try { return Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "SystemUsesLightTheme", 0) is 1; }
        catch (Exception e) when (e is System.Security.SecurityException or IOException) { return false; }
    }

    /// A coffee cup: body, handle and (while running) two wisps of steam.
    static Icon Draw(int tint, bool steam, bool light)
    {
        var color = tint switch
        {
            1 => Color.FromArgb(0xE0, 0x61, 0x6A),
            2 => Color.FromArgb(0xE0, 0xB4, 0x4A),
            _ => light ? Color.FromArgb(0x20, 0x24, 0x28) : Color.FromArgb(0xF2, 0xF5, 0xF8),
        };
        using var bmp = new Bitmap(32, 32);
        using (var g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using var fill = new SolidBrush(color);
            using var pen = new Pen(color, 2.6f) { StartCap = LineCap.Round, EndCap = LineCap.Round };
            using var body = new GraphicsPath();
            body.AddLine(5, 13, 23, 13);
            body.AddArc(5, 11, 18, 17, 0, 0);
            body.AddLine(23, 13, 21, 24);
            body.AddArc(8, 21, 12, 7, 0, 180);
            body.AddLine(7, 24, 5, 13);
            g.FillPath(fill, body);
            g.DrawArc(pen, 19, 14, 8, 8, -80, 200);          // handle
            if (steam)
            {
                g.DrawBezier(pen, 10, 9, 8, 6, 12, 4, 10, 1);
                g.DrawBezier(pen, 17, 9, 15, 6, 19, 4, 17, 1);
            }
        }
        var handle = bmp.GetHicon();
        try { return (Icon)Icon.FromHandle(handle).Clone(); }
        finally { Native.DestroyIcon(handle); }
    }

    public void Dispose()
    {
        icon.Visible = false;
        icon.Dispose();
        foreach (var i in cache.Values) i.Dispose();
    }
}
