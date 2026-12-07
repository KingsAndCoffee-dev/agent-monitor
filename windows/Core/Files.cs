namespace AgentMonitor;

public sealed record FileRecord(string Path, DateTimeOffset Modified, long Size);

/// Read-only file access. Links and special files are skipped.
public static class Files
{
    /// A missing file is normal; anything else is logged. Only the file name is recorded,
    /// because folder names under ~/.claude spell out project paths.
    static void Report(Exception e, string what, string path)
    {
        if (e is FileNotFoundException or DirectoryNotFoundException) return;
        ErrorLog.Shared.Log("files", $"{what} {Path.GetFileName(path)} ({e.GetType().Name})");
    }

    public static FileRecord? Info(string path)
    {
        try
        {
            var f = new System.IO.FileInfo(path);
            if (!f.Exists || f.Attributes.HasFlag(FileAttributes.ReparsePoint) || f.Attributes.HasFlag(FileAttributes.Directory)) return null;
            return new FileRecord(path, new DateTimeOffset(f.LastWriteTimeUtc, TimeSpan.Zero), f.Length);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Report(e, "cannot inspect", path); return null; }
    }

    public static List<string> Names(string dir)
    {
        try { return Directory.EnumerateFileSystemEntries(dir).Select(Path.GetFileName).Where(n => n != null).Select(n => n!).ToList(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            if (Directory.Exists(dir)) Report(e, "cannot list", dir);
            return new List<string>();
        }
    }

    /// Newest first.
    public static List<FileRecord> List(string dir, Func<string, bool> match) =>
        Names(dir).Where(match).Select(n => Info(Path.Combine(dir, n))).OfType<FileRecord>().OrderByDescending(f => f.Modified).ToList();

    public static (byte[] Data, bool Truncated)? Tail(FileRecord f, int bytes)
    {
        try
        {
            using var s = new FileStream(f.Path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            var start = Math.Max(0, s.Length - bytes);
            s.Seek(start, SeekOrigin.Begin);
            return (ReadUpTo(s, bytes), start > 0);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Report(e, "cannot read", f.Path); return null; }
    }

    /// Up to `bytes` from `offset` on, for reading only what a file gained since last time.
    public static byte[]? Read(FileRecord f, long offset, int bytes)
    {
        try
        {
            using var s = new FileStream(f.Path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            s.Seek(offset, SeekOrigin.Begin);
            return ReadUpTo(s, bytes);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Report(e, "cannot read", f.Path); return null; }
    }

    static byte[] ReadUpTo(Stream s, int bytes)
    {
        var buffer = new byte[bytes];
        var n = 0;
        while (n < bytes) { var r = s.Read(buffer, n, bytes - n); if (r == 0) break; n += r; }
        return n == bytes ? buffer : buffer[..n];
    }

    public static (string Text, bool Truncated)? TailText(FileRecord f, int bytes) =>
        Tail(f, bytes) is { } t ? (System.Text.Encoding.UTF8.GetString(t.Data), t.Truncated) : null;

    /// Whole file, or null if it is too big to be a result file.
    public static byte[]? Whole(FileRecord f) => f.Size <= 4_000_000 ? Tail(f, 4_000_000)?.Data : null;

    /// Logs a result file that is not JSON at all. A very new one may still be being written.
    public static void CheckJson(byte[] data, FileRecord f)
    {
        if (DateTimeOffset.Now - f.Modified <= TimeSpan.FromSeconds(60)) return;
        try { System.Text.Json.JsonDocument.Parse(data).Dispose(); }
        catch (System.Text.Json.JsonException) { ErrorLog.Shared.Log("parse", $"invalid JSON in {Path.GetFileName(f.Path)}"); }
    }
}

/// Skips re-parsing files whose size and modification time have not changed.
public sealed class ParseCache<T> where T : class
{
    readonly Dictionary<string, (FileRecord Info, T? Value)> items = new();

    public T? Get(FileRecord f, Func<FileRecord, T?> parse)
    {
        if (items.TryGetValue(f.Path, out var hit) && hit.Info == f) return hit.Value;
        var v = parse(f);
        items[f.Path] = (f, v);
        return v;
    }

    public void Keep(IEnumerable<FileRecord> files)
    {
        var paths = files.Select(f => f.Path).ToHashSet();
        foreach (var k in items.Keys.Where(k => !paths.Contains(k)).ToList()) items.Remove(k);
    }
}
