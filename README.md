# SergeoStat

<img src="docs/icon.png" width="128" alt="SergeoStat icon: two eyes looking down from under a notch">

A tiny macOS system monitor that lives around the MacBook notch. CPU, GPU and RAM are always visible; rest the pointer on them to see which process is eating them.

![Compact bar around the notch](docs/notch.png)

![Flared bar style](docs/flared.png)

![Expanded panel](docs/expanded.png)

![Wide layout](docs/wide.png)

*Screenshots use demo data.*

## Features

- A new installation starts with the white glass bar, the wide panel opening after half a second, a compact, fitted and dynamic bar on the built-in screen, temperature and watts in the bar, AI limits in the panel, device batteries and warnings on. The dynamic part waits until you allow it under Accessibility: SergeoStat asks at launch, and *Main display* → *Allow in Accessibility…* leads there. Everything can be changed in the right-click menu, and updating keeps your settings.
- Compact bar on every display: `CPU %`, `GPU %`, `RAM used/total`. Without a notch it is a small pill at the top centre.
- Rest the pointer on the bar for a second to expand (so that passing by opens nothing), or click to open at once. The wait is yours to choose in the menu: *Open panel on hover* → immediately, after 0.5, 1 or 2 seconds. The panel closes half a second after the pointer leaves it; the pin in the panel keeps it open. The panel, like every other popup, leaves the bar as a drop: a bulge swells on the bar's lower edge, stretches, the neck snaps and the panel comes to rest a little way under the bar, with a light shadow around it so its edge shows on a white background; closing runs the same backwards. With *Reduce motion* on, popups simply appear. Two-minute CPU/GPU/RAM history, per-core load, memory breakdown, swap, memory pressure, thermal state, network, free and total disk space, load average, uptime, battery charge, and watts: what the charger delivers (with its rating) and what the Mac uses.
- Top 5 processes by RAM, CPU and GPU. Click a row to open Activity Monitor. Point at a row and click the cross to close that process, after a confirmation (the lists stand still while the cursor is on a row); if it is still running a few seconds later, you are offered to force it. The cross is not offered for processes of other users, `WindowServer`, `loginwindow`, `launchd`, `kernel_task` or SergeoStat itself.
- Vertical and wide panel layouts.
- Two bar styles (right-click → *Bar style*): standard, or flared with curved wings flowing into the screen edge.
- Bar colour (right-click → *Bar color*): black, graphite, navy, blue, green, burgundy, purple, or one of three glasses, a tinted blur of what is behind: *Glass* (dark and dense), *Glass edge* (see-through dark frost with a thin lit edge and glare) and *Glass white* (see-through matte frost, with dark text whatever the text colour; the bar has no edge or glow, so it reads as part of the menu bar). *Bar color → Opacity* is a slider from 10 to 100% for the chosen colour, each colour keeping its own value; any see-through colour gets frosted glass behind it. With a see-through background the panel fades in instead of sliding. It paints the whole bar, the flared wings and the panel. On a notched Mac the hardware notch itself stays black.
- *Main display* (right-click) holds settings for the Mac's built-in screen:
  - *Black design*: it stays black, to match its notch, and other monitors use the chosen bar colour. Unticked, all screens look the same.
  - *Fitted bar*: beside the notch, each side of the bar is only as wide as what it shows, with no empty space, and the folder sign moves to the shorter side. Screens without a notch are fitted already.
  - *Compact bar*: readings closer together, parted by pale upright lines, and narrower wings in the flared style.
  - *Dynamic bar* (glides there in about a second): the bar keeps off the menus of the app in front. Beside a notch the readings move across it, keeping their order; without a notch the whole bar steps to the right. When there is not room enough, it covers the icons on the right rather than the menus. It moves on the built-in screen, or on the main monitor of a Mac that has none. While the bar stands aside, a `<<` sign at its end brings it back for five seconds, so that the icons under it can be reached; a ring in the sign's place counts them down, and a click on it starts over. macOS shows menu positions only to apps allowed under *Privacy & Security → Accessibility*, so ticking it asks for that. SergeoStat reads nothing but where the menu titles stand. [If the bar does not move](#the-dynamic-bar-does-not-move).
  - *Bar only on this screen*: no bar on other monitors. With the lid closed it moves to the main display.
