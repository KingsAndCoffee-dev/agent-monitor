using System;
using System.Runtime.InteropServices;

namespace AgentMonitor.App;

/// The few Windows calls WPF does not wrap. Every one is best effort: a failure changes only looks.
static class Native
{
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
    [DllImport("user32.dll")] static extern bool FlashWindowEx(ref FlashInfo info);
    [DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr handle);

    [StructLayout(LayoutKind.Sequential)]
    struct FlashInfo { public uint Size; public IntPtr Hwnd; public uint Flags; public uint Count; public uint Timeout; }

    public const int WmEnterSizeMove = 0x0231, WmExitSizeMove = 0x0232;

    /// Dark title area, rounded corners, and the acrylic backdrop on Windows 11 22H2 or later.
    public static void StyleWindow(IntPtr hwnd)
    {
        Set(hwnd, 20, 1);   // immersive dark mode
        Set(hwnd, 33, 2);   // rounded corners
        Set(hwnd, 38, 3);   // system backdrop: acrylic
    }

    static void Set(IntPtr hwnd, int attribute, int value)
    {
        try { _ = DwmSetWindowAttribute(hwnd, attribute, ref value, sizeof(int)); }
        catch (DllNotFoundException) { }
        catch (EntryPointNotFoundException) { }
    }

    /// Flashes the taskbar button until the window is looked at: the quiet "a job failed" cue.
    public static void Flash(IntPtr hwnd)
    {
        var info = new FlashInfo { Size = (uint)Marshal.SizeOf<FlashInfo>(), Hwnd = hwnd, Flags = 2 | 0xC /* tray + until foreground */, Count = 3 };
        try { FlashWindowEx(ref info); } catch (DllNotFoundException) { }
    }
}
