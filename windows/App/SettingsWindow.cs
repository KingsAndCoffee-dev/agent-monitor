using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using Microsoft.Win32;

namespace AgentMonitor.App;

/// Launch at login: the per-user Run key. No installer and no service.
static class Startup
{
    const string Key = @"Software\Microsoft\Windows\CurrentVersion\Run", Name = "AgentMonitor";

    public static bool Enabled
    {
        get
        {
            using var k = Registry.CurrentUser.OpenSubKey(Key);
            return k?.GetValue(Name) != null;
        }
    }

    public static bool Set(bool on)
    {
        try
        {
            using var k = Registry.CurrentUser.CreateSubKey(Key);
            if (on && Environment.ProcessPath is { } exe) k.SetValue(Name, "\"" + exe + "\"");
            else k.DeleteValue(Name, false);
            return true;
        }
        catch (Exception e) when (e is UnauthorizedAccessException or System.Security.SecurityException)
        {
            ErrorLog.Shared.Log("login-item", $"could not {(on ? "write" : "remove")} the startup entry");
            return false;
        }
    }
}

sealed class SettingsWindow : Window
{
    readonly AppSettings settings;
    readonly Monitor monitor;
    readonly Action<Provider> signIn;
    readonly Action signOutClaude;
    readonly StackPanel body = new() { Margin = new Thickness(10) };

    public SettingsWindow(AppSettings settings, Monitor monitor, Action<Provider> signIn, Action signOutClaude)
    {
        this.settings = settings; this.monitor = monitor; this.signIn = signIn; this.signOutClaude = signOutClaude;
        Title = "Agent Monitor Settings";
        Width = 420; Height = 560; MinWidth = Theme.SettingsMinWidth; MinHeight = Theme.SettingsMinHeight;
        Background = new SolidColorBrush(Color.FromRgb(0x14, 0x17, 0x1B));
        Foreground = Theme.Text; FontFamily = Theme.Font; FontSize = 13;
        Content = new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        SourceInitialized += (_, _) => Native.StyleWindow(new WindowInteropHelper(this).Handle);
        ErrorLog.Shared.Changed += OnLogChanged;
        monitor.Changed += OnSnapshot;
        Closed += (_, _) => { ErrorLog.Shared.Changed -= OnLogChanged; monitor.Changed -= OnSnapshot; };
        Build();
        monitor.RefreshNow();       // so Grok and Antigravity show even when their tabs are hidden
    }

    void OnLogChanged() => Dispatcher.BeginInvoke(Build);
    void OnSnapshot(Snapshot _) => Dispatcher.BeginInvoke(Build);

    static CheckBox Check(string label, bool on, Action<bool> set, bool enabled = true)
    {
        var c = new CheckBox { Content = label, IsChecked = on, Foreground = Theme.Text, Margin = new Thickness(0, 3, 0, 0), IsEnabled = enabled };
        c.Click += (_, _) => set(c.IsChecked == true);
        return c;
    }

