<#
Tests whether a faster Windows timer lets the VMware display driver reach
120 Hz without its power-hungry precise clock. Run this INSIDE the Windows VM.

    powershell -ExecutionPolicy Bypass -File .\Timer-Test.ps1 -Enable    turn the registry setting on
    powershell -ExecutionPolicy Bypass -File .\Timer-Test.ps1            run the test (about 8 seconds)
    powershell -ExecutionPolicy Bypass -File .\Timer-Test.ps1 -Disable   remove the registry setting

-Enable and -Disable change one value, and only take effect after a full
shutdown or a restart:
    HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\kernel
    GlobalTimerResolutionRequests
The test itself changes nothing. The faster timer ends when the script does.
#>
param([switch]$Enable, [switch]$Disable)
$ErrorActionPreference = 'Stop'

$key = 'SYSTEM\CurrentControlSet\Control\Session Manager\kernel'
$name = 'GlobalTimerResolutionRequests'

Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;

public static class TimerTest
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
    public struct THROTTLING { public uint Version; public uint ControlMask; public uint StateMask; }

    [DllImport("gdi32.dll")] static extern int D3DKMTOpenAdapterFromGdiDisplayName(ref OPENADAPTER a);
    [DllImport("gdi32.dll")] static extern int D3DKMTWaitForVerticalBlankEvent(ref WAITVBLANK w);
    [DllImport("gdi32.dll")] static extern int D3DKMTCloseAdapter(ref CLOSEADAPTER c);
    [DllImport("ntdll.dll")] static extern int NtQueryTimerResolution(out uint slowest, out uint fastest, out uint current);
    [DllImport("winmm.dll")] static extern uint timeBeginPeriod(uint ms);
    [DllImport("winmm.dll")] static extern uint timeEndPeriod(uint ms);
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool SetProcessInformation(IntPtr process, int infoClass, ref THROTTLING info, uint size);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern bool EnumDisplaySettingsW(string dev, int mode, byte[] devMode);

    public static string Error = "";

    public static double TickMs()
    {
        uint a, b, c;
        NtQueryTimerResolution(out a, out b, out c);
        return c / 10000.0;
    }

    public static void FastTimer(bool on)
    {
        if (!on) { timeEndPeriod(1); return; }
        // Windows 11 can ignore timer requests from programs whose window is
        // hidden. This asks it not to. ProcessPowerThrottling = 4,
        // IGNORE_TIMER_RESOLUTION = 4.
        THROTTLING t = new THROTTLING();
        t.Version = 1;
        t.ControlMask = 4;
        t.StateMask = 0;
        SetProcessInformation(GetCurrentProcess(), 4, ref t, 12);
        uint r = timeBeginPeriod(1);
        if (r != 0) Error = "timeBeginPeriod failed: " + r;
    }

    // Width, height, Hz that Windows is set to.
    public static int[] Mode(string dev)
    {
        byte[] dm = new byte[220];
        dm[68] = 220; // dmSize
        if (!EnumDisplaySettingsW(dev, -1, dm)) return null;
        return new int[] { BitConverter.ToInt32(dm, 172), BitConverter.ToInt32(dm, 176), BitConverter.ToInt32(dm, 184) };
    }

    // Refresh signals per second really coming from the display driver.
    public static double Driver(string dev, double seconds)
    {
        OPENADAPTER a = new OPENADAPTER();
        a.DeviceName = dev;
        int s = D3DKMTOpenAdapterFromGdiDisplayName(ref a);
        if (s != 0) { Error = "Opening the display failed: 0x" + s.ToString("X8"); return -1; }
        try
        {
            WAITVBLANK w = new WAITVBLANK();
            w.hAdapter = a.hAdapter;
            w.VidPnSourceId = a.VidPnSourceId;
            int n = -1;
            Stopwatch sw = new Stopwatch();
            while (n < 0 || sw.Elapsed.TotalSeconds < seconds)
            {
                s = D3DKMTWaitForVerticalBlankEvent(ref w);
                if (s != 0) { Error = "Waiting for a refresh failed: 0x" + s.ToString("X8"); return -1; }
                if (n < 0) sw.Start();
                n++;
            }
            return n / sw.Elapsed.TotalSeconds;
        }
        finally
        {
            CLOSEADAPTER c = new CLOSEADAPTER();
            c.hAdapter = a.hAdapter;
            D3DKMTCloseAdapter(ref c);
        }
    }
}
'@

