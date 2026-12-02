# Patches — The Minish Cap (awkitsune/tmc_macos @ dbb54d1)

No upstream file is modified in place. Instead, upstream
`port/CMakeLists.txt` is **not used** and its responsibilities are
re-implemented in the unified `CMakeLists.txt` (same sources,
definitions and flags, minus the parts the launcher replaces):

| Upstream `port/CMakeLists.txt` piece | Unified treatment |
|---|---|
| `tmc_game` (glob `src/*.c` minus `src/eeprom.c`, `-include state_segment.h`, `-fwrapv`, warning suppressions) | Kept verbatim as the `tmc_game` static library, + `-fvisibility=hidden`. |
| `tmc_data` (datagen at configure time, needs `tmc.elf` + the GBA build) | **Skipped entirely.** The data dir is pre-generated privately and fetched from the private data repo before configure (see below). `sources.txt` is read as-is; the `.s` files' absolute paths are rewritten by the workflow's fetch step. No datagen runs in CI — structurally, not by stamp check. |
| `tmc_port` (port sources + generated `state_map.c` + generated `area_rooms.c` + Apple layer) | Kept as the `tmc_port` static library. `state_map.c` is the pre-generated file from the data repo (a plain source, no statemap run in CI). `area_rooms.c` is still generated at build time — by a stdlib-only Python script from the vendored decomp data, no ROM involved. Apple layer is only `game.c`, `audio.c`, `displaysynccore.m` (ARC per-file) and `latency.c` — see the next row. |
| The iOS app target `tmc_ios` (shell + `renderer.m` + `gpuppu.m` + shaders, `-force_load` game/data) | Dropped. The unified launcher is the shell; its shared Metal view presents the CPU frame instead of `renderer.m`/`gpuppu.m`. The `-force_load` link of `tmc_game` + `tmc_data` is kept on the app target (the data's sections are found by name, not by symbol). |
| `port/src/ios` shell (app.m, gameview.m, romimport.m, settingsview.m, touchcontrols.m, touchlayout.m, selftest.m, audiosession.m) | Dropped (reference only). Replaced by the launcher: `GameImportViewController` (SHA-1 gate + staged extraction), `EngineHostViewController` (thread model), `ZELDAPadOverlay` (GBA set + ⏩ button). The one function the port needs from the shell, `AudioSessionSampleRate()`, is provided by `engines/tmc/host/tmc_host.m` from the launcher's own AVAudioSession. |
| `port/src/macos` shell | Dropped (reference only). |
| `TMC_BAKE_DATA=ON` (default) | Off by design: the build carries no game data. The ROM is extracted on-device into `gamedata.bin`. |

## Private data repo

`kin137069-lgtm/zelda-unified-data` (**private**), `tmc/` — published
2026-12-02, commit `b813a4f`, 37M, 589 files, generated once privately
from the verified USA ROM (SHA-1
`b4bd50e4131b027c334547b4524e2dbbd4227130`) with awkitsune @ `dbb54d1`:

- `assets-build/assets/gfx_offsets.h`, `map_offsets.h` — asset
  extraction headers (offsets/declarations only, no game bytes). The
  unified CMake configure fails without them (awkitsune's
  FATAL_ERROR check, kept).
- `data/` — datagen `--no-bake` output: 292 assembly files + 286
  `.rodata.bin` blobs + `rom_manifest.s`/`.txt` (1601 ROM runs,
  13,088,677 bytes left out for the ROM to fill in), `mode.txt` =
  `rom`, `sources.txt`, `types.json`, `ram.s`, `ram_map.s`,
  `sound_map.s`, `script_tag.h`, `notes.txt`. The `.s` files and
  `sources.txt` carry the absolute generation path recorded in
  `generation-prefix.txt`; the workflow rewrites that prefix to the
  fetched location before configure (only text files carry it —
  verified: no `.rodata.bin` does).
- `state_map.c` — pre-generated save-state pointer map
  (`datagen.statemap`, 751 variables, 376 slot/block types, 14 heap
  sites).
- `datagen.stamp` — touched at publish; the workflow touches it
  again after fetching.
- `generation-prefix.txt` — the absolute path baked into `data/` at
  generation time, for the fetch-time rewrite.

The workflow fetches it with the `GAME_DATA_TOKEN` repository secret
(a fine-grained PAT with read access to that repo — only the user can
create it). No datagen, statemap, Python venv or GBA toolchain is
needed in CI.

## Regenerating (private machine only, never in CI)

1. `arm-none-eabi-gcc` + agbcc (`pret/agbcc`, `sh build.sh &&
   sh install.sh`) + Python venv from `port/requirements.txt`.
2. Copy the verified USA ROM to `baserom.gba` in an awkitsune
   checkout.
3. Build host tools (`cmake -S tools ...` + `cmake --build ...
   --target install`), then `make` (GBA build, must end `tmc.gba:
   OK` and be byte-identical to the ROM).
4. `python -m datagen --root . --gba-build build/USA --out
   build/native/data --no-bake` (needs a macOS SDK for libclang, or
   the fake-SDK shim used on 2026-12-02: minimal
   stdint/string/stdio/stdlib/math/setjmp headers + an `xcrun` shim
   answering `--show-sdk-path`).
5. `python -m datagen.statemap --root . --gba-build build/USA
   --include build/native/data --sources state_sources.txt --out
   build/native/state_map.c --jobs 4` (state_sources.txt = `find src
   -name '*.c'` minus `src/eeprom.c`, plus the port state sources
   from awkitsune's `port/CMakeLists.txt`).
6. Replace `tmc/` in the data repo with the fresh outputs and push.

If the game/port sources change, `state_map.c` must be regenerated
(step 5) — it is a build input either way. Save states themselves
are out of scope for phase 5, but the map is still required: the
`tmc_port` target lists it as a source.

## Lifecycle (differs from ALTTP)

Upstream has no teardown either, but the shape is different: the
game thread parks forever if stopped, so there is no stop at all.
`FrontendStartGame` once per process; park on quit-to-picker
(`FrontendSetPaused(true)` + audio stopped) and resume in place;
reset to the title screen via `FrontendRequestReset` (the game's own
soft reset). A fresh process launch starts clean. RAM does not grow
across park/resume cycles because nothing is re-allocated.