    void Build()
    {
        body.Children.Clear();
        var now = DateTimeOffset.Now;
        var snap = monitor.Current;

        body.Children.Add(Ui.Heading("General"));
        var interval = new ComboBox { Width = 90, HorizontalAlignment = HorizontalAlignment.Right };
        foreach (var i in AppSettings.Intervals) interval.Items.Add($"{i} s");
        interval.SelectedIndex = Array.IndexOf(AppSettings.Intervals, settings.RefreshSeconds);
        interval.SelectionChanged += (_, _) => { if (interval.SelectedIndex >= 0) settings.RefreshSeconds = AppSettings.Intervals[interval.SelectedIndex]; };
        var refresh = new Grid();
        refresh.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        refresh.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        refresh.Children.Add(Ui.Text("Refresh every", Theme.Muted));
        Grid.SetColumn(interval, 1); refresh.Children.Add(interval);
        body.Children.Add(Ui.Card(
            refresh,
            Ui.Text("Antigravity usage is read at most every 2 minutes; Grok usage at every refresh.", Theme.Muted, 12),
            // The last visible agent tab cannot be switched off.
            Check("Show Antigravity tab", settings.ShowAntigravity, v => { settings.ShowAntigravity = v; Build(); }, !(settings.ShowAntigravity && !settings.ShowClaude)),
            Check("Show Claude tab", settings.ShowClaude, v => { settings.ShowClaude = v; Build(); }, !(settings.ShowClaude && !settings.ShowAntigravity)),
            Check("Show Grok tab", settings.ShowGrok, v => settings.ShowGrok = v),
            Check("Launch at login", Startup.Enabled, v => { Startup.Set(v); Build(); }),
            Check("Always on top (pinned)", settings.Pinned, v => settings.Pinned = v),
            Check("Simple view", settings.SimpleView, v => settings.SimpleView = v)));

        body.Children.Add(Ui.Heading("Permissions"));
        body.Children.Add(Ui.Card(
            Ui.Text("A tool is read only while its box is ticked.", Theme.Muted, 12),
            Check("Read Claude Code", settings.AllowClaude, v => settings.Allow(v, settings.AllowAntigravity, settings.AllowGrok, settings.AllowToolkit)),
            Check("Read Antigravity", settings.AllowAntigravity, v => settings.Allow(settings.AllowClaude, v, settings.AllowGrok, settings.AllowToolkit)),
            Check("Read Grok", settings.AllowGrok, v => settings.Allow(settings.AllowClaude, settings.AllowAntigravity, v, settings.AllowToolkit)),
            Check("Read Project Toolkit", settings.AllowToolkit, v => settings.Allow(settings.AllowClaude, settings.AllowAntigravity, settings.AllowGrok, v)),
            Ui.TextButton("Privacy and terms", () => Ui.Open(Links.Privacy))));

        body.Children.Add(Ui.Heading("Accounts"));
        var claudeRows = new List<UIElement>
        {
            Ui.Header("Claude", snap.Commands.Auth?.LoggedIn switch { true => "Signed in", false => "Not signed in", _ => "Unknown" },
                snap.Commands.Auth?.LoggedIn == true ? Theme.Success : snap.Commands.Auth?.LoggedIn == false ? Theme.Warning : Theme.Muted),
            Ui.Text(snap.Commands.AuthText, Theme.Muted, 12),
        };
        if (snap.Commands.Auth?.LoggedIn == false) claudeRows.Add(Ui.TextButton("Copy sign-in command", () => signIn(Provider.Claude)));
        if (snap.Commands.Auth?.LoggedIn == true) claudeRows.Add(Ui.TextButton("Sign out", signOutClaude, Theme.Warning));
        body.Children.Add(Ui.Card(claudeRows.ToArray()));

        var agyRows = new List<UIElement>
        {
            Ui.Header("Antigravity", snap.AgySignedIn switch { true => "Signed in", false => "Not signed in", _ => "Unknown" },
                snap.AgySignedIn == true ? Theme.Success : snap.AgySignedIn == false ? Theme.Warning : Theme.Muted),
        };
        if (snap.AgyQuotaAt is { } at) agyRows.Add(Ui.Text("Usage read " + Fmt.Time(at), Theme.Muted, 12));
        if (snap.AgyQuotaWarning is { } w) agyRows.Add(Ui.WarningRow(w, false));
        if (snap.AgySignedIn != true) agyRows.Add(Ui.TextButton("Sign in", () => signIn(Provider.Antigravity)));
        body.Children.Add(Ui.Card(agyRows.ToArray()));

        var grokRows = new List<UIElement> { Ui.Header("Grok", snap.GrokSource, Views.GrokColor(snap)) };
        if (snap.Grok is { } g) grokRows.Add(Ui.Text("Updated " + Fmt.Time(g.Updated), Theme.Muted, 12));
        if (snap.GrokWarning is { } gw) grokRows.Add(Ui.WarningRow(gw, false));
        grokRows.Add(Check("Read Grok Bot cache (unofficial)", settings.ReadGrokBotCache, v => settings.ReadGrokBotCache = v));
        grokRows.Add(Ui.Text(@"Read from grok-usage.json in %APPDATA%\AgentMonitor. The box above also reads the Grok Bot cache, which xAI does not support. There is no sign-in.", Theme.Muted, 12));
        body.Children.Add(Ui.Card(grokRows.ToArray()));
        body.Children.Add(Ui.Text("Claude sign-in: run claude auth login in a terminal; Antigravity sign-in opens a command prompt running agy. Agent Monitor never sees your password.",
            Theme.Muted, 12));

        body.Children.Add(Ui.Heading("Stream Deck"));
        var deckRows = new List<UIElement>
        {
            Ui.Text("A ready-made Stream Deck XL layout for Claude, Antigravity, Grok and Azure, with scripts for Mac and Windows. "
                + "It is saved to a folder you pick; Agent Monitor does not run it.", Theme.Muted, 12),
            Ui.TextButton("Save Stream Deck pack…", SaveDeckPack),
        };
        if (deckMessage is { } dm) deckRows.Add(deckFailed ? Ui.WarningRow(dm, false) : Ui.Text(dm, Theme.Muted, 12));
        body.Children.Add(Ui.Card(deckRows.ToArray()));

        body.Children.Add(Ui.Heading("Error log"));
        var last = ErrorLog.Shared.LastLine();
        body.Children.Add(Ui.Card(
            Ui.Text(last ?? "No errors logged.", last == null ? Theme.Muted : Theme.Warning, 12),
            Ui.TextButton("Open log", OpenLog), Ui.TextButton("Clear log", () => ErrorLog.Shared.Clear(), Theme.Warning)));
    }

    string? deckMessage;
    bool deckFailed;

    void SaveDeckPack()
    {
        using var dialog = new System.Windows.Forms.FolderBrowserDialog
        {
            Description = "Save the Stream Deck pack in this folder",
            UseDescriptionForTitle = true,
            ShowNewFolderButton = true,
            InitialDirectory = Path.Combine(Paths.Home, "Downloads"),
        };
        if (dialog.ShowDialog() != System.Windows.Forms.DialogResult.OK) return;
        try
        {
            var folder = StreamDeckPack.Export(dialog.SelectedPath);
            deckFailed = false;
            deckMessage = $"Saved “{Path.GetFileName(folder)}”. Open GUIDE.md first.";
            Process.Start(new ProcessStartInfo(folder) { UseShellExecute = true });
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.ComponentModel.Win32Exception)
        {
            ErrorLog.Shared.Log("streamdeck", "could not save the pack");
            deckFailed = true;
            deckMessage = "Could not save there. Pick another folder.";
        }
        Build();
    }

    static void OpenLog()
    {
        ErrorLog.Shared.Log("log", "opened");       // makes sure the file exists
        try { Process.Start(new ProcessStartInfo(ErrorLog.Shared.File) { UseShellExecute = true }); }
        catch (System.ComponentModel.Win32Exception) { }
    }
}
