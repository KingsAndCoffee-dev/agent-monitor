using System.Diagnostics;
using System.Text;

namespace AgentMonitor;

/// The only commands this app can ever run.
public enum Command { AgyDaemon, AgyUsage, ClaudeAuth, ClaudeLogout }

public abstract record Outcome
{
    public sealed record Output(byte[] Data, byte[] Errors, int Exit) : Outcome;
    public sealed record NotFound : Outcome;
    public sealed record TimedOut : Outcome;
    public sealed record Failed : Outcome;
}

public static class Commands
{
    /// Shown for the user to run: other apps may not offer Claude sign-in themselves.
    public const string ClaudeSignIn = "claude auth login";

    public static string Tool(this Command c) => c is Command.AgyDaemon or Command.AgyUsage ? "agy" : "claude";

    public static string[] Arguments(this Command c) => c switch
    {
        Command.AgyDaemon => new[] { "remote-control", "status" },
        Command.AgyUsage => new[] { "usage", "--json" },
        Command.ClaudeAuth => new[] { "auth", "status" },
        _ => new[] { "auth", "logout" },
    };

    /// Seconds `Run` waits. Usage and sign-out may use the network.
    static int TimeoutSeconds(Command c) => c is Command.AgyUsage or Command.ClaudeLogout ? 20 : 5;

    static IEnumerable<string> SearchDirs()
    {
        yield return Path.Combine(Paths.Home, ".local", "bin");
        yield return Path.Combine(Paths.Roaming, "npm");
        yield return Path.Combine(Paths.Local, "Microsoft", "WindowsApps");
        if (!OperatingSystem.IsWindows()) { yield return "/opt/homebrew/bin"; yield return "/usr/local/bin"; }
        foreach (var d in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
            yield return d;
    }

    /// The tool's file, or null if it is not installed.
    public static string? Find(string tool)
    {
        var names = OperatingSystem.IsWindows()
            ? new[] { tool + ".exe", tool + ".cmd", tool + ".bat" }
            : new[] { tool };
        foreach (var dir in SearchDirs())
            foreach (var n in names)
            {
                var p = Path.Combine(dir, n);
                if (File.Exists(p)) return p;
            }
        return null;
    }

    /// A process ready to start, or null if the tool is not installed.
    public static ProcessStartInfo? StartInfo(this Command c)
    {
        if (Find(c.Tool()) is not { } exe) return null;
        // .cmd and .bat files need the command processor. The arguments are fixed, never user text.
        var viaShell = exe.EndsWith(".cmd", StringComparison.OrdinalIgnoreCase) || exe.EndsWith(".bat", StringComparison.OrdinalIgnoreCase);
        var psi = new ProcessStartInfo(viaShell ? "cmd.exe" : exe)
        {
            RedirectStandardOutput = true, RedirectStandardError = true, RedirectStandardInput = true,
            UseShellExecute = false, CreateNoWindow = true,
            WorkingDirectory = Path.GetPathRoot(Paths.Home) ?? Paths.Home,
        };
        if (viaShell) { psi.ArgumentList.Add("/c"); psi.ArgumentList.Add(exe); }
        foreach (var a in c.Arguments()) psi.ArgumentList.Add(a);
        return psi;
    }

    /// Blocking, up to the timeout plus a moment. Call from a background thread only.
    public static Outcome Run(this Command c)
    {
        if (c.StartInfo() is not { } psi) return new Outcome.NotFound();
        using var p = new Process { StartInfo = psi };
        var output = new Capture(); var errors = new Capture();
        try
        {
            p.OutputDataReceived += (_, e) => output.Add(e.Data);
            p.ErrorDataReceived += (_, e) => errors.Add(e.Data);
            if (!p.Start()) return new Outcome.Failed();
            p.StandardInput.Close();
            p.BeginOutputReadLine(); p.BeginErrorReadLine();
        }
        catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception or IOException)
        {
            return new Outcome.Failed();
        }
        if (!p.WaitForExit(TimeoutSeconds(c) * 1000))
        {
            try { p.Kill(); } catch (InvalidOperationException) { }   // only our own command, never the tool's daemon or sessions
            return new Outcome.TimedOut();
        }
        p.WaitForExit();    // lets the output readers finish
        return new Outcome.Output(output.Bytes, errors.Bytes, p.ExitCode);
    }

    /// Output capped at 64 KB.
    sealed class Capture
    {
        readonly StringBuilder sb = new();
        readonly object gate = new();
        public void Add(string? line) { if (line == null) return; lock (gate) { if (sb.Length < 65_536) sb.AppendLine(line); } }
        public byte[] Bytes { get { lock (gate) return Encoding.UTF8.GetBytes(sb.ToString()); } }
    }
}
