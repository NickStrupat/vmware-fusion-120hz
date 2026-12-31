<#
Installs a tiny background program that keeps Windows' timer fast, so the
VMware display driver can reach 120 Hz. Run this INSIDE the Windows VM.
It needs the registry setting from:  Timer-Test.ps1 -Enable

    powershell -ExecutionPolicy Bypass -File .\Fast-Timer.ps1 -Install   build it, start it, run it at every login
    powershell -ExecutionPolicy Bypass -File .\Fast-Timer.ps1            show whether it is installed and running
    powershell -ExecutionPolicy Bypass -File .\Fast-Timer.ps1 -Remove    stop it and remove it

It does not need administrator rights. It creates:
    %LOCALAPPDATA%\FastTimer\FastTimer.exe
    HKCU\Software\Microsoft\Windows\CurrentVersion\Run, value FastTimer
#>
param([switch]$Install, [switch]$Remove)
$ErrorActionPreference = 'Stop'

# The whole program. It has no window and sleeps for good after asking for a
# 1 ms timer. Windows drops the request when the program ends.
$source = @'
using System;
using System.Runtime.InteropServices;
using System.Threading;

static class FastTimer
{
    [StructLayout(LayoutKind.Sequential)]
    struct THROTTLING { public uint Version; public uint ControlMask; public uint StateMask; }

    [DllImport("winmm.dll")] static extern uint timeBeginPeriod(uint ms);
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool SetProcessInformation(IntPtr process, int infoClass, ref THROTTLING info, uint size);

    static int Main()
    {
        bool first;
        using (Mutex m = new Mutex(true, "FastTimer-SingleInstance", out first))
        {
            if (!first) return 0;
            // Ask Windows 11 not to ignore the request from a background
            // program. ProcessPowerThrottling = 4, IGNORE_TIMER_RESOLUTION = 4.
            THROTTLING t = new THROTTLING();
            t.Version = 1;
            t.ControlMask = 4;
            t.StateMask = 0;
            SetProcessInformation(GetCurrentProcess(), 4, ref t, 12);
            if (timeBeginPeriod(1) != 0) return 1;
            Thread.Sleep(Timeout.Infinite);
            GC.KeepAlive(m);
            return 0;
        }
    }
}
'@

if ($env:VMHZ_COMPILE_ONLY) { return }

$dir = Join-Path $env:LOCALAPPDATA 'FastTimer'
$exe = Join-Path $dir 'FastTimer.exe'
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'

function Get-Running { @(Get-Process -Name FastTimer -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe }) }
function Get-AtLogin { (Get-ItemProperty -Path $run -Name FastTimer -ErrorAction SilentlyContinue).FastTimer }
function Stop-Running {
    foreach ($p in Get-Running) { $p | Stop-Process -Force; [void]$p.WaitForExit(5000) }
}
function Show-Status {
    $setting = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' -Name GlobalTimerResolutionRequests -ErrorAction SilentlyContinue).GlobalTimerResolutionRequests
    Write-Host ("Running now:       " + $(if ((Get-Running).Count) { 'yes' } else { 'no' }))
    Write-Host ("Starts at login:   " + $(if (Get-AtLogin) { 'yes' } else { 'no' }))
    Write-Host ("Registry setting:  " + $(if ($setting -eq 1) { 'on' } else { 'OFF - run Timer-Test.ps1 -Enable, then restart Windows' }))
}

if ($Install -and $Remove) { throw 'Use -Install or -Remove, not both.' }

if ($Install) {
    Stop-Running
    [void](New-Item -ItemType Directory -Path $dir -Force)
    if (Test-Path $exe) { Remove-Item $exe }
    Add-Type -TypeDefinition $source -OutputAssembly $exe -OutputType WindowsApplication
    if (-not (Test-Path $exe)) { throw 'The program was not built.' }
    if (-not (Test-Path $run)) { [void](New-Item -Path $run) }
    Set-ItemProperty -Path $run -Name FastTimer -Value "`"$exe`""
    Start-Process -FilePath $exe
    Start-Sleep -Seconds 1
    if (-not (Get-Running).Count) { throw 'It was installed, but it is not running.' }
    Write-Host 'Installed.'
}
elseif ($Remove) {
    Stop-Running
    if (Get-AtLogin) { Remove-ItemProperty -Path $run -Name FastTimer }
    if (Test-Path $exe) { Remove-Item $exe }
    if ((Test-Path $dir) -and -not (Get-ChildItem $dir -Force)) { Remove-Item $dir }
    Write-Host 'Removed.'
}
Show-Status
