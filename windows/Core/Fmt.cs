using System.Globalization;

namespace AgentMonitor;

public static class Fmt
{
    static readonly CultureInfo Inv = CultureInfo.InvariantCulture;

    static bool IsToday(DateTimeOffset d) => d.ToLocalTime().Date == DateTime.Now.Date;

    /// A quota reset time, which may be days ahead.
    public static string Reset(DateTimeOffset d) =>
        d.ToLocalTime().ToString(IsToday(d) ? "HH:mm" : "MMM d HH:mm", Inv);

    public static string Time(DateTimeOffset? d) =>
        d is null ? Parse.NotAvailable : d.Value.ToLocalTime().ToString(IsToday(d.Value) ? "HH:mm:ss" : "MMM d HH:mm", Inv);

    /// A short age such as "2m ago". A time slightly in the future counts as now.
    public static string Ago(DateTimeOffset d, DateTimeOffset now)
    {
        var s = (now - d).TotalSeconds;
        if (!double.IsFinite(s) || s < 5 || s >= 1e11) return "just now";
        var n = (long)s;
        if (n < 60) return $"{n}s ago";
        if (n < 3600) return $"{n / 60}m ago";
        return n < 86400 ? $"{n / 3600}h ago" : $"{n / 86400}d ago";
    }

    public static string Duration(double? s)
    {
        if (s is not { } v || !double.IsFinite(v) || v < 0 || v >= 1e9) return Parse.NotAvailable;
        if (v < 60) return v.ToString("0.0", Inv) + "s";
        var n = (long)v;
        return n < 3600 ? $"{n / 60}m {n % 60:00}s" : $"{n / 3600}h {n % 3600 / 60:00}m";
    }

    /// Compact duration for warnings such as "6m" or "1h 12m".
    public static string ShortMinutes(double s)
    {
        if (!double.IsFinite(s) || s < 60 || s >= 1e9) return "<1m";
        var m = (long)(s / 60);
        return m < 60 ? $"{m}m" : $"{m / 60}h {m % 60}m";
    }

    public static string Count(long? n)
    {
        if (n is not { } v) return Parse.NotAvailable;
        if (v < 1000) return v.ToString(Inv);
        return v < 1_000_000 ? (v / 1e3).ToString("0.0", Inv) + "K" : (v / 1e6).ToString("0.00", Inv) + "M";
    }

    public static string Dollars(double d) => "$" + d.ToString("0.00", Inv);

    public static string Cost(double? c)
    {
        if (c is not { } v || !double.IsFinite(v)) return Parse.NotAvailable;
        return "$" + v.ToString(v >= 1 || v == 0 ? "0.00" : "0.0000", Inv);
    }
}
