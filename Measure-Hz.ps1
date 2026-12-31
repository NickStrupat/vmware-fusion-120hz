<#
Shows the refresh rate Windows is set to, the rate the display driver is aiming
for, and the rate it is really producing. Run this INSIDE the Windows VM.

    powershell -ExecutionPolicy Bypass -File .\Measure-Hz.ps1

It changes no settings.
#>
$ErrorActionPreference = 'Stop'

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;

public static class HzMeter2
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct OPENADAPTER
    {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        public uint hAdapter;
        public uint LuidLow;
        public int LuidHigh;
        public uint VidPnSourceId;
    }
    [StructLayout(LayoutKind.Sequential)]
    public struct WAITVBLANK { public uint hAdapter; public uint hDevice; public uint VidPnSourceId; }
    [StructLayout(LayoutKind.Sequential)]
    public struct CLOSEADAPTER { public uint hAdapter; }
    [StructLayout(LayoutKind.Sequential)]
    public struct GETSCANLINE { public uint hAdapter; public uint VidPnSourceId; public uint InVerticalBlank; public uint ScanLine; }

    [DllImport("gdi32.dll")] static extern int D3DKMTOpenAdapterFromGdiDisplayName(ref OPENADAPTER a);
    [DllImport("gdi32.dll")] static extern int D3DKMTWaitForVerticalBlankEvent(ref WAITVBLANK w);
    [DllImport("gdi32.dll")] static extern int D3DKMTGetScanLine(ref GETSCANLINE g);
    [DllImport("gdi32.dll")] static extern int D3DKMTCloseAdapter(ref CLOSEADAPTER c);
    [DllImport("dwmapi.dll")] static extern int DwmFlush();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern bool EnumDisplaySettingsW(string dev, int mode, byte[] devMode);

    public static string Error = "";
    static uint adapter, source;

    static double Fail(string what, int status)
    {
        Error = what + " failed: 0x" + status.ToString("X8");
        return -1;
    }

    public static bool Open(string dev)
    {
        OPENADAPTER a = new OPENADAPTER();
        a.DeviceName = dev;
        int s = D3DKMTOpenAdapterFromGdiDisplayName(ref a);
        if (s != 0) { Fail("Opening the display", s); return false; }
        adapter = a.hAdapter;
        source = a.VidPnSourceId;
        return true;
    }
    public static void Close()
    {
        CLOSEADAPTER c = new CLOSEADAPTER();
        c.hAdapter = adapter;
        D3DKMTCloseAdapter(ref c);
    }

    // The mode Windows says is active: width, height, Hz.
    public static int[] Mode(string dev)
    {
        byte[] dm = new byte[220];
        dm[68] = 220; // dmSize
        if (!EnumDisplaySettingsW(dev, -1, dm)) return null;
        return new int[] { BitConverter.ToInt32(dm, 172), BitConverter.ToInt32(dm, 176), BitConverter.ToInt32(dm, 184) };
    }

    // The driver works out its scan line from the rate it was given, so the
    // number of times the line wraps to the top shows the rate it is aiming for.
    public static double Aim(double seconds)
    {
        GETSCANLINE g = new GETSCANLINE();
        g.hAdapter = adapter;
        g.VidPnSourceId = source;
        int wraps = 0;
        uint last = 0;
        double first = 0, latest = 0;
        Stopwatch sw = Stopwatch.StartNew();
        while (sw.Elapsed.TotalSeconds < seconds)
        {
            int s = D3DKMTGetScanLine(ref g);
            if (s != 0) return Fail("Reading the scan line", s);
            if (g.ScanLine < last)
            {
                latest = sw.Elapsed.TotalSeconds;
                if (wraps == 0) first = latest;
                wraps++;
            }
            last = g.ScanLine;
        }
        if (wraps < 2) { Error = "The scan line did not move"; return -1; }
        return (wraps - 1) / (latest - first);
    }

    // Refresh signals really coming from the display driver.
    public static double Driver(double seconds)
    {
        WAITVBLANK w = new WAITVBLANK();
        w.hAdapter = adapter;
        w.VidPnSourceId = source;
        int s = D3DKMTWaitForVerticalBlankEvent(ref w);
        if (s != 0) return Fail("Waiting for a refresh", s);
        int n = 0;
        Stopwatch sw = Stopwatch.StartNew();
        while (sw.Elapsed.TotalSeconds < seconds)
        {
            s = D3DKMTWaitForVerticalBlankEvent(ref w);
            if (s != 0) return Fail("Waiting for a refresh", s);
            n++;
        }
        return n / sw.Elapsed.TotalSeconds;
    }

    // How often Windows draws the desktop.
    public static double Desktop(double seconds)
    {
        DwmFlush();
        int n = 0;
        Stopwatch sw = Stopwatch.StartNew();
        while (sw.Elapsed.TotalSeconds < seconds)
        {
            int s = DwmFlush();
            if (s != 0) return Fail("DwmFlush", s);
            n++;
        }
        return n / sw.Elapsed.TotalSeconds;
    }
}
'@

function Get-Verdict([double]$set, [double]$aim, [double]$real) {
    if ($aim -lt 0 -or $real -lt 0) { return 'E: a measurement failed.' }
    if ($set -lt 100) { return "A: Windows itself is set to $set Hz." }
    if ($aim -lt 100) { return 'B: Windows is set to 120, but the driver was handed a lower rate.' }
    if ($real -lt 100) { return 'C: the driver is aiming for 120, but its timer is too slow.' }
    return 'D: Windows really is running at 120. Any limit is on the Mac side.'
}

if ($env:VMHZ_COMPILE_ONLY) { return }

Add-Type -AssemblyName System.Windows.Forms
$dev = [System.Windows.Forms.Screen]::PrimaryScreen.DeviceName

Write-Host 'Measuring for about 8 seconds...'
$mode = [HzMeter2]::Mode($dev)
if (-not $mode) { throw 'Could not read the current display mode.' }
if (-not [HzMeter2]::Open($dev)) { throw [HzMeter2]::Error }
try {
    $aim = [HzMeter2]::Aim(2)
    $real = [HzMeter2]::Driver(3)
    $desk = [HzMeter2]::Desktop(3)
}
finally { [HzMeter2]::Close() }

Write-Host ''
Write-Host ("Windows is set to:     {0}x{1} at {2} Hz" -f $mode[0], $mode[1], $mode[2])
Write-Host ("Driver is aiming for:  {0:F1} Hz" -f $aim)
Write-Host ("Driver really does:    {0:F1} Hz" -f $real)
Write-Host ("Desktop is drawn at:   {0:F1} Hz" -f $desk)
if ([HzMeter2]::Error) { Write-Host ("Problem: " + [HzMeter2]::Error) }
Write-Host ''
Write-Host ("Result " + (Get-Verdict $mode[2] $aim $real))
