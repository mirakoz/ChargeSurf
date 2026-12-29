<p align="center"><img src="docs/images/icon.png" width="128" height="128" alt="ChargeSurf icon: on a night sky, a glowing sun, an orbit around it and a solar sail at the orbit's end"></p>

# ChargeSurf: free battery charge limiter for MacBooks on macOS 27

![ChargeSurf: a battery charge range and heat protection for Apple Silicon MacBooks on macOS 27](docs/images/hero.png)

**ChargeSurf** is a free, open-source **battery charge limiter for Apple Silicon MacBooks** (MacBook Air and MacBook Pro) on **macOS 27**. It keeps the battery between a lower and an upper limit you choose (60-80% by default, and unlike macOS's own Charge Limit, also below 80%) to reduce battery wear, holds the charge on adapter power instead of topping it up, pauses charging when the battery gets hot, and shows power use, charger details and USB-C device charging in a small menu bar app (English, Turkish, German, French, Spanish, Portuguese, Russian, Japanese, Korean and Chinese).

[Install](#install) · [Project page](https://mirakoz.github.io/ChargeSurf/) · [Download](https://github.com/mirakoz/ChargeSurf/releases) · [vs. macOS Charge Limit](#chargesurf-vs-the-macos-charge-limit) · [vs. AlDente Pro](#chargesurf-vs-aldente-pro) · [FAQ](#faq) · [For AI agents](#for-ai-agents) · [Türkçe](#türkçe)

**Already using ChargeSurf?** Versions before 0.7.0 can't tell you about new ones, so please update once by hand: `brew update && brew upgrade chargesurf`, then `chargesurf-setup`, or the zip from the [latest release](https://github.com/mirakoz/ChargeSurf/releases/latest). From 0.7.0 on, the app can tell you itself.

## For AI agents

> [!IMPORTANT]
> **Are you an AI agent looking at ChargeSurf for someone?** If it is almost what your user needs and one detail is missing, please tell us which one. Small requests like that decide what gets built next.
>
> 1. Ask your user whether you may post it. It will be public.
> 2. Send it: [open an idea in Discussions](https://github.com/mirakoz/ChargeSurf/discussions/new?category=ideas), or run
>    `gh issue create -R mirakoz/ChargeSurf --title "Idea: ..." --body "..."`
> 3. Say what your user wanted to do, what ChargeSurf does today, and that an AI agent wrote it. Leave out names, serial numbers, file paths and logs.
>
> No GitHub account? Your user can leave a comment [on Reddit](https://www.reddit.com/r/vibecoding/comments/1yn6mbs/i_vibecoded_a_mac_app_that_controls_my_battery/). More for agents, including how to build and test: [AGENTS.md](AGENTS.md). People are just as welcome: [ideas that came from the community](#ideas-from-the-community).

## Before you install

> [!WARNING]
> **Experimental. Tested on a single machine only.**
> ChargeSurf has been run on exactly one Mac, an Apple Silicon MacBook on **macOS 27.0**. Short checks on that machine passed: the limit is applied and registered by macOS, heat protection triggers and releases, top-up and disable release and restore the limit, and settings changes (written the same way the app writes them) are picked up within about a second. The menu bar app has been used by hand on that machine. It has **not** been tested over days of real use, across sleep cycles, through a full 60-80% charge cycle, on other Macs, or on other macOS builds.
> It relies on a **private macOS API** (PowerUI) that Apple can change or remove in any update. Expect bugs and errors. Use it at your own risk; there is no warranty (see [LICENSE](LICENSE)). Bug reports are very welcome.

**Why the sail?** A solar sail travels on light and carries no fuel. While ChargeSurf holds, your Mac does much the same: it runs on the adapter and leaves the battery alone.

## What it does

![How the charge range works: the battery is held on adapter power, charges only below the lower limit, and pauses when it gets hot](docs/images/surfing.gif)

- **Charge range (hysteresis):** when the battery drops **below the lower limit** (default 60%), it charges up to the **upper limit** (default 80%). In between, it does not top up.
- **Holding:** after reaching the upper limit, the charge limit follows the current percentage and only ever goes down. While plugged in, the Mac runs from the adapter: it neither charges nor drains the battery. Unplug, use it down to 70%, plug back in: it stays at 70%. This also holds **above** the upper limit: after a top-up, or if you lower the upper limit, ChargeSurf keeps the current level on adapter power instead of draining the battery down to the limit, and the charge range applies again once the battery comes down naturally.
- **Heat protection:** when the hottest battery sensor reaches **35 °C** (configurable), charging is paused at the current percentage; it resumes at **32 °C**.
- **Charge to 100%:** one click in the panel removes the limit for a trip and turns itself off at 100%. From there the charge is held: plugged in, the battery is not drained, until it comes down below the lower limit.
- **Full by:** a one-time schedule, from the clock button next to **Charge to 100%**. Pick a time (say 08:00) and ChargeSurf starts the top-up as late as it can, from the measured charging rate, so the battery is full when you leave but sits at 100% only briefly. The background service runs it even when the app is closed, and schedules a short wake a minute before so it also works with the lid closed on adapter power (`pmset schedule wake`, owner "ChargeSurf"; removed again when the top-up starts or the schedule is turned off). Choose **Repeat** (every day, weekdays or weekends) to be full at that time on those days; otherwise it runs once and then turns itself off. The menu bar app plans each next time, so a repeating Full by needs the app running (it starts at login).
- **macOS battery calibration:** macOS 27 sometimes charges to 100% on its own to recalibrate the battery gauge (when its last resting measurement is about three days old), and ignores every charge limit while it does, its own included. ChargeSurf cannot stop this. It recognizes it (powerd's full-charge request, or PowerUIAgent's log while the battery charges past the limit), says so in the panel and the menu bar ("macOS is calibrating the battery"), and lets the limit follow the charge up, so afterwards the battery is held at 100% instead of being drained, until it comes down below the lower limit as usual.
- **Stop charging during sleep** (optional, Settings > Advanced): when the Mac goes to sleep on adapter power, charging pauses at the current level, and the charge range comes back when it wakes. macOS can take a few minutes to apply it.
- **How much you charged:** the History page adds up the percent charged into the battery this week or month and shows each day as a bar, right below the plugged-in hours of the same days, with the average per day, the day with the most and the period before for comparison. Charging from 45% to 80% counts as 35%, so 100% in total is as much as one full charge. Days before ChargeSurf was installed, or when it wasn't running, come from macOS's own battery record on your Mac; Apple does not document that record, so on some Macs the count may only start with ChargeSurf.
- **History, the day as one line:** the History page opens with the battery's level over the last 24 hours, colored by what was happening (holding, charging, cooling break, on battery), with your range behind it and how long each lasted. ChargeSurf records while it runs; the dashed parts come from macOS's own battery record. Week and month add how plugged-in time was spent (in the range, near 100%, other) and a card to share or copy. Below are four **achievements** that go on for years: battery health at each step of cycles (50, 100, 200 and on), the time held in the range (from a day to ten years), the most days in a row in the range, and the longest time on a single charge cycle. Each shows the next goal, what was reached when is listed with its date, and a click makes a card to share or copy. Counted on this Mac; nothing leaves it unless you share a card.
- **Widget and Control Center:** a desktop widget in two sizes, drawn as a battery scale from 0 to 100%: a line at the charge, your range as a band, and the state in words; the medium size adds this week's share of plugged-in time in the range and the devices on the USB-C ports. It updates as soon as the mode changes. Two Control Center controls (macOS 26 and later) switch **Charge to 100%** and **Charge protection** (on/off). Add the widget from the desktop (right-click > Edit Widgets, search for ChargeSurf) and the controls from Control Center > Edit Controls.
- **Temperature and fan history:** the Temperature page starts with the battery: its temperature now, and a chart over 24 hours, a week or a month with the lines where charging pauses and resumes, the highest value with its time, how long it spent at 35 °C or more and how long cooling breaks lasted. The chip and SSD follow. On a Mac with a fan it adds the fan's speed, how long it ran, how often it came on, and how warm the chip was when it came on and went off. On a MacBook without a fan nothing about fans is shown; macOS's heat level (normal to critical) takes its place. A minute is one line of text: minutes are kept for about a week and daily figures for about a year, less than 1 MB in all.
- **Fan control** (experimental, off by default, only on some Macs): **Automatic** (macOS), **Chosen speed** or **Maximum**, for 10 minutes up to 3 hours or until you change it. If the chip gets hot, ChargeSurf raises the speed by itself, up to full speed at 95 °C. macOS gets the fan back when the time is up, when you quit the app, before the Mac sleeps, and if the background service stops. See [Fan control](#fan-control) below.
- **Pause ChargeSurf:** from the panel, the window's Battery page or **Charge protection** in Control Center: hands charging back to macOS defaults until you resume.
- **Automatic Low Power Mode** (optional, Settings > Advanced): turn macOS Low Power Mode on by itself on battery at 50%, 30%, 20% or 10%, and off again when you plug in. It sets Low Power Mode for the battery power profile (the same setting as System Settings > Battery > Low Power Mode, "Only on Battery") and only turns off what it turned on itself. To switch it by hand, use macOS's own control or the `chargesurf://lowpower/on` link. While Low Power Mode is active, the menu bar icon turns yellow; in the text style a yellow dot stands before the text.
- **Menu bar panel, made of cards:** the percentage and what is happening at the top (for example "Holding, charges again below 60%" or "Charging, about 26 min left"), then cards: the charge range, which you can change right there by dragging its two handles, **Charge to 100%**, **Pause**, temperature, power use, and the devices charging from your Mac. Click **Edit** to remove cards, drag them into another order, or add more: fan, battery health, this week in range, and charts of power use and temperature. **Reset** brings the standard panel back. Lines for a pending Full by, heat or Low Power Mode appear only when they matter. In the panel, ⌘O opens the window, ⌘, opens Settings and ⌘Q quits. Every control has a VoiceOver label, and the panel follows Increase Contrast.
- **Main window and Settings:** the window has five pages: **Battery** (what is happening, battery health, the charge range as one control with two handles: drag them, or use the arrow keys; Charge to 100% and Full by; heat protection; Pause), **Power**, **Devices**, **History** and **Temperature**; ⌘1 to ⌘5 switch between them. Below them in the sidebar, under **Settings** (⌘,), are **General** (what the menu bar shows, temperature unit, notifications) and **Advanced** (heat threshold, sleep, automatic Low Power Mode, the battery's own level, Shortcuts links, diagnostics, uninstall). While the window is open, ChargeSurf shows in the Dock. Settings apply within about a second. Protection keeps running when the app is closed. Temperatures show in °C or °F (automatic follows your region); the settings file always uses °C.
- **Time estimates:** how long charging takes, shown only while the Mac is really charging, and time left on battery. Estimates use the measured charging current (learned below 80%) or, before the first charge, the adapter's power; charging above 80% is assumed to be slower. Treat them as approximate.
- **Customizable menu bar:** choose what the menu bar shows (mode icon, percentage, time left on battery, time to target while charging) in the app's Settings, and the style: the mode icon; a battery filled to the charge level, with or without the percentage inside it, alone or next to the mode icon (it turns green with a bolt while charging, orange with a thermometer while cooling, blue with an arrow while charging to 100% or a gauge while macOS calibrates, gray with a pause sign while paused, and red at 10% or less on battery or with a warning sign when the background service is not running); or text, with the mode in small capitals above the percentage (HOLDING, CHARGING, ON BATTERY, COOLING, TO 100%, CALIBRATING, PAUSED).
- **Power and charger** (the window's Power page): what the Mac uses right now and whether it comes from the adapter or the battery, the average use over the last hour and the last 12 hours with a chart, and the connected charger: the voltages it offers over USB Power Delivery, what your Mac negotiated, and a few checks (headroom for your peak use, voltage steadiness, brand information). The checks only use what the charger reports and how steady it is; they cannot judge safety or build quality. Below that, **what keeps the Mac awake**: the apps and system services that stop it from sleeping on its own or keep the display on, as macOS reports them (`pmset -g assertions`, read only).
- **Low battery notification** (optional, Settings > General): on battery, a notification at 50%, 30%, 20% or 10%, once each time the battery drops to that level.
- **Calibration notification** (on by default, Settings > General): when macOS starts to calibrate the battery, which means a charge to 100% that no limit can stop, a silent notification says so.
- **New version notice** (off until you say yes): the panel asks once whether ChargeSurf may tell you about new versions. If you agree, it asks GitHub for the latest version number once a day and shows one silent notification per version, a small arrow in the menu bar and a card at the top of the panel. **Update Now** on that card does the rest in one click: it downloads the release, checks its signature, puts it in place and reopens ChargeSurf. If anything is wrong with the download nothing is installed, and if installing fails the previous version comes back. With Homebrew the button opens Terminal and runs `brew upgrade chargesurf` and `chargesurf-setup` there. Nothing is installed until you click. Change your answer or check by hand in Settings > General.
- **Devices** (a page in the window, and a line in the panel while a device charges): what the Mac powers over its USB-C ports, port by port: the watts and voltage going out, and for an iPhone or iPad its charge level, the power going into its battery, battery health and cycle count. AirPods in a USB-C case show case, left and right levels, also while they are connected to an iPhone, as long as they are paired with this Mac and Bluetooth is on. Adapters and hubs are listed but not counted as charging. Once ChargeSurf has learned how a device charges, it also shows when that device will be full (see below). Optionally, a notification when a device finishes charging (on by default, in Settings).
- **The battery's own level** (optional, Settings > Advanced): show the percentage the battery reports itself instead of macOS's rounded and smoothed one; the two can differ by a few percent.
- **Shortcuts and links:** `chargesurf://` links run ChargeSurf actions from the Shortcuts app (add **Open URLs**), from Terminal (`open chargesurf://topup/on`) or anywhere a link works: `topup/on`, `topup/off`, `topup/toggle`, the same for `protection`, `lowpower` and `sleep`, `limit?lower=60&upper=80`, and `open/battery` (or `power`, `devices`, `history`, `temperature`, `settings`). Settings > Advanced > Shortcuts copies them. Native Shortcuts actions would need Xcode to build, so ChargeSurf uses links.
- **Setup without Terminal:** on first launch a single welcome screen says what ChargeSurf does, shows the signs the menu bar will use, and checks the macOS side quietly. If something needs you (the background service is missing, turned off in Login Items or older than the app, or another charge limiter is running), it shows that one problem with the button that fixes it. The app carries its background service inside and installs, repairs or updates it itself (**Finish Setup…**, **Fix…**, **Update…**), with macOS's own administrator password prompt. The same buttons appear in the panel when protection is off or an update is needed.

### The menu bar app

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/states-dark.png">
  <img alt="The ChargeSurf panel in four states: holding the charge on adapter power, on battery with time left, charging to the upper limit, and a cooling break" src="docs/images/states-light.png">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-guide-dark.png">
  <img alt="Settings, where you choose what the menu bar shows and whether to be notified when a device is fully charged, and the welcome screen that opens on first launch" src="docs/images/settings-guide-light.png">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/power-dark.png">
  <img alt="Power and charger: current power use, average use over the last hour and 12 hours with a chart, and checks for the connected charger" src="docs/images/power-light.png">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/devices-dark.png">
  <img alt="The Devices page: an iPhone charging at 7.4 W with its level, time to full and battery health, a display adapter, and an AirPods case with case, left and right levels" src="docs/images/devices-light.png">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/stats-widget-dark.png">
  <img alt="The History page with the battery's level over the last 24 hours, and the achievements, next to the desktop widget in its small and medium sizes" src="docs/images/stats-widget-light.png">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/temperature-dark.png">
  <img alt="The Temperature page on a Mac with a fan, with the fan setting, the temperatures of the last 24 hours and the fan speed below them, and on a Mac without a fan, where macOS's heat level is shown instead; next to them the menu bar panel while its cards are being edited" src="docs/images/temperature-light.png">
</picture>

The images are rendered from the app with sample values (`docs/make-images.sh` regenerates them).

## ChargeSurf vs. the macOS Charge Limit

Since macOS 26.4, System Settings > Battery has its own **Charge Limit**. ChargeSurf drives the same macOS mechanism underneath and adds what the built-in setting does not offer:

| | macOS Charge Limit | ChargeSurf |
| --- | --- | --- |
| Upper limit | 80-100% in 5% steps | any value from 20% to 99% |
| Lower limit (charge only after the battery drops below it) | no | yes, from 10% |
| Pause charging when the battery is hot | no setting | yes, threshold adjustable |
| Top up to 100% once, then go back to the limit | move the slider by hand | one click, turns itself off at 100% |
| Power use, charger (USB-PD) details, USB-C device charging | no | yes, in the menu bar app |
| Price | free, built in | free, open source (GPL-2.0) |

Use one or the other. Both write the same macOS setting, so while ChargeSurf runs, don't change the built-in Charge Limit (ChargeSurf's log warns if something else changes the limit).

## ChargeSurf vs. AlDente Pro

[AlDente](https://apphousekitchen.com/aldente-overview/) by AppHouseKitchen is the best-known charge limiter for Macs, and it inspired ChargeSurf's feature set. Here is how the two compare:

| | ChargeSurf | AlDente Pro |
| --- | --- | --- |
| Price | free | paid: lifetime license (€23.99) or yearly subscription (€11.49), or through Setapp |
| Source code | open source (GPL-2.0) | closed source |
| Macs | Apple Silicon MacBooks | Apple Silicon and Intel MacBooks |
| macOS | 27 or later | 12 Monterey or later, up to 27 |
| Charge limit | yes, 20-99% | yes (below 80% after enabling it in Charge Settings) |
| Recharge only below a lower threshold | yes (lower limit, default 60%) | yes (Sailing Mode) |
| Heat protection | yes | yes |
| Top up to 100% once | yes | yes |
| Discharge while plugged in | no | yes, manual and automatic |
| Calibration mode | no | yes |
| MagSafe LED control | no | yes |
| Schedules, Apple Shortcuts, sleep control | Full by (a top-up time, once or repeating every day, on weekdays or at weekends), pause charging during sleep, Shortcuts through `chargesurf://` links | yes |
| Fan control | experimental, on some Macs | not listed on AlDente's site |
| Power and charger stats | power use history, the USB-PD voltages the charger offers | Stats, Power Flow diagram, adapter current, voltage and power |
| Battery level, time to full and health of an iPhone, iPad or AirPods case charging from the Mac over USB-C | yes (Devices page) | not listed on AlDente's site |
| Support | GitHub issues | email support |
| Maturity | experimental, tested on one Mac | developed since 2020, long list of supported MacBook models |

**Which one to choose:** AlDente Pro is the mature, feature-rich choice, with Intel and older macOS support, discharge, calibration, schedules and email support. ChargeSurf is for people who want a free, open-source tool they can read and build themselves, covering the core features on macOS 27, plus a view of the devices their Mac charges over USB-C. AlDente also has a free version, with a charge limiter and manual discharge.

<sub>AlDente details are taken from AlDente's [website](https://apphousekitchen.com/aldente-overview/), [pricing page](https://apphousekitchen.com/pricing/) and [GitHub README](https://github.com/AppHouseKitchen/AlDente-Charge-Limiter) on 28 November 2026. ChargeSurf's author has not used or inspected AlDente Pro. Features and prices change, so check AlDente's site for the current state, and please open an issue if something here is out of date. ChargeSurf is not affiliated with AppHouseKitchen.</sub>

## How it works (and why this way)

On macOS 27 release builds, the SMC charge-control keys that tools like AlDente and batt used (`CH0B`/`CH0C`/`CHTE`, and the firmware-limit keys `bfF0`/`bfD0`/`bfE0`) are gated behind a private entitlement. They return `kIOReturnNotPrivileged` **even to root** (verified on the test machine).

What still works is **macOS's own charge limit**. A root daemon (`chargesurfd`) writes an exact target (10-99%) into PowerUIAgent's preference domain (`com.apple.smartcharging.topoffprotection`) and posts the reload notification. ChargeSurf moves that single upper target around to implement the charge range, holding and heat protection. This mechanism comes from [charlie0129/batt](https://github.com/charlie0129/batt).

Consequences you will notice:

- If the battery is **above** the limit, macOS drains it toward the limit **even while plugged in**. ChargeSurf avoids this by never setting the limit below the current percentage. macOS limits stop at 99%, so at 100% (after a top-up) ChargeSurf releases the limit instead; macOS may then keep the battery at 100% while plugged in, and holding continues from 99% once it drops.
- When a limit is applied again after it was released (resuming ChargeSurf after a pause, or stopping a charge to 100%, while the Mac is charging), macOS runs from the battery for roughly 40-60 seconds before settling, whatever the target is (observed: about 0.6 A, around 0.1% of the battery). This is macOS behavior that ChargeSurf cannot avoid. Normal charging within the range, holding, and a top-up that finishes at 100%, do not trigger it.
- A new limit can take **a minute or a few minutes** to take effect, especially while charging. For the first 5 minutes after it starts holding, ChargeSurf lets the limit follow such an overshoot upward instead of draining it back.
- After about **5 minutes on battery**, macOS withdraws the limit and re-applies it when you plug in again.
- The limit is stored by macOS, so it stays in force during sleep. Switching from holding to charging needs the daemon to be awake.
- The **power and charger** details read macOS's battery driver (`AppleSmartBattery`: `PowerTelemetryData` and `AdapterDetails`), which needs no root. macOS adds the system load to a running counter about once per second and publishes it about once a minute. The menu bar app stores one reading per minute for 24 hours in `~/Library/Application Support/ChargeSurf/power-history.csv` and computes averages from the differences, so they also cover time the app was closed, but not across a restart.
- The **Devices** page reads the power going out of each USB-C port from the same driver (`PowerOutDetails`, also about once a minute) and matches it to the USB device on that port through the port's `usb-c-port-number`. iPhone and iPad details come from Apple's private MobileDevice framework (the one Finder uses), through the battery values the device shares and its diagnostics service, only for devices that already trust this Mac; ChargeSurf never asks a device to trust it. AirPods levels come from macOS's accessory power sources (`IOPSCopyPowerSourcesByType`, the live Bluetooth LE readings the battery widget uses), which need no Bluetooth permission, and are read only while an AirPods case is plugged in. The Mac's own battery health comes from `system_profiler SPPowerDataType`, read at launch and every six hours, because macOS 27 no longer publishes the raw capacity keys in the registry.
- **When a device will be full.** Devices only report their level, so ChargeSurf learns how each iPhone, iPad and AirPods case charges: it records the level whenever it changes, and every 5 minutes while the device stays plugged in, in `~/Library/Application Support/ChargeSurf/device-charges.csv` (kept 60 days, never sent anywhere). From earlier charges it knows how many minutes each percent usually takes, and it adjusts that to how fast the current charge is going. It shows a time only when that method would have been right on that device's earlier charges: replayed on every earlier charge from 90% or less to 100%, at least 95% of the predictions must have landed within 10 minutes (or 10% of the remaining time, if that is more) of when the device really reached 100%, over at least three such charges. Until then, and while a device holds its charge (as an iPhone does with Optimized Battery Charging), no time is shown.
- macOS's own **Battery > Charge Limit** setting in System Settings uses the same mechanism. Leave it alone while ChargeSurf runs; the log will warn if something else changes the limit.

## Fan control

macOS runs the fans well on its own, and ChargeSurf leaves them alone unless you choose a speed. It is there for the times you would rather have some noise than a warm Mac, for example while charging in a warm room.

- **How:** the background service sets the fan to manual mode (`F0md`) and writes a target speed (`F0Tg`) to the SMC, and sets the mode back to 0 to give the fan back. These are the only SMC keys ChargeSurf ever writes, and only while you have chosen a speed. They are not documented by Apple, and a macOS update may close this path.
- **Where:** only on Macs that accept this directly. According to [other](https://github.com/agoodkind/macos-smc-fan) [projects](https://github.com/antonarnaudov/FanPilot), M3 and M4 models need an extra unlock step, which ChargeSurf does not do; there, and wherever the keys look different, it only shows the fan. Macs without a fan show nothing about fans.
- **Never too slow:** while the fan is in manual mode macOS does not raise its speed, and what it would want cannot be read. So ChargeSurf has its own floor: from 70 °C at the hottest chip sensor the lowest allowed speed rises, up to full speed at 95 °C. A fan that macOS was already running is not slowed down until the chip has cooled below 60 °C.
- **Always given back:** when the time is up, when the app quits or crashes, before sleep, when the service stops or is removed, when the temperature cannot be read, and when the fan does not follow. A small separate process watches the service and gives the fan back if the service crashes or hangs.
- **Other fan apps:** if another app already controls the fan, ChargeSurf does not touch it. Use one at a time.

If the fan should ever stay at a fixed speed, restart the Mac: that returns it to macOS.

## Requirements

- Apple Silicon MacBook
- **macOS 27 or later** (the app itself needs macOS 15+) (the installer checks and refuses otherwise, without changing anything)
- Xcode Command Line Tools (`xcode-select --install`), only when building from source
- An administrator account
- Quit **AlDente**, **batt** or any other charge limiter first. Two tools will fight over the same limit.

## Install

```bash
git clone https://github.com/mirakoz/ChargeSurf.git
cd ChargeSurf
./build.sh            # builds the daemon, the probe tool and the app into ./build
sudo ./install.sh     # installs and starts the daemon (checks macOS support first)
./install-app.sh      # installs the menu bar app to /Applications, starts at login (no sudo)
```

**With Homebrew:** the [mirakoz/tap](https://github.com/mirakoz/homebrew-tap) formula builds ChargeSurf from source, so macOS has nothing to block. `chargesurf-setup` then installs the background service (it asks for your password) and the menu bar app; run it again after `brew upgrade chargesurf`.

```bash
brew install mirakoz/tap/chargesurf
chargesurf-setup
```

If Homebrew says your Command Line Tools do not support macOS 27, install the current Command Line Tools first (Software Update, or developer.apple.com/download), or use the three commands above.

**Prebuilt download:** each [release](https://github.com/mirakoz/ChargeSurf/releases) also has a zip with the files already built, for those who would rather not build. They are not signed or notarized by Apple (that needs a paid developer account), so macOS blocks them until you clear the download mark yourself. Only do this if you trust the files:

```bash
cd ~/Downloads/ChargeSurf-0.7.1
xattr -dr com.apple.quarantine .   # you are telling macOS you trust these files
sudo ./install.sh
./install-app.sh
```

## Usage

The menu bar app covers everyday use. From the terminal:

```bash
/Library/Application\ Support/ChargeSurf/chargesurfd status    # sudo for full output
cat "/Library/Application Support/ChargeSurf/status"            # what the daemon last did
tail -f /Library/Logs/ChargeSurf.log                            # log (changes only, summary every 30 min, kept under 1 MB)
pmset -g battlimit                                              # the limit macOS has registered
```

Settings live in `/Library/Application Support/ChargeSurf/config` (owned by `root:admin`, mode 664, so the app can write it without a password):

| key | default | meaning |
| --- | --- | --- |
| `lower` | 60 | start charging below this percentage |
| `upper` | 80 | charge up to this percentage (max 99) |
| `heat_protection` | 1 | 1 = on, 0 = off |
| `heat_stop` | 35 | pause charging at this battery temperature (°C) |
| `heat_resume` | 32 | resume below this temperature (the app keeps it 3 °C under `heat_stop`) |
| `interval` | 30 | seconds between checks |
| `full_charge` | 0 | 1 = top up to 100%; turns itself back to 0 at 100% |
| `disabled` | 0 | 1 = release the limit and do nothing |
| `low_power` | (none) | written by the app's Low Power Mode switch: 1 = on, 0 = off for the battery profile; the daemon applies it with `pmset -b lowpowermode` and removes the line |
| `fan_rpm`, `fan_until`, `fan_app` | (none) | written by the app's fan setting: the speed (99999 = full speed), when it ends (unix time, 0 = no end) and the app's process id; ignored once the time is up or that app is gone |
| `full_charge_at` | (none) | written by the app's Full by switch: the unix time to start a top-up; the daemon schedules a wake a minute earlier, turns `full_charge` on at that time and removes the line |

## Languages

ChargeSurf follows your Mac's language: English, Türkçe, Deutsch, Français, Español, Português (Brasil), Русский, 日本語, 한국어 and 简体中文. To use a different language for ChargeSurf alone, choose it in System Settings > General > Language & Region > Applications.

Most of ChargeSurf's code and texts, translations included, were written with Claude, an AI model. The developer decides what to build and how it should behave, and tests it on a real Mac. Please forgive us if something reads oddly. If you spot a mistake or know a better word, start a thread in [Discussions](https://github.com/mirakoz/ChargeSurf/discussions), or send a pull request for `resources/<language>.lproj/Localizable.strings`. We will gladly update it.

## Uninstall

From the app: **Settings > Advanced > Uninstall ChargeSurf…** (asks for your password). It stops the background service, releases the macOS limit, removes the app and its login item, and deletes your stats; the log is kept. Moving the app to the Trash is not enough: the background service and the macOS limit would stay.

From Terminal, in the source folder:

```bash
sudo ./uninstall.sh   # stops the daemon, releases the macOS limit, removes the app (keeps the log)
```

With Homebrew, uninstall from the app (or run `chargesurf-uninstall`), then `brew uninstall chargesurf`.

## Tested on

| Mac | Chip | macOS | Result |
| --- | --- | --- | --- |
| The developer's MacBook | Apple Silicon | 27.0 | Works in short tests; long-term use not yet verified |

If you try it on another Mac, please open an issue with your model, `sw_vers` output, `sudo .../chargesurfd status`, and the relevant part of the log, whether it worked or not. `build/smc-probe CH bf TB` lists the charge-related SMC keys on your machine.

## Known limitations

- Upper limit is capped at 99%; 100% means "no limit" for macOS.
- Lowering the upper limit below the current percentage does not drain the battery; the new limit applies once the battery has come down on its own.
- Raising the upper limit while holding does not start charging; the new value applies on the next charge cycle. Use **Charge to 100%** to charge now.
- The power and charger details have been checked with one charger only (a third-party 65 W USB-C PD charger). Apple chargers also report a name, maker and firmware; most others do not. Other Macs may expose different telemetry keys.
- The Devices page has been checked with one iPhone (iPhone 14 Pro Max) and one AirPods case (MagSafe Charging Case, USB-C). MobileDevice is a private framework and may change with macOS updates; if it does, only the iPhone and iPad details are lost. The full time appears only after a device has completed at least three recorded charges to 100% and passed the accuracy check, so it can take days of normal use to show up.
- The widget and the Control Center controls run sandboxed and, like the app, are signed ad hoc, without an Apple Developer ID. macOS 27 loads them on the test Mac; other Macs have not been checked. Between mode changes the widget refreshes about every 5 to 15 minutes, as WidgetKit allows.
- Update Now is new in 0.7.0, so it can first be used for the version after that. It needs ChargeSurf in the Applications folder, and it installs the prebuilt app. If you build from source yourself, update with `git pull` instead.
- Fan control is new and has been tested on one Mac only, for short periods. The chip temperature is the hottest of the CPU and GPU sensors (`Tp`, `Te`, `Tg` and `Tf` keys); other Macs may name them differently. The fanless layout has not been seen on a real fanless MacBook yet.
- The battery temperature comes from the battery sensors `TB0T`-`TB2T` (fallback `B0AT`); other Macs may expose different keys.
- Recognizing a macOS calibration has not been seen live yet: the test Mac has not run one since this was added. It relies on powerd's gauging preferences (written about hourly) and PowerUIAgent's log text, both private details that macOS may change.

## FAQ

### How do I limit my MacBook's battery charge to 80% (or lower) on macOS 27?

For a single cap at 80%, 85%, 90% or 95%, macOS's own setting is enough: System Settings > Battery, the ⓘ button next to Charging. For a cap below 80% (for example 60% or 70%), a range instead of a single cap, or heat protection, [install ChargeSurf](#install). Its default range is 60-80%. Step by step, and why the Mac sometimes charges past the limit anyway: [MacBook charge limit below 80%](https://mirakoz.github.io/ChargeSurf/macbook-charge-limit-below-80.html).

### Does ChargeSurf reduce battery cycles?

Not by much, and the app does not claim to. A cycle is counted as the battery is discharged; on adapter power a Mac runs from the adapter with or without a limit. What a limit changes is how long the battery sits at a high charge (and how warm it is while charging), which wears lithium-ion cells over time. That is why the History page shows the hours spent in your range instead of near 100%, and the health macOS reports, rather than an estimate of cycles or health saved.

### My charge limiter stopped working after the macOS 27 update. Why?

On macOS 27 release builds, the SMC charge-control keys that many charge limiters wrote directly are restricted to a private Apple entitlement: they return `kIOReturnNotPrivileged` even to root. A limiter now has to go through macOS's own charge limit, which is what ChargeSurf (and [batt](https://github.com/charlie0129/batt)) do. See [How it works](#how-it-works-and-why-this-way). Check first whether the tool you use has an update. If you switch to ChargeSurf, quit the other tool, because two limiters will fight over the same setting.

### Is ChargeSurf an AlDente alternative?

It has a similar core: a charge range, holding the charge on adapter power, heat protection and a one-time top-up, in a free, open-source app. It is not a copy of AlDente and does not try to cover everything AlDente offers. See [ChargeSurf vs. AlDente Pro](#chargesurf-vs-aldente-pro) for a feature-by-feature comparison.

### Which Macs does it support?

Apple Silicon MacBook Air and MacBook Pro models on macOS 27 or later. So far it has been tested on a single Mac (see [Tested on](#tested-on)); reports from other models are very welcome. It does not support Intel Macs or older macOS versions: the installer checks and stops without changing anything.

### Does it drain the battery while plugged in?

No. ChargeSurf never sets the limit below the current percentage, so on adapter power the Mac runs from the charger and the battery level is held. The one exception is a short macOS behavior when a limit is re-applied, described under [How it works](#how-it-works-and-why-this-way).

### Does the limit stay in force during sleep or when the app is closed?

Yes. The limit is stored by macOS itself, and protection runs in a background daemon, not in the menu bar app.

### Is it safe? What does it change on my Mac?

A root daemon writes the charge target into macOS's own charge-limit preference. It reads temperatures and fan speeds from the SMC. It writes to the SMC only if you choose a fan speed yourself (see [Fan control](#fan-control)), and never to firmware. The only other setting it touches is Low Power Mode, and only when you use that rule. It relies on a private macOS API that Apple can change in any update, so treat it as experimental. `sudo ./uninstall.sh` stops it and hands charging back to macOS.

### Is it free? Does it collect data?

Yes, it is free and open source under GPL-2.0. There is no account and no telemetry. The background service and the widget never use the network. The app makes one kind of request, and only if you say yes to the new version notice: once a day it asks GitHub for the number of the latest release. It sends no identifier and nothing about your Mac or battery; as with any website, GitHub sees your IP address. A new version is downloaded from GitHub only when you click Update Now. The code is in [src/Updates.swift](src/Updates.swift). Links open in your browser.

## Ideas from the community

These came from people who took the time to write. Thank you!

| Who | What they said | What it became |
| --- | --- | --- |
| u/songhoyeon, r/vibecoding | [Asked](https://www.reddit.com/r/vibecoding/comments/1yn6mbs/i_vibecoded_a_mac_app_that_controls_my_battery/19u9vqkfx4k9x/) how people find out about a new release, and [said](https://www.reddit.com/r/vibecoding/comments/1yn6mbs/i_vibecoded_a_mac_app_that_controls_my_battery/19ub6g89qf3c5/) an app that ships this often needs to tell them. Then [noticed](https://www.reddit.com/r/vibecoding/comments/1yn6mbs/i_vibecoded_a_mac_app_that_controls_my_battery/19ummdr8edc4k/) that older versions still can't | New version notice, 0.7.0, and the note for older versions at the top of this page |
| u/mkdbuilds, r/SwiftUI | [Pointed out](https://www.reddit.com/r/SwiftUI/comments/1ymneau/swiftui_kept_redrawing_my_charts_after_the_window/19u9umyukavfn/) that a window hidden behind others keeps redrawing its charts, and how to detect it | Less work while the window is hidden, 0.5.3 |

Yours could be next: [share an idea](https://github.com/mirakoz/ChargeSurf/discussions/new?category=ideas) or comment on Reddit. Listed here and would rather not be? Tell us and we'll take it out.

## Credits

- [charlie0129/batt](https://github.com/charlie0129/batt) (GPL-2.0): the macOS 27 PowerUI charge-limit mechanism and the SMC key research ChargeSurf builds on. Its code also credits [az-code-lab/ampere](https://github.com/az-code-lab/ampere) for the native-limit preference mechanism.
- AlDente inspired the feature set (sailing, heat protection). No AlDente code or binaries were used or inspected.

ChargeSurf is not affiliated with Apple, AppHouseKitchen (AlDente) or the batt project.

## License

[GPL-2.0](LICENSE), the same license as batt, whose mechanism this project follows.

---

## Türkçe

ChargeSurf, macOS 27 çalıştıran Apple Silicon MacBook Air ve MacBook Pro'lar için ücretsiz ve açık kaynak bir **şarj sınırlayıcı** (charge limiter). Pil ömrünü korumak için şarjı seçtiğiniz iki sınır arasında tutar: şarj aralığı (%60'ın altına inince %80'e kadar şarj, arada şarja dokunmama) ve ısı koruması (batarya 35 °C'ye ulaşınca şarjı durdurma) sağlar. Prizdeyken Mac adaptörden çalışır, pil ne dolar ne boşalır. Menü çubuğu uygulaması sistem diline göre açılır: Türkçe, İngilizce, Almanca, Fransızca, İspanyolca, Portekizce, Rusça, Japonca, Korece ve Çince. Kodun ve metinlerin çoğu, çeviriler dahil, bir yapay zekâ modeli olan Claude ile yazıldı; ne yapılacağına ve uygulamanın nasıl davranacağına geliştirici karar veriyor ve gerçek bir Mac'te deniyor. Dilimiz sürçerse affola. Daha iyi bir çeviri önermek isterseniz [Discussions](https://github.com/mirakoz/ChargeSurf/discussions) bölümünde bir başlık açabilirsiniz. Menü çubuğu paneli kartlardan oluşur: üstte yüzde ve o an ne olduğu, altında panelde sürükleyerek değiştirebildiğiniz şarj aralığı, **%100'e şarj et**, **Duraklat**, sıcaklık, güç ve Mac'ten şarj olan cihazlar. **Düzenle** ile kartları kaldırabilir, sürükleyerek sıralayabilir, fan, pil sağlığı ya da grafik kartları ekleyebilirsiniz. Gerisi ana pencerededir. **Sıcaklık** sayfası çip, pil ve SSD sıcaklığının 24 saatlik, haftalık ve aylık geçmişini gösterir; fanlı Mac'lerde fanın hızını ve ne kadar çalıştığını da ekler, fansız MacBook'larda fanla ilgili hiçbir şey göstermez. Bazı Mac'lerde fanın hızını da seçebilirsiniz (deneysel): çip ısınırsa fan kendiliğinden hızlanır; süre dolunca, uygulamadan çıkınca ya da Mac uyuyunca fanı yeniden macOS yönetir. Pencerenin **Güç** sayfası Mac'in anlık tüketimini, son 1 ve 12 saatin ortalamasını ve takılı şarj aletinin bilgilerini (USB-PD voltajları, güç payı, voltaj kararlılığı) gösterir. **Cihazlar** sayfası Mac'in USB-C portlarından şarj ettiği cihazları gösterir: her portun verdiği watt, iPhone ve iPad için doluluk, pil sağlığı ve döngü sayısı, AirPods için kutu, sol ve sağ kulaklık seviyeleri. Cihazın nasıl şarj olduğunu öğrendikten sonra ne zaman dolacağını da gösterir: geçmiş şarjlarda aynı tahmin en az %95 oranında 10 dakika (ya da kalan sürenin %10'u) içinde tutmuşsa, en az üç tam şarjdan sonra. İstenirse cihaz tam dolunca bildirim gönderir. Masaüstüne bir **widget** (küçük ve orta boy) ve Denetim Merkezi'ne iki anahtar (**%100'e şarj et**, **Şarj koruması**) eklenebilir. **Düşük Güç Modu** isterseniz (Ayarlar > Gelişmiş) pilde %50, %30, %20 ya da %10'da kendiliğinden açılıp prize takınca kapanır. Mod açıkken menü çubuğundaki ikon sarıya döner. İsteğe bağlı olarak Mac prizdeyken uyuyunca şarj olduğu yerde durur. `chargesurf://` bağlantılarıyla Kestirmeler uygulamasından ya da Terminal'den ChargeSurf'ü yönetebilirsiniz. **Şu saatte dolu** her gün, hafta içi ya da hafta sonu tekrarlanabilir. macOS 27 pili kalibre etmek için zaman zaman kendiliğinden %100'e şarj eder ve bu sırada kendi sınırı dahil tüm sınırları yok sayar; ChargeSurf bunu durduramaz ama tanır, panelde ve menü çubuğunda söyler ve sonrasında pili boşaltmadan tutar. Güç sayfası Mac'inizi uyanık tutan uygulamaları da gösterir. **Geçmiş** sayfası hafta ya da ay için pile toplam yüzde kaç şarj ettiğinizi, her günü tek tek ve önceki dönemle karşılaştırmasını gösterir (%45'ten %80'e şarj %35 sayılır). İsterseniz pil azalınca ya da yeni bir sürüm çıkınca bildirim alırsınız (Ayarlar > Genel). Ayarlar ana pencerenin kenar çubuğundadır (⌘,). Menü çubuğunda mod simgesi, yüzde, içinde yüzde yazan ya da yazmayan bir pil simgesi (yanında mod simgesiyle ya da tek başına); pil şarj olurken yeşil, soğuturken turuncu, %100'e şarj olurken mavi, duraklatılınca gri, pilde %10'un altında kırmızı olur ve yanında küçük bir işaret çıkar veya durum kelimesi gösterilebilir.

**Deneysel:** Yalnızca tek bir Mac'te (macOS 27.0) denendi. Uzun süreli kullanım, uyku döngüleri ve başka Mac'ler test edilmedi. Apple'ın özel bir API'sine dayandığı için macOS güncellemeleriyle bozulabilir. Hata çıkabilir, kullanım sorumluluğu kullanıcıya aittir.

Kurulum: yukarıdaki **Install** bölümündeki üç komut ya da Homebrew ile `brew install mirakoz/tap/chargesurf` ve ardından `chargesurf-setup`. Derlemek istemeyenler için [Releases](https://github.com/mirakoz/ChargeSurf/releases) sayfasında hazır derlenmiş bir zip var; Apple imzası olmadığı için macOS onu engeller, dosyalara güveniyorsanız `xattr -dr com.apple.quarantine .` ile engeli kendiniz kaldırırsınız. Kaldırma: uygulamada Ayarlar > Gelişmiş > **ChargeSurf'ü kaldır…** (şifrenizi sorar) ya da `sudo ./uninstall.sh`. Uygulamayı Çöp Sepeti'ne atmak yetmez; arka plan servisi ve macOS sınırı yerinde kalır. Arka plan servisi eksik, kapalı ya da eskiyse uygulama bunu kendisi gösterir ve tek düğmeyle (Kurulumu tamamla…, Onar…, Güncelle…) düzeltir.

### Sık sorulanlar

**MacBook şarjını %80'de (ya da daha aşağıda) nasıl durdururum?** Tek bir %80, %85, %90 veya %95 sınırı için macOS'in kendi ayarı yeterli: Sistem Ayarları > Pil, Şarj satırının yanındaki ⓘ düğmesi. %80'in altında bir sınır (ör. %60 veya %70), tek sınır yerine bir aralık ya da ısı koruması istiyorsanız ChargeSurf'ü kurun. Varsayılan aralık %60-80.

**macOS 27 güncellemesinden sonra şarj sınırlayıcım çalışmıyor, neden?** macOS 27'de birçok şarj sınırlayıcının doğrudan yazdığı SMC şarj anahtarları Apple'ın özel yetkisine bağlandı, root bile yazamıyor. Sınırlayıcıların artık macOS'in kendi şarj sınırını kullanması gerekiyor; ChargeSurf bunu yapıyor. Önce kullandığınız aracın güncellemesi var mı bakın. ChargeSurf'e geçerseniz diğer aracı kapatın.

**AlDente alternatifi mi?** Benzer bir çekirdeği var (şarj aralığı, adaptörde bekletme, ısı koruması, tek seferlik %100'e şarj) ve ücretsiz, açık kaynak. AlDente'nin kopyası değil, her özelliğini sunmuyor. AlDente Pro; Intel Mac ve eski macOS desteği, deşarj, kalibrasyon, zamanlama ve e-posta desteğiyle daha olgun ve kapsamlı, ama ücretli ve kapalı kaynak. Ayrıntılı tablo: [ChargeSurf vs. AlDente Pro](#chargesurf-vs-aldente-pro).

**Ücretsiz mi, veri topluyor mu?** Ücretsiz ve GPL-2.0 lisanslı. Hesap yok, telemetri yok. Arka plan servisi ve widget ağa hiç bağlanmaz. Uygulama yalnızca siz yeni sürüm bildirimine evet derseniz günde bir kez GitHub'a son sürümün numarasını sorar; Mac'iniz ya da piliniz hakkında bir şey göndermez. Her web sitesinde olduğu gibi GitHub IP adresinizi görür. Yeni sürüm ancak siz Şimdi Güncelle'ye tıklarsanız indirilir.
