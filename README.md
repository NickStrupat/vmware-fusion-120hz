# 120 Hz for Windows 11 ARM in VMware Fusion

Gets a Windows 11 ARM VM in VMware Fusion to really draw 120 frames per second, and to start that way after a reboot.

Windows can show "120 Hz" in Settings while still drawing about 60. The scripts here measure the real rate.

| Setup | Windows shows | Really drawn |
|---|---|---|
| `.vmx` lines only | 120 Hz | about 60 Hz |
| `.vmx` lines and the faster timer | 120 Hz | about 125 Hz |

Variable refresh rate (VRR) is not possible: the VMware display driver does not support it.

## Tested on

One machine only: M1 Max, macOS 27.3.1, Fusion 26.5.0 (25993742), Windows 11 Pro ARM build 26300, VMware SVGA 3D driver 9.17.11.5.

This is an unofficial workaround. Other versions may behave differently.

## Install

### 1. In Windows

Copy the three scripts into the VM, then run:

```powershell
powershell -ExecutionPolicy Bypass -File .\Timer-Test.ps1 -Enable
powershell -ExecutionPolicy Bypass -File .\Fast-Timer.ps1 -Install
```

Note the VM's resolution in **Settings > System > Display**. You need it in step 2.

Then do a full shutdown:

```powershell
shutdown /s /t 0
```

Use this command, not Start > Shut down. The normal shutdown can save the running display driver and restore it with its old settings.

### 2. On the Mac

1. Quit Fusion.
2. Find the VM in Finder, right-click it and choose **Show Package Contents**.
3. Make a copy of the `.vmx` file.
4. Add these lines to the `.vmx` file, with your own resolution in the last one:

```
mks.maxCompositingFPS = "120"
guestinfo.svga.wddm.vsyncDefaultHz = "120"
guestinfo.svga.wddm.bootTopology = "2896x1768"
```

### 3. Check it

Start the VM, log in and run:

```powershell
powershell -ExecutionPolicy Bypass -File .\Measure-Hz.ps1
```

| Result | Meaning |
|---|---|
| **A** | Windows is set to 60 Hz. Choose Start > Power > Restart once and check again |
| **B** | Windows is set to 120, but the driver was given a lower rate |
| **C** | The driver is aiming for 120, but its timer is too slow. Check `Fast-Timer.ps1` |
| **D** | Windows really is running at 120 |
| **E** | A measurement failed |

To check that the frames reach your screen, open <https://testufo.com> in the VM and compare the 120 and 60 fps rows.

## Why each part is needed

These come from reading and testing the 9.17.11.5 driver.

| Part | Why |
|---|---|
| `mks.maxCompositingFPS` | Fusion's own drawing limit on the Mac, 100 by default |
| `vsyncDefaultHz` | The rate used for each new window size. If only the current mode is 120 and this is still 60, resizing can fail and drop to a tiny resolution |
| `bootTopology` | At startup the driver restores the last window size but leaves a built-in 60 Hz next to it, ignoring `vsyncDefaultHz`. This option takes a different startup path that uses the right rate |
| `GlobalTimerResolutionRequests` (set by `Timer-Test.ps1 -Enable`) | Makes a program's request for a faster timer apply to all of Windows, including the display driver |
| FastTimer (installed by `Fast-Timer.ps1`) | Asks for a 1 ms timer from login. The driver times its frames with the normal Windows timer, which ticks every 15.6 ms and so cannot reach 120 |

### The other way: `vsyncThread`

`guestinfo.svga.wddm.vsyncThread = "TRUE"` gives an exact 120.0 Hz without the registry setting or FastTimer. The driver then watches the clock without ever sleeping, which keeps one processor core at about 100% the whole time. With the faster timer, the nearly idle VM used about 10% of one core.

## Known issues

- The real rate is about 125 Hz, because the driver rounds its timer to whole milliseconds. You may see a tiny skip now and then on a 120 Hz screen.
- Windows always starts at the `bootTopology` size. Fusion should then resize it to fit the window.
- The VM cannot tell the refresh rate of the Mac's screen, so it runs at 120 on any monitor.
- `GlobalTimerResolutionRequests` is described by community sources. I found no Microsoft documentation for it.
- Occasional lag of a second or two has been seen in the test VM. The cause is not known yet, and it may not be related.
- After a Fusion or VMware Tools update, run `Measure-Hz.ps1` again.

## Undo

1. In Windows, run `Fast-Timer.ps1 -Remove`, then `Timer-Test.ps1 -Disable`.
2. Run `shutdown /s /t 0` and quit Fusion.
3. Remove the lines from the `.vmx` file, or put your copy back.

## Scripts

| Script | What it does |
|---|---|
| `Measure-Hz.ps1` | Shows the rate Windows is set to and the rate really drawn. Changes nothing |
| `Timer-Test.ps1` | Turns the registry setting on or off, and tests whether the faster timer reaches the driver |
| `Fast-Timer.ps1` | Installs, checks or removes the FastTimer login program |

## Credits

The `mks` and `vsync` settings came from [Nihal0801/vmware-120hz-guide](https://github.com/Nihal0801/vmware-120hz-guide), which credits u/Vegetable-Writer-629 on Reddit.
