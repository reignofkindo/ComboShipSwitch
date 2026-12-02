# ComboShip on Nintendo Switch

> **Status: experimental, not yet built with devkitA64 or run on hardware.** The single-executable
> link strategy is verified on desktop Linux against a reduced model of ComboShip's module layout
> (identical behavior to the shared-library build). The Switch platform code comes from forks that
> ship working SoH / 2Ship NROs. Expect a round of compile fixes on the first real Switch build.

## What it's built from

| Piece | Source |
|---|---|
| libultraship Switch layer (`src/ship/port/switch/`, `__SWITCH__` guards, ImGui patch) | [timschneeb/libultraship-switch](https://github.com/timschneeb/libultraship-switch): `port-maintenance` + Switch, merged at `59560a1` (Shipwright 9.3.1) |
| soh game-side Switch patches | [timschneeb/Shipwright-Switch](https://github.com/timschneeb/Shipwright-Switch) |
| mm game-side Switch fixes | [Desperadas-G/2ship2harkinian-Switch-PAL](https://github.com/Desperadas-G/2ship2harkinian-Switch-PAL), starshopper612's 5.0.1 forward-port commits only (no PAL, no touchscreen pause menu) |
| Single executable (`COMBO_STATIC`) | ComboShip: `CMake/ComboStatic.cmake` |

## Why a single executable

On desktop ComboShip is a launcher plus four shared libraries (`libultraship`, `soh`, `2ship`,
`comboui`). Each game keeps its own copy of thousands of identically-named decomp symbols
(`gSaveContext`, `Actor_Spawn`, …): Windows does that per DLL, ELF does it with
`-fvisibility=hidden`. The launcher finds each game's `COMBO_EXPORT` functions by name.

Switch homebrew is one `.nro` with no dynamic loader, so `COMBO_STATIC` recreates the same
boundaries inside one static link:

1. **libultraship** is a static library, linked once, first, with `--whole-archive`. In the shared
   build it's loaded before the games, so its static constructors run first. The link order keeps
   that true, which the test model showed is needed.
2. **soh / 2ship / comboui** are static archives. At build time each one is
   - partially linked: `ld -r --force-group-allocation --whole-archive libsoh.a`, plus that
     module's private copies of `torch`, `ZAPDLib`, `OTRExporter`, … (as each game's DLL embeds
     them today);
   - localized: `objcopy --keep-global-symbols` keeps only default-visibility symbols.
     - Strong ones are the combo ABI (`COMBO_EXPORT`).
     - Weak ones are header instantiations that libstdc++ forces to default visibility. They stay
       global so the final link merges them, as the dynamic linker does today.
   - checked: anything else still global fails the build, naming the symbols.
3. **`Combo_StaticLookup`** is a generated, sorted name→address table. `Combo_ResolveSym`
   (`combo/ComboResolve.h`) and the launcher's `GetSym` use it instead of `dlsym`/`GetProcAddress`,
   so no call site changed. Exports a platform compiles out (the ROM extractor on Switch) resolve to
   null, which the launcher already handles.

Pitfalls this handles (each one showed up in testing):
- Without `--force-group-allocation`, the final link deduplicates C++ COMDAT groups *across*
  modules even after localization: "defined in discarded section" errors.
- GCC on glibc emits `STB_GNU_UNIQUE` for function-local statics of inline functions, and objcopy
  can't localize those. Modules get `-fno-gnu-unique` on GCC. devkitA64/newlib never emits them.
- Imported targets that only exist in a game's directory (SDL2_net on Switch, mm's audio Find
  modules) are re-exported through `<module>_linkdeps` INTERFACE targets declared in that
  directory, so they resolve when the executable links them.

You can build it on Linux to debug off-console:

```bash
cmake -B build-static -G Ninja -DCMAKE_BUILD_TYPE=Release -DCOMBO_STATIC=ON
cmake --build build-static --target ComboShip
```

## Building the NRO

```bash
# devkitPro with switch-dev + switch portlibs (SDL2, SDL2_net, glad, libzip, libpng, opus, opusfile,
# vorbis, ogg, spdlog, nlohmann-json). Remove devkitPro's tinyxml2; it's too old for libultraship.
dkp-pacman -R switch-tinyxml2
cmake -B build-switch -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE=/opt/devkitpro/cmake/Switch.cmake \
  -DCMAKE_BUILD_TYPE=Release -DENABLE_SCRIPTING=0
cmake --build build-switch --target ComboShip_nro
# -> build-switch/combo/ComboShip.nro
```

`COMBO_STATIC` is forced on for Switch. Don't enable LTO: `ld -r` needs real object code, not IR.
CI: `.github/workflows/build-switch.yml`.

## SD card layout

```
sdmc:/switch/comboship/
├── ComboShip.nro
├── soh.o2r        (port archive: CI artifact "ComboShip-port-archives", same run as the NRO)
├── 2ship.o2r      (port archive: same artifact)
├── oot.o2r        (or oot-mq.o2r: your OoT ROM, extracted on PC)
└── mm.o2r         (your MM ROM, extracted on PC)
```

`soh.o2r`/`2ship.o2r` must match the NRO's version **exactly** (`1.<soh pin>.<mm pin>`, from
`upstream-pins.json`), so take them from the same CI run. `oot.o2r`/`mm.o2r` only need the same major
version (ComboShip's epoch, currently 1), so any current desktop ComboShip can make them. Note: the
version checks don't run on the very first (fresh-install) launch, so a mismatch first shows on the
second launch.

There's no in-app ROM extraction on Switch, same as SoH/2Ship's Switch builds. If an archive is
missing, ComboShip shows an error applet listing what's needed and exits. The easiest way to get the
files is to run desktop ComboShip once and copy them from its data folder. Settings and the
`.combosav` container are written to the same folder.

**Launch in full-memory mode** (hold R while starting a game, not from the Album). Both games stay
resident at once, which the reduced applet-mode memory budget is very unlikely to fit.

## Switch-specific behavior in the launcher

- `Ship::Switch::Init(PreInitPhase)` runs once at the top of `main()`. The games' own boot paths
  skip it under `COMBO_BUILD`. `PostInitPhase` still runs in libultraship's `Context` init, which
  ComboShip does once.
- App directory = working directory (hbloader sets it to the NRO's folder).
- The bsd socket session is closed on every exit path (error exits and `exit()` from the games'
  popups included). Leaving it open after an error exit made the *next* launch crash the console's
  `bsdsocket` sysmodule (Atmosphère fatal 2162-0002, program 0100000000000012).
- An outdated `mm.o2r` is reported, never deleted (2Ship's desktop flow deletes it to re-extract,
  which can't happen on Switch).
- File picker: reported unavailable (portable-file-dialogs spawns zenity/kdialog).
- `comborando` (headless seed tool) is desktop-only. It's `dlopen`-based.

## Save handling

Shipwright-Switch saves OoT on a worker thread that writes `Save/fileN.sav` directly. Under
`COMBO_BUILD` that worker now routes into the `.combosav` container through `gComboWriteGameSave`,
like the desktop path. Otherwise OoT saves on Switch would silently split off from the container.

## Known gaps / next steps

- **First real devkitA64 build.** `combo/` and the launcher have never been compiled for Switch.
  Expect fixes in Linux-isms that the Switch toolchain rejects.
- **libultraship is now at the Shipwright 9.3.1 level** (from the Switch fork merge), while
  `soh/` is 9.3.0. Desktop builds need checking too. A 9.3.1 soh merge may be needed.
- **MM fixes came from a 2S2H 5.0.1 base**, while `mm/` tracks newer `develop`.
- **Seed generation on device.** The cross-world fill runs on the Switch's Cortex-A57 cores.
  Measure it; offering import of a PC-generated seed may be worth it.
- **Not included:** mm's touchscreen pause menu (about 1,300 lines in `ovl_kaleido_scope`, against
  the minimal-game-code rule) and starshopper612's Joy-Con gyro-source selector (needs their
  libultraship API).
- **Anchor:** Shipwright-Switch's configure-time `git ls-remote` client-version probe was dropped.
  ComboShip's Anchor versioning is its own.
