using System.Net;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using AgentMonitor;
using AgentMonitor.Web;
using Monitor = AgentMonitor.Monitor;

// agent-monitor-web [--port 8737] [--grok-bot-cache] [--no-open]
var port = 8737;
var portArg = Array.IndexOf(args, "--port");
if (portArg >= 0 && (portArg + 1 >= args.Length || !int.TryParse(args[portArg + 1], out port) || port is < 1024 or > 65535))
{
    Console.Error.WriteLine("--port needs a number from 1024 to 65535.");
    return 2;
}

var settings = AppSettings.Load();     // read only: this server never saves settings
if (args.Contains("--grok-bot-cache")) settings.UseGrokBotCacheForThisRun();
using var monitor = new Monitor(settings);

// A new secret each run, carried after # so it is never sent in a request line or logged.
var token = Convert.ToHexString(RandomNumberGenerator.GetBytes(24)).ToLowerInvariant();
using var listener = new HttpListener();
listener.Prefixes.Add($"http://127.0.0.1:{port}/");
try { listener.Start(); }
catch (HttpListenerException)
{
    Console.Error.WriteLine($"Port {port} is in use. Try --port with another number.");
    return 1;
}
monitor.Start();
Console.WriteLine("Agent Monitor is running on this computer only. Open:");
Console.WriteLine($"  http://127.0.0.1:{port}/#{token}");
Console.WriteLine("Press Ctrl+C or close this window to stop.");
if (!args.Contains("--no-open"))
{
    // A double-clicked download should just show the page. The address above still works if this fails.
    try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo($"http://127.0.0.1:{port}/#{token}") { UseShellExecute = true }); }
    catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException or PlatformNotSupportedException) { }
}

var guard = new Guard(port, token);
var json = new JsonSerializerOptions(JsonSerializerDefaults.Web);
while (listener.IsListening)
{
    var context = await listener.GetContextAsync();
    try { Serve(context); }
    catch (Exception e) when (e is HttpListenerException or IOException or ObjectDisposedException)
    {
        // The browser went away mid-reply.
    }
}
return 0;

void Serve(HttpListenerContext context)
{
    var request = context.Request;
    var response = context.Response;
    var path = request.Url?.AbsolutePath ?? "/";
    var status = guard.Check(request.HttpMethod, path, request.Headers["Host"], request.Headers["Origin"], request.Headers[Guard.Header]);
    foreach (var (name, value) in Guard.ResponseHeaders) response.Headers[name] = value;
    byte[] body = Array.Empty<byte>();
    var type = "text/plain; charset=utf-8";
    if (status == 200 && path == Guard.DataPath)
    {
        body = JsonSerializer.SerializeToUtf8Bytes(PageBuilder.Build(monitor.Current, DateTimeOffset.Now), json);
        type = "application/json; charset=utf-8";
    }
    else if (status == 200 && Guard.Files.TryGetValue(path, out var file))
    {
        using var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream(file.Name)!;
        using var copy = new MemoryStream();
        stream.CopyTo(copy);
        body = copy.ToArray();
        type = file.Type;
    }
    else body = Encoding.UTF8.GetBytes("Not available.");
    response.StatusCode = status;
    response.ContentType = type;
    response.ContentLength64 = body.Length;
    response.OutputStream.Write(body);
    response.Close();
}