- Text colour (right-click → *Text color*): white by default, or light gray, green, mint, cyan, blue, lavender.
- Text size in the bar (right-click → *Text size in bar*): small, normal (the default) or large. The bar keeps its height and gets wider or narrower.
- Arrow to reach covered icons (right-click the bar → the same submenu as *Dynamic bar* → *Arrow to reach covered icons*; screens with a notch, on by default): a `«` at the right end of the bar while the bar covers an icon (without the Accessibility permission it cannot tell, and the sign is always there). Click it and the readings move left of the notch for five seconds, leaving the menu bar icons on the right free. With the Accessibility permission (the one *Dynamic bar* asks for) the bar goes only as far as the leftmost icon; without it, all the way. It stays away while the pointer is over them.
- Speed check under the network readings: *Check speed* measures download and upload with macOS's `networkQuality` and shows the last result with its time. If the panel is closed when the check ends, the bar wobbles once and a bubble with the result drops from the right end of the bar and stays for five seconds with a ring counting down; click it to fold it all back sooner. The same bubble comes when the 5 hour limit or the weekly (or monthly) one of Claude, Codex, Kimi or Agy passes 90, 95, 99 and 100% used; *Turn off alarms* in the AI limits menu silences them. Download is measured first and shows at once, then upload; each takes about 15 seconds. It transfers a lot of data (more on a faster line), so avoid it on a metered connection.
- Ping and trace: the thin *Ping / trace* row under the speed check opens the same kind of bubble, with a field for an IP address or a name and buttons *Ping* and *Trace*. The answer arrives in it line by line, using macOS's own `ping` and `traceroute` (no password needed). The bubble grows down with the answer, up to half the height of the screen, and then scrolls. It stays until you close it with the cross; *Stop* ends a running check, and a check never runs longer than a minute.
- Demo (right-click menu): a short tour of what the bar can do, about a minute. It goes through the bar colours and both styles, switches on the optional readings, opens the panel vertical and then wide, and ends with the bubbles (speed test result, AI limit, ping and trace). Your own settings are put away first and come back at the end; *Stop demo* in the same place ends it at once, and if the app is quit or crashes during the tour, the next launch puts the settings back.
- Optional watts the Mac is using, next to RAM in the bar (right-click → *Power use in bar (watts)*). It widens the bar a little. Not shown on Macs that report no power figure, such as desktops without a battery.
- Extras (right-click → *Extras*), chosen one by one. In the bar they come after the main readings, smaller and fainter.
  - *AI limits*: how much of your Claude, Codex, Kimi and Agy (Google Antigravity) subscription limits is used, in the panel and, if you like, on the bar: *Also in bar* on every screen, or *Also in bar, other monitors only* on every screen but the built-in one. Each of the four has its own tick in the same submenu: unticked, it is off the bar and out of the panel, and SergeoStat does not ask it. A ring around each logo shows what is left of the 5 hour window: a full green circle when nothing is used, eaten by a grey stripe that runs with the clock, the rest orange from 90%; the percentage used and the time it resets stand beside it. When a limit is used up, the logo fades, the card counts down to its return (*back in 2 h 15 min*; if the week is used up too, to the later of the two) and green comes back against the clock, the circle closing when the limit is back. An arrowhead shows which way the moving stripe goes. The green can be changed to mint, blue or white (*AI limits* → *Ring color*); the short bar below is the week (for Kimi the month, or the week if that is closer to running out). Claude's figures come from your installed `claude` tool (`/usage`, no model call, asked every five minutes), Codex's from your installed `codex` tool, asked every five minutes (no model call), and between those, or without the tool, from the records Codex keeps on this Mac, which are only as fresh as your last use of Codex here (older records that Codex has compressed are read only if `zstd` is installed, for example with Homebrew). Kimi's come from your installed Kimi Code tool, asked every ten minutes: its local server is started for about two seconds (reachable from this Mac only, about 400 MB of memory while it runs), asked and stopped. Agy's come from Antigravity's command line tool `agy` (`agy usage`, no model call, asked every ten minutes); the card shows the limits of its Gemini models. With four services the cards stand two by two. If there are several copies of `claude`, each is tried. If Claude gives no figures, its card says why (for example *not signed in* or *update Claude Code*). Only what your Mac has is shown: Claude needs the Claude Code command line tool (the desktop app alone is not enough), Codex its own records, Kimi the Kimi Code tool, Agy the `agy` tool. SergeoStat reads no account keys or passwords. [Setting up and what the card messages mean](#ai-limits-what-each-mac-needs).
  - *Folder shortcuts*: up to six folders in the panel, under the RAM details. Add them with *Add folder…* in the menu or *+ Add folder* in the panel (a third row appears once four places are full); a click opens the folder in Finder. One of them can also sit on the bar: *Show in bar* puts a folder sign left of CPU.
  - *Timer*: 5, 10, 15, 20, 30, 40, 45 or 60 minutes, or *Custom…* (1 to 1440 minutes). *Show in bar* counts down in the bar; *Show in bubble* keeps the time in a small bubble under the right end of the bar, with a light shadow under it. Only the window you work in counts as being in the way: if it covers that place, the bubble moves to the left end of the bar, and if it covers that too (or the panel is open there), to the bottom right corner of the screen. In the corner the bubble rises about 2 cm while the pointer rests on it, so what lies under it (the clock and language buttons of a remote desktop, say) can be reached, and drops back when the pointer leaves; or drag it anywhere with the mouse, and it stays there until a place beside the bar is free, then flies back at once. The bubble always has the colour of the bar (black on a built-in screen kept black), also when you change the colour while it runs. When the time is up the bubble swells slightly and settles three times, slowly. When a better place is free again it flies back. At the end the bar wobbles three times and says *Time!* until you point at it (or for five minutes); the chip shows *Time!*; its cross stops the timer. At the end it also sounds, three times in step with the bubble. The *Timer* row at the foot of the panel, beside the speed check and ping / trace, opens a bubble, hanging from the right end of the bar, where you pick the minutes (or type your own) and press *Start*.
  - *Keep Mac awake*: for an hour or until you turn it off, with a cup in the bar. It holds off idle sleep of the Mac and the display; closing the lid still sleeps. Quitting SergeoStat ends it.
  - *Chip temperature in bar*: the hottest sensor on the chip. The panel always shows it under the CPU details; this adds it to the bar, and *Chip temperature in bar, other monitors only* adds it to every bar but the one on the built-in screen. CPU and GPU share one chip, so there is one figure for both. While the Mac's fans work hard (well above their idle speed), a small turning fan appears beside it. Apple has no public API for it, so a future macOS or chip may stop reporting it.
  - *Network speed in bar*: download and upload right now, in bytes per second.
  - *Free disk space in bar*: free and total space of the startup disk, such as `209.2/863 GB`, beside RAM. Off until you turn it on. *Free disk space in bar, other monitors only* adds it to every bar but the one on the built-in screen.
  - *Device batteries*: keyboard, mouse, trackpad and headphones that report their charge, listed in the panel. At 15% or less the bar shows a battery sign, and with *No alerts* off it also wobbles once.
  - *Busiest apps in the last hour*: average CPU and peak memory per app, in the panel. It starts counting when you turn it on, is kept in memory only, and misses processes that live a few seconds.
