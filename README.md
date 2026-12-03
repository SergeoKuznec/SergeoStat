# SergeoStat

A tiny macOS system monitor that lives around the MacBook notch. CPU, GPU and RAM are always visible; hover to see which process is eating them.

![Compact bar around the notch](docs/notch.png)

![Expanded panel](docs/expanded.png)

*Screenshots use demo data.*

## Features

- Compact bar on every display: `CPU %`, `GPU %`, `RAM used/total`. Without a notch it is a small pill at the top centre.
- Hover to expand, click to pin. Two-minute CPU/GPU/RAM history, per-core load, memory breakdown, swap, memory pressure, thermal state, network, disk, load average, uptime, battery.
- Top 5 processes by RAM, CPU and GPU. Click a row to open Activity Monitor.
- Vertical and wide panel layouts.
- Warning colours under load. In a critical state (critical memory pressure, serious thermal state, or CPU above 85% on average) the bar wobbles and puffs up every few seconds. The wobble respects *Reduce motion*.
- Native AppKit + SwiftUI, no third-party dependencies, no network connections, no `sudo`.

## Requirements

- Apple Silicon Mac (the release build is `arm64` only and does not run on Intel)
- macOS 14 or later (developed and tested on one Mac running macOS 27.2)

Building from source on an Intel Mac has not been tried.

## Install

1. Download the zip from [Releases](../../releases), unzip it and move `SergeoStat.app` to Applications.
2. Open it. The app is not signed with an Apple Developer ID or notarized, so macOS will block the first launch: go to **System Settings → Privacy & Security** and choose **Open Anyway**.
3. Right-click the bar and enable **Launch at login** if you want it.

The app has no Dock icon. Quit it from the right-click menu.

## Build from source

Needs the Swift 6 toolchain (Xcode).

```sh
./build.sh            # builds build/SergeoStat.app
./build.sh install    # also copies it to ~/Applications and opens it
```

`./build.sh install` does not restart a copy that is already running; quit it first.

Developer flags of `build/SergeoStat.app/Contents/MacOS/SergeoStat`:

| Flag | What it does |
|---|---|
| `--dump` | collects real metrics once and prints JSON (includes process names) |
| `--snapshot <dir>` | renders the UI with demo data to PNG files |
| `--demo-shake` | runs the app with the critical-state wobble always on |
| `--login-status`, `--enable-login` | check or enable launch at login |

## Notes on the numbers

- System CPU: 100% means all cores. Process CPU: 100% means one core.
- RAM used = app memory + wired + compressed.
- Per-process memory is `phys_footprint` where permitted, otherwise the value from `top` (marked `≈` when stale) or approximate RSS.
- Per-process GPU relies on undocumented IOKit driver properties. Treat it as an estimate: the sum may not match total GPU utilisation.
- Processes are read with `/bin/ps` and `/usr/bin/top`; `top` runs only while the panel is open.

## License

[MIT](LICENSE)
