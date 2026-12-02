# The Minish Cap — engine

Native port of the `zeldaret/tmc` decomp (100% complete) via
awkitsune's iOS app, vendored at `engines/tmc/tmc_macos/`.

- **Pin:** awkitsune/tmc_macos @ `dbb54d1` (2026-11-19, "Fix Link
  disappearing in the Castor Wilds swamp"), project version 1.2.1.
  Verified from the read-only clone's checkout record
  (`.git/logs/HEAD`: clone from `https://github.com/awkitsune/tmc_macos`,
  HEAD `dbb54d1422aafe8b3908723dc340d3c8774b6bbf`).
- **License:** awkitsune has **no LICENSE file** (verified — the only
  COPYING in the repo is `tools/src/gbafix/COPYING`, for the gbafix
  tool). Its own code is unlicensed (all rights reserved by default).
  The app stays **private**. If it were ever distributed, this slot
  must be re-done on 999sian/tmc (GPL-3.0) — a large rewrite of the
  iOS shell, since 999sian has no iOS target.
- **What was NOT changed:** no file under `tmc_macos/` is modified
  in place. The upstream `port/CMakeLists.txt` is **not used** — the
  unified `CMakeLists.txt` defines the `tmc_game` / `tmc_port` /
  `tmc_data` targets instead (same sources, definitions and flags;
  see `patches/README.md`). The upstream iOS shell (`port/src/ios`:
  app.m, gameview.m, romimport.m, settingsview.m, touchcontrols.m,
  touchlayout.m, selftest.m, audiosession.m) and the macOS shell
  (`port/src/macos`) are reference only — the unified launcher is
  the shell. The renderer (`port/src/apple/renderer.m`, `gpuppu.m`)
  is not compiled: the launcher's shared Metal view presents the
  CPU frame instead.

## Layout

```
engines/tmc/
├── tmc_macos/      vendored awkitsune @ dbb54d1 (full repo copy minus .git)
├── host/
│   ├── tmc_host.h  the C API the launcher calls (mirrors zelda_alttp_host.h)
│   └── tmc_host.m  thin wrappers over the Frontend*/RomData*/Audio* API
├── patches/
│   └── README.md   the pin, the CMake adaptation, the private data repo
└── README.md       this file
```

## Thread model (differs from ALTTP)

TMC is a thread, not a step function: `AgbMain()` runs its own loop
on a game thread (`port/src/apple/game.c`); the launcher never steps
it. The launcher feeds keys (`FrontendSetKeys`, translated from the
shared mask in `tmc_set_keys`), copies the newest published frame
(`FrontendCopyFrame`, 240×160 BGRA8) through the shared Metal view,
and drives `DisplaySyncTick` from its display link (display-sync
pacing; the accurate 59.73 Hz timer is the engine's own fallback).
Audio is the port's own RemoteIO unit (`port/src/apple/audio.c`),
started by `tmc_start` after the launcher activates the shared
AVAudioSession — not the launcher's AVAudioEngine node (ALTTP's
pattern does not apply here).

Lifecycle: start once per process; park on quit-to-picker
(`tmc_park`: pause at a loop boundary + stop audio) and resume in
place; reset to the title screen via `tmc_request_reset` (the game's
own soft reset). **Never call `tmc_stop()` on quit** —
`FrontendStopGame` parks the game thread forever and it cannot be
restarted in-process.

## ROM data

The build contains none of the game's data (`--no-bake`): at first
launch the imported USA ROM is SHA-1-verified
(`b4bd50e4131b027c334547b4524e2dbbd4227130`) and extracted into one
cache file, `Documents/tmc/gamedata.bin` (~13 MB). The ROM itself
(`Documents/tmc/minishcap.gba`) is kept, so the cache can be
re-extracted if it is deleted. The in-game save is the 8 KB EEPROM
image at `Documents/tmc.sav`, written through by the port on every
block write — there is nothing to flush on quit.

Build-time inputs (extraction headers, the pre-generated `--no-bake`
data dir + stamp, the pre-generated `state_map.c`) come from the
**private** data repo `kin137069-lgtm/zelda-unified-data`, fetched by
the workflow before CMake configure. The workflow never sees the
ROM. See `patches/README.md` for the contents and regeneration.