- Sounds: each kind of notice has a sound of its own, chosen or turned off under *Extras → Sounds*, and in the menu where the thing itself is set (*Timer → Sound at the end*, *AI limits → Sound on alarms*, *Sound for process name*, *Sound on low device battery*). The timer end sounds three times, in step with the three beats of the bubble: it has the short *Notification* sound that comes with the app. A speed check result, an AI limit, the name of a heavy process and a low device battery sound once each, with a small bell (*Glass*). Every choice is one of: Notification, Glass, Hero, Ping, Bottle, Submarine, Tink, Purr, Pop, Blow, Frog, the sharper Funk, Morse, Sosumi and Basso, or no sound. A choice plays once so you can hear it. The sound goes to the output device chosen in the system and is silent when the Mac is muted. The wobble of a warning under load makes no sound.
- Quiet if you like (right-click → *No alerts*): the bar keeps its colours and does not move, apart from the wobbles you ask for: after a speed check or a timer. The warning wobble and tint and the process name in the bar work only with *No alerts* turned off.
- Optional name of the heaviest process during a warning (right-click → *Process name on warnings (bubble)*): when a warning begins or gets worse, a bubble rolls out of the bar with the name and its figure (`Chrome · 87% CPU`, or its memory when memory is the trouble). `WindowServer` and `kernel_task` are never named, since they cannot be quit. Off by default. The bar itself is not widened.
- Warnings under load: the bar keeps its text colour. When a state turns critical (critical memory pressure, serious thermal state, or CPU above 85% on average) it wobbles and puffs up once, and not again until a minute has passed without it. The panel tints the *Thermal* value. The wobble respects *Reduce motion*.
- Full-screen windows and remote desktops: on a monitor other than the built-in screen (which has its notch), the bar slides up out of sight while the window you work in covers the whole screen, and slides back down when you leave it. While Microsoft Remote Desktop (Windows App), a virtual machine (Parallels, VMware Fusion, UTM, VirtualBox), Screen Sharing, TeamViewer, AnyDesk or Citrix is in front and its window reaches the bar, it does so on every screen, the built-in one too, so the bar does not cover the controls at the top of that window. *Slide up over full-screen windows* in the right-click menu turns this off; *Also over …* adds the app you used last (for the built-in screen).
- Updates: shortly after launch and every six hours the app asks GitHub for the latest release, and an update always installs that latest version straight away, however many releases you skipped (there is no step-by-step chain; if several come out within hours, each check simply finds the newest one). A new one is announced once and stays in the right-click menu (*Update to …*); with your click the app downloads it, checks the project's signature, replaces itself and restarts. *Check for updates automatically* turns the checking off. With *Install updates automatically* (off unless you tick it) a new version installs itself and restarts the app without asking, at a moment it is not in use: the panel closed, no timer, speed check or *Keep Mac awake* running. A restart starts *Busiest apps* counting afresh.
- Native AppKit + SwiftUI, no third-party dependencies, no `sudo`. It connects to the network only for that update check and download (GitHub) and for a speed check you start yourself (Apple).

