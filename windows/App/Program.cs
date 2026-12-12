using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Threading;

namespace AgentMonitor.App;

static class Program
{
    [STAThread]
    static int Main()
    {
        // One copy only. A second launch asks the first to show its panel, then exits.
        using var mutex = new Mutex(true, @"Local\AgentMonitor.SingleInstance", out var first);
        using var show = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\AgentMonitor.Show");
        if (!first) { show.Set(); return 0; }

        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        app.DispatcherUnhandledException += (_, e) => { ErrorLog.Shared.Log("ui", e.Exception.GetType().Name); e.Handled = true; };

        var settings = AppSettings.Load();
        using var monitor = new Monitor(settings);
        var launched = DateTimeOffset.Now;
        var tracker = new FailureTracker(launched);
        var activity = new JobActivity();
        CancellationTokenSource? signInWatch = null;

        MainWindow? window = null;
        Tray? tray = null;
        SettingsWindow? settingsWindow = null;
        Views views = null!;

        void SignInFlow(Provider p)
        {
            signInWatch?.Cancel();
            signInWatch = new CancellationTokenSource();
            var token = signInWatch.Token;
            if (p == Provider.Claude)
            {
                // Other apps may not offer Claude sign-in, so only copy Claude Code's own command.
                try { Clipboard.SetText(Commands.ClaudeSignIn); }
                catch (System.Runtime.InteropServices.COMException) { ErrorLog.Shared.Log("sign-in", "the clipboard was busy"); }
            }
            else
            {
                try
                {
                    var psi = new ProcessStartInfo("cmd.exe") { UseShellExecute = false };
                    foreach (var a in new[] { "/c", "start", "Antigravity sign in", "cmd.exe", "/k", "agy" }) psi.ArgumentList.Add(a);
                    Process.Start(psi);
                }
                catch (System.ComponentModel.Win32Exception) { ErrorLog.Shared.Log("sign-in", "could not open a command prompt"); }
            }
            // Watch for the sign-in for up to 5 minutes, checking every 5 seconds.
            _ = Task.Run(async () =>
            {
                var until = DateTimeOffset.Now.AddMinutes(5);
                try
                {
                    while (DateTimeOffset.Now < until && !token.IsCancellationRequested)
                    {
                        await Task.Delay(5000, token);
                        monitor.RefreshNow();
                        await Task.Delay(1500, token);
                        var s = monitor.Current;
                        if (p == Provider.Claude ? s.Commands.Auth?.LoggedIn == true : s.AgySignedIn == true) return;
                    }
                    ErrorLog.Shared.Log("sign-in", $"{p.Title()} sign-in was not completed in 5 minutes");
                }
                catch (TaskCanceledException) { }
            });
        }

        void SignOutClaude() => Task.Run(() => { Command.ClaudeLogout.Run(); monitor.RefreshNow(); });

        void OpenSettingsWindow()
        {
            if (settingsWindow is { IsLoaded: true }) { settingsWindow.Activate(); return; }
            settingsWindow = new SettingsWindow(settings, monitor, SignInFlow, SignOutClaude);
            settingsWindow.Show();
        }

        views = new Views(settings, SignInFlow);
        window = new MainWindow(settings, views) { OpenSettings = OpenSettingsWindow };
        tray = new Tray(() => window.Toggle(), OpenSettingsWindow, () => { window.Hide(); app.Shutdown(); });
        window.Show();

        void UpdateIcons(Snapshot s)
        {
            var now = DateTimeOffset.Now;
            var proj = ProjectMonitor.Analyze(s.Agy, s.Claude, now, settings.ShowAntigravity, settings.ShowClaude);
            activity.Update(JobActivity.ActiveIds(proj), now);
            var state = activity.State(now);
            var status = s.Overall(settings, now);
            var parts = new List<string>();
            if (settings.ShowAntigravity) parts.Add("Antigravity: " + s.AgyStatus(now).Text());
            if (settings.ShowClaude) parts.Add("Claude: " + s.ClaudeStatus().Text());
            tray.Update(status, state, string.Join(" · ", parts));
            window.ShowProgress(state);
        }

        void OnSnapshot(Snapshot s) => window.Dispatcher.BeginInvoke(() =>
        {
            window.Show(s);
            UpdateIcons(s);
            // Quiet by default: only a failed job of a shown agent asks for attention.
            foreach (var f in tracker.NewFailures(FailureTracker.Outcomes(s.Agy, s.Claude)))
            {
                var shown = f.Agent == Provider.Antigravity ? settings.ShowAntigravity : settings.ShowClaude;
                if (!shown) continue;
                window.Flash();
                tray.Balloon("Job failed", $"{f.Agent.Title()} reported an error.");
            }
        });
        monitor.Changed += OnSnapshot;
        settings.Changed += () => { monitor.Start(); window.Dispatcher.BeginInvoke(() => UpdateIcons(monitor.Current)); };

        // "Done" ends on its own, so the icon needs a look even when nothing was read.
        var tick = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        tick.Tick += (_, _) => UpdateIcons(monitor.Current);
        tick.Start();

        var showThread = new Thread(() => { while (show.WaitOne()) window.Dispatcher.BeginInvoke(() => { window.Show(); window.WindowState = WindowState.Normal; window.Activate(); }); })
        { IsBackground = true };
        showThread.Start();

        if (settings.NeedsConsent) new ConsentWindow(settings).ShowDialog();
        monitor.Start();
        var code = app.Run();
        signInWatch?.Cancel();
        tray.Dispose();
        return code;
    }
}