function Get-Verdict($setting, [double]$hz, [double]$normal, [double]$fast) {
    if ($normal -lt 0 -or $fast -lt 0) { return 'ERROR: a measurement failed.' }
    if ($hz -lt 100) { return "NOT TESTED: Windows is set to $hz Hz. Pick 120 in Advanced display, then run this again." }
    if ($normal -ge 100) { return 'NOT TESTED: the precise clock is still on, so this cannot tell.' }
    if ($setting -ne 1) { return 'NOT TESTED: the registry setting is off. Run this with -Enable first.' }
    if ($fast -ge 100) { return 'WORKS: the faster timer is enough. The precise clock is not needed.' }
    return 'DOES NOT WORK: the faster timer does not reach the display driver.'
}

if ($env:VMHZ_COMPILE_ONLY) { return }

function Get-Setting {
    (Get-ItemProperty -Path "HKLM:\$key" -Name $name -ErrorAction SilentlyContinue).$name
}

if ($Enable -and $Disable) { throw 'Use -Enable or -Disable, not both.' }
if ($Enable -or $Disable) {
    $before = Get-Setting
    Write-Host ("Before: " + $(if ($null -eq $before) { 'not set' } else { $before }))
    if ($Disable -and $null -eq $before) { Write-Host 'Nothing to remove.'; return }
    if ($Enable) { $a = "add `"HKLM\$key`" /v $name /t REG_DWORD /d 1 /f" }
    else { $a = "delete `"HKLM\$key`" /v $name /f" }
    Write-Host 'Windows will ask for permission to run the Registry Console Tool. Choose Yes.'
    Start-Process -FilePath "$env:SystemRoot\System32\reg.exe" -ArgumentList $a -Verb RunAs -Wait
    $after = Get-Setting
    Write-Host ("After:  " + $(if ($null -eq $after) { 'not set' } else { $after }))
    $ok = if ($Enable) { $after -eq 1 } else { $null -eq $after }
    if (-not $ok) { throw 'The setting did not change.' }
    Write-Host 'Done. For a full shutdown, run:  shutdown /s /t 0'
    return
}

Add-Type -AssemblyName System.Windows.Forms
$dev = [System.Windows.Forms.Screen]::PrimaryScreen.DeviceName
$mode = [TimerTest]::Mode($dev)
if (-not $mode) { throw 'Could not read the current display mode.' }
$setting = Get-Setting

Write-Host 'Measuring for about 8 seconds...'
$tick1 = [TimerTest]::TickMs()
$normal = [TimerTest]::Driver($dev, 3)
[TimerTest]::FastTimer($true)
try {
    Start-Sleep -Milliseconds 500
    $tick2 = [TimerTest]::TickMs()
    $fast = [TimerTest]::Driver($dev, 4)
    Write-Host ''
    Write-Host ("Registry setting:   " + $(if ($setting -eq 1) { 'on' } else { 'off' }))
    Write-Host ("Windows is set to:  {0}x{1} at {2} Hz" -f $mode[0], $mode[1], $mode[2])
    Write-Host ("Normal timer:       {0:F1} Hz  (tick {1:F1} ms)" -f $normal, $tick1)
    Write-Host ("Faster timer:       {0:F1} Hz  (tick {1:F1} ms)" -f $fast, $tick2)
    if ([TimerTest]::Error) { Write-Host ("Problem: " + [TimerTest]::Error) }
    Write-Host ''
    Write-Host (Get-Verdict $setting $mode[2] $normal $fast)
    Write-Host ''
    Write-Host 'The faster timer is still on, so you can check how dragging a window looks.'
    [void](Read-Host 'Press Enter to stop')
}
finally { [TimerTest]::FastTimer($false) }