## The dynamic bar does not move

It needs the *Accessibility* permission to know where the menus are. SergeoStat asks for it at launch.

1. Choose **Open Settings** in that question, or right-click the bar → **Main display** → **Allow in Accessibility…**.
2. Turn **SergeoStat** on in the list.
3. Switch to another app and keep the pointer off the bar. The menu should now say **Dynamic bar: sees the menus**.

The bar moves only when the menus of the app in front would be under it.

Releases before 3.0 were signed differently every time, so macOS took each update for a new app and an old entry in the list stopped counting. From 3.0 on all releases carry one signature, and the permission stays through updates. If you are on 3.0 and the list shows SergeoStat as on while the bar stands still, remove it with **−** and add it again; later versions clear such an entry themselves.

## AI limits: what each Mac needs

Turn it on with right-click → *Extras → AI limits → Show in panel*. SergeoStat shows only what the command line tools **on that Mac** can tell it, so every Mac needs its own setup, and the tools have to be **up to date**: an old version may not be able to report its limits at all. Signing in to a desktop app is not enough for Claude.

| Service | What must be there | Sign in (in Terminal) | Update |
|---|---|---|---|
| Claude | Claude Code command line tool (`curl -fsSL https://claude.ai/install.sh \| bash`) | `claude auth login` | `claude update` |
| Codex | Codex, used at least once on this Mac | `codex login` | `codex update` |
| Kimi | Kimi Code command line tool | `kimi login` | `kimi upgrade` |
| Agy | Antigravity command line tool | run `agy` and sign in | `agy update` |

