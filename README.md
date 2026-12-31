# 120 Hz for Windows 11 ARM in VMware Fusion

Makes a Windows 11 ARM VM really draw 120 frames per second on an Apple Silicon Mac, and keeps it that way after a reboot.

## Install

**1. In Windows,** copy the `.ps1` files from this repo into the VM, open PowerShell in that folder and run:

```powershell
powershell -ExecutionPolicy Bypass -File .\Timer-Test.ps1 -Enable
powershell -ExecutionPolicy Bypass -File .\Fast-Timer.ps1 -Install
```

**2. Note the VM's resolution** in Settings > System > Display. Then shut down with this command, not the Start menu:

```powershell
shutdown /s /t 0
```

**3. On the Mac,** quit Fusion. In Finder, right-click the VM, choose **Show Package Contents**, and make a copy of the `.vmx` file. Then add these lines to the original, with your own resolution in the last one:

```
mks.maxCompositingFPS = "120"
guestinfo.svga.wddm.vsyncDefaultHz = "120"
guestinfo.svga.wddm.bootTopology = "2896x1768"
```

**4. Start the VM and check it:**

```powershell
powershell -ExecutionPolicy Bypass -File .\Measure-Hz.ps1
```

**Result D** means it works. For anything else, see [Results](#results).

## Undo

1. In Windows, run `Fast-Timer.ps1 -Remove`, then `Timer-Test.ps1 -Disable`, the same way as above.
2. Run `shutdown /s /t 0` and quit Fusion.
3. Remove the three lines from the `.vmx` file, or put your copy back.

---

# Details

Everything below is optional reading.

## Results

`Measure-Hz.ps1` compares the rate Windows is set to with the rate really drawn, and ends with a letter:

| Result | Meaning | What to do |
|---|---|---|
| **A** | Windows is set to 60 Hz | Choose Start > Power > Restart once and check again |
| **B** | Windows is set to 120, but the driver was given a lower rate | No known fix |
| **C** | The driver is aiming for 120, but its timer is too slow | Run `Fast-Timer.ps1` with no options to see what is missing |
| **D** | Windows really is running at 120 | Nothing |
| **E** | A measurement failed | Run it again |

To check that the frames reach your screen, open <https://testufo.com> in the VM and compare the 120 and 60 fps rows.

## Why "120 Hz" in Settings is not enough

Windows can show 120 Hz while still drawing about 60. These were measured on the test machine:

| Setup | Windows shows | Really drawn |
|---|---|---|
| `.vmx` lines only | 120 Hz | about 60 Hz |
| `.vmx` lines and the faster timer | 120 Hz | about 125 Hz |

The display driver times its frames with the normal Windows timer, which ticks every 15.6 ms. A 120 Hz frame lasts 8.3 ms, so the driver cannot keep up until the timer is faster.

## What each part does

These come from reading and testing version 9.17.11.5 of the driver.

| Part | Why it is needed |
|---|---|
| `mks.maxCompositingFPS` | Fusion's own drawing limit on the Mac, 100 by default |
| `vsyncDefaultHz` | The rate used for each new window size. If only the current mode is 120 and this is still 60, resizing can fail and drop to a tiny resolution |
| `bootTopology` | At startup the driver restores the last window size but leaves a built-in 60 Hz next to it, ignoring `vsyncDefaultHz`. This option takes a different startup path that uses the right rate |
| `GlobalTimerResolutionRequests` (set by `Timer-Test.ps1 -Enable`) | Makes one program's request for a faster timer apply to all of Windows, including the display driver |
| FastTimer (installed by `Fast-Timer.ps1`) | Asks for a 1 ms timer from the moment you log in |

## Why not use Start > Shut down?

The driver reads the `.vmx` settings only on a full start. The normal shutdown can save the running driver to disk and restore it with its old settings. `shutdown /s /t 0` and Start > Power > Restart both do a full start.

## The other way: `vsyncThread`

This line gives an exact 120.0 Hz without the registry setting or FastTimer:

```
guestinfo.svga.wddm.vsyncThread = "TRUE"
```

The driver then watches the clock without ever sleeping, which keeps one processor core at about 100% the whole time. With the faster timer, the nearly idle VM used about 10% of one core.

## Scripts

| Script | What it does |
|---|---|
| `Measure-Hz.ps1` | Shows the rate Windows is set to and the rate really drawn. Changes nothing |
| `Timer-Test.ps1` | With `-Enable` or `-Disable`, turns the registry setting on or off. On its own, tests whether a faster timer reaches the driver |
| `Fast-Timer.ps1` | With `-Install` or `-Remove`, adds or removes the FastTimer login program. On its own, shows its status |

## Good to know

- **The real rate is about 125 Hz,** because the driver rounds its timer to whole milliseconds. You may see a tiny skip now and then on a 120 Hz screen.
- **Windows always starts at the `bootTopology` size.** Fusion should then resize it to fit the window.
- **It runs at 120 on any monitor.** The VM cannot tell the refresh rate of the Mac's screen.
- **Variable refresh rate (VRR) is not possible.** The VMware display driver does not support it.
- **`GlobalTimerResolutionRequests` is described only by community sources.** I found no Microsoft documentation for it.
- **Updates can change this.** Run `Measure-Hz.ps1` again after updating Fusion or VMware Tools.

## Tested on

One machine: M1 Max, macOS 27.3.1, Fusion 26.5.0 (25993742), Windows 11 Pro ARM build 26300, VMware SVGA 3D driver 9.17.11.5.

This is an unofficial workaround, and other versions may behave differently.

## Credits

The `mks` and `vsync` settings came from [Nihal0801/vmware-120hz-guide](https://github.com/Nihal0801/vmware-120hz-guide), which credits u/Vegetable-Writer-629 on Reddit.

## License

[MIT](LICENSE)
