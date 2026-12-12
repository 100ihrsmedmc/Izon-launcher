# The IZON device harness: install, run and measure from Linux or Windows

`ios/TESTING.md` says which checks only a device can pass. Reaching that device normally
means Xcode, and Xcode means macOS. `tools/izon_device.py` takes the part of Xcode's device
window that is not the GPU debugger — install, launch, log, screenshots, presented frame
rate, GPU samples, CPU and memory, energy — and drives it over USB through
[pymobiledevice3](https://github.com/doronz88/pymobiledevice3), on Linux, Windows or macOS.

It is a dev tool: nothing here ships in the app, and it never touches the game's own files.

## One-time setup

1. On the device: **Settings → Privacy & Security → Developer Mode**, on, then restart.
   `python3 tools/izon_device.py devmode --enable` does the same over USB once the device is
   paired.
2. Connect USB and tap **Trust**.
3. On the host:

```sh
python3 tools/izon_device.py setup          # a venv with pymobiledevice3 in ~/.izon-device
export PYMOBILEDEVICE3=~/.izon-device/bin/pymobiledevice3
python3 tools/izon_device.py devices        # the UDID, and USB or Wi-Fi
```

No root and no admin: the iOS 17+ tunnel is built in userspace.

The app has to be **signed** before it can be installed. Three ways, none of them needing a
Mac:

| Way | Cost | Install lifetime |
| --- | --- | --- |
| AltStore or SideStore on Windows, with a free Apple ID | free | 7 days, refreshed by the server |
| `zsign` on Linux with an Apple Developer certificate and a `.mobileprovision` | $99/year | a year |
| TrollStore, where the device's iOS version supports it | free | permanent, unsigned |

## Commands

| Command | What it does |
| --- | --- |
| `devices` | list the devices usbmuxd knows, USB and Wi-Fi |
| `devmode [--enable]` | Developer Mode status, or turn it on (restarts the device) |
| `info [--out FILE]` | hardware and OS as JSON: the record of which device a number came from |
| `install IPA` | install a signed IPA (`apps install --developer`) |
| `launch [--stream] [--env K=V ...]` | start the app; `--env HORIZON_PACK_DIAG=1` reaches the game |
| `screenshot OUT.png` | the screen as it is |
| `log [--seconds N] [--pid PID]` | the unified log as NDJSON |
| `fps [--seconds N]` | the presented Core Animation frame rate, one sample a second |
| `gpu [--seconds N]` | GPU performance samples |
| `sysmon [--seconds N]` | per-process CPU and memory |
| `uninstall` | remove the app and its data |
| `measure [--seconds N] [--env ...]` | one session, summarised and zipped |

`--udid` picks a device when several are connected; `--bundle` picks the app
(`dev.neosay.horizon` by default).

## What `measure` gives back

One directory, and a zip beside it:

| File | Holds |
| --- | --- |
| `device.json` | model, chip, iOS version, kernel |
| `fps.ndjson` | the presented frame rate, once a second |
| `gpu.ndjson` | GPU samples for the same window |
| `sysmon.ndjson` | CPU and memory per process |
| `log.ndjson` | the unified log |
| `before.png`, `after.png` | the screen before and after the run |
| `summary.md`, `summary.json` | the frame-rate series (min, p50, mean, max) and the GPU series |

```sh
python3 tools/izon_device.py measure --seconds 120 --env HORIZON_PACK_DIAG=1
# presented frame rate: n=120 min=58.9 p50=60.0 mean=59.7 max=60.1
```

The frame rate is the display's, not the app's guess, which is what separates a real
presented rate from an FPS counter.

## What stays on macOS

| Xcode has | Here |
| --- | --- |
| GPU frame debugger (one frame, every shader and resource) | nothing; the app's own `MTLCounterSampleBuffer` pass timings are the substitute |
| Metal System Trace template | `core-profile-session` (kernel events and stacks) plus `gpu` and `fps`, recorded together |
| View Debugger | `screenshot` |

`measure` writes that sentence into its summary, so a report never claims a trace it does not
have.

## What a device session can and cannot settle

| Question | Settled by |
| --- | --- |
| Is the display presenting 120 frames a second, or 60 with a 120 counter? | `fps`, and the app logging `presentedTime` |
| Does a frame-generation pass add GPU time? | `gpu` samples, and the app's pass timings |
| Does the frame rate collapse after ten minutes (thermal)? | `measure --seconds 900`, `sysmon`, `devmode`'s thermal state |
| Does the app log an error when a feature fails to start? | `log` |
| Is the generated picture free of ghosting and warping? | **a person looking at it**; frames can be captured and compared, taste cannot |
| Is input latency acceptable? | **a person playing**; the harness records pacing, not the hand |

## The loop this makes possible

```sh
gh workflow run ios.yml --ref <branch>          # build the IPA on a macOS runner
gh run download <run> -n IZON-ios-unsigned-<n>  # or take it from the release
python3 tools/izon_device.py install IZON-unsigned.ipa
python3 tools/izon_device.py measure --seconds 120
```

A round trip is the workflow's ~14 minutes plus the session. A Mac shortens the build; it
does not change what the device reports.