A subscription is needed: an API key has no plan limits to show. Only services found on the Mac get a card.

**When a card shows a dash**

| Under the Claude card | What to do |
|---|---|
| *not signed in* | `claude auth login` |
| *update Claude Code* | `claude update`, then check `claude --version`. If the number does not change, run the install command from the table above again. |
| *no plan limits* | Claude Code is signed in with something other than a Claude subscription. |
| *no figures* | Update Claude Code and try again. |

For example, Claude Code 2.1.71 answers the limit question with `Unknown skill: usage`; 2.1.337 gives the figures. If you have more than one copy (`whence -a claude`), SergeoStat tries each of those in `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin` and `~/.claude/local`.

Without the `codex` command line tool, or when it cannot be asked (offline, signed out), Codex figures are as fresh as your last use of Codex on this Mac. Records it has compressed (after about a week) are read only with `zstd` installed (`brew install zstd`).

After a fix, Claude shows within five minutes, Kimi and Agy within ten (Agy without figures within about a minute once you have used `agy`, for example to sign in); restarting SergeoStat asks at once, and so does turning *AI limits* off and on again (after any reading already under way).

## Requirements

- Apple Silicon Mac (the release build is `arm64` only and does not run on Intel)
- macOS 14 or later (developed and tested on one Mac running macOS 27.2)

Building from source on an Intel Mac has not been tried.

## Install

1. Download the zip from [Releases](../../releases), unzip it and move `SergeoStat.app` to Applications.
2. Open it. The app is not signed with an Apple Developer ID or notarized, so macOS will block the first launch: go to **System Settings → Privacy & Security** and choose **Open Anyway**.
3. Right-click the bar and enable **Launch at login** if you want it.
4. Allow SergeoStat under **Accessibility** when it asks, or the dynamic bar stands still: [The dynamic bar does not move](#the-dynamic-bar-does-not-move).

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

### Releasing

Installed copies update themselves only from a release tagged `vX.Y` that carries both `SergeoStat-X.Y-arm64.zip` and its signature:

```sh
ditto -c -k --norsrc --noextattr --noacl --keepParent build/SergeoStat.app release/SergeoStat-X.Y-arm64.zip
swift tools/release-sign.swift sign release/SergeoStat-X.Y-arm64.zip
```

Releases are code signed with a certificate named *SergeoStat Release* in the maintainer's keychain; `build.sh` uses it when it is there and signs ad hoc otherwise. macOS ties permissions such as Accessibility to that certificate, so a release built without it would make every user grant them again: check that `codesign -d -r- build/SergeoStat.app` names `certificate leaf`, not `cdhash`.

The signing key for updates lives in the maintainer's keychain. A fork needs its own key (`swift tools/release-sign.swift keygen`), put into `Updater.swift` together with the fork's repository address.

## Notes on the numbers

- System CPU: 100% means all cores. Process CPU: 100% means one core.
- RAM used = app memory + wired + compressed.
- Per-process memory is `phys_footprint` where permitted, otherwise the value from `top` (marked `≈` when stale) or approximate RSS.
- GPU relies on undocumented IOKit driver properties, so treat it as an estimate. Total GPU load is the sum of the per-process GPU time over the last interval, capped at 100%. If the driver offers no per-process counters, the total falls back to `Device Utilization %`. Work done by processes that live shorter than a couple of seconds is mostly missed, and on a Mac with several GPUs their loads are added together.
- Processes are read with `/bin/ps` and `/usr/bin/top`; `top` runs only while the panel is open.

## Contact

[kuznecovs@rpinfra.lv](mailto:kuznecovs@rpinfra.lv)

## License

[MIT](LICENSE)
