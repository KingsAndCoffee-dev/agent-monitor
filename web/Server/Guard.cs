using System.Security.Cryptography;
using System.Text;

namespace AgentMonitor.Web;

/// Who may ask for what. The server is read-only and answers only this computer's own page.
public sealed class Guard(int port, string token)
{
    public const string Header = "X-AgentMonitor-Token";
    public const string DataPath = "/api/snapshot";

    public static readonly Dictionary<string, (string Name, string Type)> Files = new()
    {
        ["/"] = ("index.html", "text/html; charset=utf-8"),
        ["/app.css"] = ("app.css", "text/css; charset=utf-8"),
        ["/app.js"] = ("app.js", "text/javascript; charset=utf-8"),
        ["/render.js"] = ("render.js", "text/javascript; charset=utf-8"),
    };

    public static readonly (string, string)[] ResponseHeaders =
    {
        ("Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"),
        ("X-Content-Type-Options", "nosniff"),
        ("Referrer-Policy", "no-referrer"),
        ("Cache-Control", "no-store"),
        ("Cross-Origin-Resource-Policy", "same-origin"),
    };

    /// The HTTP status to answer with.
    public int Check(string method, string path, string? host, string? origin, string? sent)
    {
        // A website that points its own name at 127.0.0.1 sends that name as Host.
        if (host != $"127.0.0.1:{port}") return 403;
        if (origin != null && origin != $"http://127.0.0.1:{port}") return 403;
        if (method != "GET") return 405;
        if (path == DataPath)
            return sent != null && CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(sent), Encoding.UTF8.GetBytes(token)) ? 200 : 401;
        return Files.ContainsKey(path) ? 200 : 404;
    }
}
