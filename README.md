# Stasis

**A menu bar battery manager for Apple Silicon MacBooks.** Set a charge limit, see where your power goes, and keep your battery healthy for longer.

> This is a fork of [srimanachanta/Stasis](https://github.com/srimanachanta/Stasis) by Sriman Achanta. It adds security fixes, makes the root helper optional, and adds battery longevity features. All credit for the original app goes to its author; bugs in the additions are this fork's.

Requires an Apple Silicon MacBook and **macOS 14.8 or later**.

> **Beta.** So far this fork has only been tested on an M1 Pro MacBook Pro running macOS 27. On macOS 14.8–26, charging is controlled differently and the fork's changes there haven't been run yet. Reports from other Macs are welcome.

<p align="center"><img src="docs/menu.png" width="288" alt="The Stasis menu: battery status, power readings, a power flow diagram, health, and charging controls"></p>

## Features

### Charging
- **Charge limit** held at your chosen level. On macOS 27 it uses the built-in macOS Charge Limit (80–100%), with no root access needed.
- **Desk mode**: if your Mac stays plugged in for days, hold a lower charge (default 60%), where lithium batteries age slowest. Unplugging ends it.
- **Heat-aware limit**: lower the limit while the battery is warm, since heat at a high charge wears a battery fastest.
- **Heat protection**: stop charging when the battery passes a temperature limit.
- **Calibration**: one click runs a full cycle (down to 15%, up to 100%, back to your limit) to keep the battery percentage and health readings accurate. Stasis reminds you monthly.
- **Charge limit override** and **force discharge** from the menu.

### Insight
- **Power dashboard**: voltage, current, wattage, temperature, health and cycle count.
- **Power flow diagram** of where power is going right now.
- **Health history**: a daily chart of battery health, plus how much time you spend above 80% and at 35°C or hotter, and how deep your discharges go. Stored only on your Mac.
- **Plug-in reminder** at 20%.

### MagSafe LED
- Green at the limit, amber while charging, a fast amber blink below 25%, and an amber-to-green fade when the limit is reached.

### Menu bar icon
- A capsule showing the charge level, with a bolt while charging and a green dot while holding at the limit. The fill can shade from red to green by level.

## The helper, and what runs as root

Stasis has two background parts:

- A **reader** that runs as your user and reads battery sensors.
- An optional **charging helper** that runs as root. Writing to the battery controller needs root on Apple Silicon. It only accepts commands from the Stasis app signed by the same developer team, and it exits and restores default charging when Stasis quits.

On macOS 27 the charge limit works without the helper. Turn on **Settings → Charging → Advanced Controls** only if you want force discharge, desk mode or the heat-aware limit below 80%, heat protection, calibration, or MagSafe LED control. Turning charge management off removes the helper.

Stasis's only network connection is a daily check of this repository's GitHub Releases for updates. It sends nothing about you or your Mac beyond the app version, only opens the release page, never downloads anything, and can be turned off in Settings → General. There's no analytics or telemetry, and all battery data stays on your Mac.

## Permissions

Stasis explains these on first launch. Nothing else is requested: no Accessibility, Full Disk Access, Screen Recording or location access.

| Permission | Why | When |
|---|---|---|
| Notifications | Charging paused or resumed, the 20% plug-in reminder, calibration progress. Each can be turned off. | The welcome screen, or Settings → General |
| Charging helper (System Settings → Login Items & Extensions) | Root access to the battery controller for the advanced controls above. | Only if you turn on Advanced Controls. Stasis opens the right page and picks up the approval automatically. |
| Launch at login | Starting Stasis when you log in. | Only if you turn it on in Settings → General |

If you're switching from the original Stasis, uninstall it first. Both apps would otherwise try to control charging at the same time.

## Installation

### From Releases

Download the latest build from [Releases](https://github.com/yashmouje/Stasis/releases), unzip it, and move **Stasis** to `/Applications`.

Release builds aren't notarized by Apple, so macOS quarantines them on download. Remove the quarantine flag before opening:

```bash
xattr -dr com.apple.quarantine /Applications/Stasis.app
```

Only do this for builds downloaded from this repository's Releases page.

### Building from source

```bash
git clone https://github.com/yashmouje/Stasis.git
cd Stasis
open stasis.xcodeproj
```

Requires Xcode 26 or later. Dependencies resolve through Swift Package Manager. To sign with your own Apple ID, set your team under **Signing & Capabilities** for each target. The charging helper trusts whichever team signed it.

## Contributing

Issues and pull requests are welcome. Please open an issue before large changes. For bugs that also exist in the original app, consider reporting them [upstream](https://github.com/srimanachanta/Stasis) too.

## Acknowledgments

- [Stasis](https://github.com/srimanachanta/Stasis) by Sriman Achanta, the app this fork is built on
- [SMCKit](https://github.com/srimanachanta/SMCKit): SMC access library
- [Asahi Linux](https://asahilinux.org/): SMC key reverse engineering
- [Battery-Toolkit](https://github.com/mhaeuser/Battery-Toolkit): SMC key documentation

## License

[GPL-3.0](LICENSE), the same as the original.
