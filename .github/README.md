# ComboShip for Nintendo Switch

**An experimental Nintendo Switch homebrew port of [ComboShip](https://github.com/Varuuna/ComboShip), the cross-game randomizer for [Ship of Harkinian](https://github.com/HarbourMasters/Shipwright) (Ocarina of Time) and [2 Ship 2 Harkinian](https://github.com/2ship2harkinian/2ship2harkinian) (Majora's Mask).**

**DISCLAIMER: THIS IS AN UNOFFICIAL PROJECT. IT IS NOT CREATED OR SUPPORTED BY THE HARBOUR MASTERS TEAM, THE 2 SHIP 2 HARKINIAN TEAM, OR COMBOSHIP'S AUTHOR. LIKE COMBOSHIP ITSELF, IT WAS DEVELOPED WITH AI ASSISTANCE. PLEASE REPORT SWITCH-SPECIFIC ISSUES HERE, NOT UPSTREAM.**

## What it is

ComboShip shuffles items across *both* games at once: a check in Ocarina of Time can hold a Majora's Mask item and vice versa, and one seed spans both games, which run together in one application. This fork packages that as a single Switch homebrew app (`ComboShip.nro`).

Tested on hardware so far: seed generation (takes 2-3 minutes at Finalizing 100% step, music becomes glitchy while finalizing), cross-game item delivery, travelling between OoT and MM in both directions, and saving and loading in both games. Not every feature has been tested on the console yet.

## Installing

Download the latest zip from [Releases](https://github.com/reignofkindo/ComboShipSwitch/releases).

**You need:** a Switch running Atmosphère with the Homebrew Menu, [ComboShip v0.3.1](https://github.com/Varuuna/ComboShip) for PC (used once), and your own Ocarina of Time and Majora's Mask game dumps.

1. **Create your ROM archives on PC.** Run ComboShip's `.exe` and give it your OoT and MM dumps. It creates `oot.o2r` and `mm.o2r` next to the `.exe`. Master Quest (`oot-mq.o2r`) presumably works, but is untested.
2. **Extract the release zip to the root of your SD card.** It creates `switch/comboship/` containing `ComboShip.nro`, `soh.o2r` and `2ship.o2r`.
3. **Copy your `oot.o2r` and `mm.o2r` into that same folder.**

```
sdmc:/
└── switch/
    └── comboship/
        ├── ComboShip.nro   ← from the release zip
        ├── soh.o2r         ← from the release zip
        ├── 2ship.o2r       ← from the release zip
        ├── oot.o2r         ← created by you (ComboShip for PC + your OoT dump)
        └── mm.o2r          ← created by you (ComboShip for PC + your MM dump)
```

**Launch** from the Homebrew Menu opened by **holding R while starting any game**. Full-memory mode is required, because both games stay loaded at once; launching from the Album won't work. Settings and saves are stored in `switch/comboship/`.

**Important:**
- Always use `ComboShip.nro`, `soh.o2r` and `2ship.o2r` from the **same** release. They must match exactly, or you'll get an "outdated" error on launch.
- Your `oot.o2r` and `mm.o2r` keep working across releases unless a release says otherwise.
- `oot.o2r` and `mm.o2r` contain data from your own game dumps. They are not distributed here; please don't share them.

## Reporting issues

Please [open an issue](https://github.com/reignofkindo/ComboShipSwitch/issues) with:
- what you were doing when it happened;
- the log from `switch/comboship/logs/`;
- if the whole console crashed, the newest file in `atmosphere/crash_reports/`.

## How the Switch port works

Desktop ComboShip loads each game as a separate shared library; Switch homebrew can't load libraries at runtime, so this fork links everything into a single executable while keeping each game's code private from the other. Details, build instructions and known gaps are in [`docs/SWITCH.md`](../docs/SWITCH.md). Builds are produced by [`.github/workflows/build-switch.yml`](workflows/build-switch.yml); the Switch work lives on the `switch-port` branch.

The upstream ComboShip README, with desktop build instructions, is still at [`README.md`](../README.md).

## Credits

- [ComboShip](https://github.com/Varuuna/ComboShip) by Varuuna and contributors
- [Ship of Harkinian](https://github.com/HarbourMasters/Shipwright) by HarbourMasters
- [2 Ship 2 Harkinian](https://github.com/2ship2harkinian/2ship2harkinian) by the 2 Ship 2 Harkinian team
- [libultraship](https://github.com/Kenix3/libultraship) by Kenix3 and contributors
- Switch support built on [Shipwright-Switch](https://github.com/timschneeb/Shipwright-Switch) and [libultraship-switch](https://github.com/timschneeb/libultraship-switch) by timschneeb, and the 2 Ship 2 Harkinian Switch port by starshopper612 (via [2ship2harkinian-Switch-PAL](https://github.com/Desperadas-G/2ship2harkinian-Switch-PAL))
- Built with [devkitPro](https://devkitpro.org/) / [libnx](https://github.com/switchbrew/libnx)

## License

This fork adds no new license terms; every component keeps its own:

- **ComboShip** combines two separately-licensed projects, Ship of Harkinian and 2 Ship 2 Harkinian; each retains its own license. See the upstream projects for details.
- **libultraship** is under the MIT License; see [`libultraship/LICENSE`](../libultraship/LICENSE). The Switch platform layer comes from timschneeb's libultraship fork under the same terms.
- The Switch build links **libnx** and devkitPro portlibs (SDL2 and others), each under its own license.

Nintendo game data is not included. You must provide your own legally obtained game dumps. This project is not affiliated with or endorsed by Nintendo.
