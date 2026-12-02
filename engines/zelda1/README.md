# The Legend of Zelda (NES, 1986) — engine notes

## What it is

- Game: `jorimwalter/LegendOfZeldaNESRecomp` v1.12.4 @ `33855145`
  (the game repo — extras, configs, docs).
- Framework: `mstan/nesrecomp` @ `41a3354` (the cycle-accurate 6502
  recompilation engine — machine, PPU, APU, mapper, hooks, render).
- Both vendored unmodified under `engines/zelda1/` (game repo minus
  its `nesrecomp/` + `recomp-ui/` submodule dirs, which were empty;
  framework minus `.git`). See `patches/README.md`.

## Licence

Both repos are **PolyForm Noncommercial 1.0.0**, plus a
`PERMISSIONS.md` additional grant (same shape in both: donations/ads
permitted, free access required). Private personal use is a permitted
purpose. The app must stay private and free — see
`docs/LICENSES.md`. The game repo's `LICENSE` + `PERMISSIONS.md`
and the framework's are vendored with the code; keep them.

## Verdict: feasible, as a beta

Full findings + exact plan (as implemented):
`~/workspace/zelda-unified/phase4-notes.md` (kept out of this repo).

The legacy bugs do NOT describe this release: `docs/README.md`
states `ISSUES.md` is the older investigation log and does not
describe the current release's acceptance status; the cave soft-lock
/ enemies-don't-spawn bugs are legacy-backend issues (that backend is
removed); the cycle backend's v1.10.0 focused checks explicitly cover
cave / Level 1 entry and exit and lethal enemy contact. Full-game
audit is still open (later dungeons, bosses, both quests
unvalidated) — ship as a beta.

## How it embeds

The engine is host-driven — the launcher steps one frame at a time
on its CADisplayLink, exactly like A Link to the Past and Zelda II.
No SDL, no session, no mods, no recomp-ui, no game extras in the iOS
path. The public seam is `cyc_core.h` + `cyc_run.h`:

- Boot: `cyc_set_region(NTSC)` → `cyc_load_ines(rom, size)` →
  `cyc_nvram_import(0, save, size)` → `cyc_set_console(NES)` →
  `cyc_power_on(0)` → `cyc_run_power_on()` → `cyc_audio_enable(44100)`.
  (`cyc_session_start` is NOT called — mods + extras not linked.)
- Per frame: `cyc_set_controller(0, byte)` → `cyc_run_frame()` →
  `cyc_frame_argb()` (256×240 ARGB8888) → `cyc_audio_read()` (mono
  int16 at 44,100 Hz, duplicated to stereo by the glue).
- Input byte is MSB-first: A=bit7, B=bit6, Select=bit5, Start=bit4,
  Up=bit3, Down=bit2, Left=bit1, Right=bit0 — the OPPOSITE bit order
  from Zelda II's LSB-first byte. The glue translates the shared
  input mask; the launcher has its own `ZELDA1NESPadByte`.
- Saves: battery SRAM via `cyc_nvram_size/export/import`, region 0,
  to `Documents/zelda1/zelda1.sav` (atomic temp + rename), on quit /
  background. `cyc_power_on` preserves the committed NVRAM, so
  Reset to Title keeps SRAM.
- Lifecycle: start once per process, park on quit (stop stepping,
  save SRAM), resume in place; Reset to Title re-runs load +
  power-on (no explicit reset API).

## Build shape

`nesrecomp_add_cycle_game` is executable-only, so the iOS CMake
does NOT call it. It replicates configure-time codegen: the workflow
builds the host `NESRecomp` binary first (pure C11, zero deps, host
compiler), then CMake runs
`tools/cyc/prepare_project.py --rom <fetched ROM> --recompiler <host
NESRecomp> --out <build>/cycle-zelda1 --game <stock toml> --seeds …
--captures …` at configure time, includes the generated
`sources.cmake`, and builds `add_library(zelda1 STATIC …)` from:

- machine core: `cpu6502.c`, `cpu6502_interp.c`, `hw_machine.c`,
  `hw_mapper.c`, `vendor/emu2413/emu2413.c`, `hw_ppu.c`, `hw_apu.c`,
  `hw_palette.c`, `cyc_trace.c`, `cyc_ring.c`, `cyc_run.c`,
  `cyc_ramview.c`, `cyc_overlay.c`;
- hooks/mods: `cyc_hooks.c`, `cyc_mod.c`,
  `runner/src/mod_function_hooks.c`, `runner/src/mod_savestate.c`,
  `cyc_state.c` (`cyc_mod.c` needs its `cyc_snapshot_*` functions —
  exactly as the framework's own
  `NESRECOMP_CYC_SCHEDULER_SOURCES` pairs them);
- render/video/disk: `cyc_render.c`, `cyc_video.c`,
  `cyc_disk_none.c`. NOT `cyc_hdpack.c`: it is an optional component
  (added only by `hdpack.cmake`) whose header includes SDL.h
  unconditionally; `hw_ppu.c`'s `cyc_hdpack_*` calls are all guarded
  by `#ifdef NESRECOMP_CYCLE_HDPACK`, which the iOS build does not
  define, so nothing references it;
- generated `game_cyc*.c`;
- glue: `engines/zelda1/host/zelda1_host.c` +
  `recomp_persistence/atomic_file.c` (see below).

Excluded (verified by dependency greps — no core file references
them): `cyc_host.c` (defines `main()` + CLI + exe-dir save logic),
`cyc_sdl.c`, `cyc_session.c` (calls `nes_mod_runtime_*` in C++
`mod_runtime.cpp`, not linked), `cyc_state.c` / `cyc_replay.c`,
`cyc_widescreen.c`, `cyc_cheat.c`, `cyc_host_extras_none.c` (weak
`cyc_host_extras` — only needed if session linked),
`cyc_diagnostics.c`, `cyc_path_report.c`, `cyc_accuracycoin.c`,
`runner/src/rollback/nes_session_config.c`, recomp-ui, `shared-cores/*`,
recomp-net, retcomm-rbengine (submodules — NOT vendored).

Three mod-runtime stubs were considered (`nes_mod_hd_pack` → NULL,
`nes_mod_lock_hd_pack` → no-op, `nes_mod_register_activation_plugin`
→ 0 — the symbols `cyc_hdpack.c` references from the unlinked C++
`mod_runtime.cpp`). They turned out to be UNNEEDED and were deleted:
once `cyc_hdpack.c` was excluded, the link proved nothing in the
minimal library references any `nes_mod_*` symbol (the other
`nes_mod_*` names resolve from the included `mod_savestate.c`).
If a future source is added that references them, the link will say
so — add the stub then, not before.

`cyc_state.c` needs `recomp_persistence/atomic_file.h`, a header from
the `mstan/recomp-persistence-core` submodule, which was never
initialized and is NOT vendored. The glue provides a minimal
replacement (`host/recomp_persistence/atomic_file.h` + `.c`, our own
code) for the one function it uses (`recomp_atomic_file_store`,
temp file + rename; only called by `cyc_state_save_file`, a path the
unified app never takes — saves go through `cyc_nvram_export`).

Compile: C11, `-fvisibility=hidden`, include dirs `runner/cyc` +
`runner/include` + `common/`, defines
`NESRECOMP_NATIVE_PRG_GUARDS=1`, `NESRECOMP_ISOLATED_NATIVE=1`,
`NESRECOMP_BUILD_INPUT_PATHS=0`,
`NESRECOMP_DEBUG_RINGS=$<IF:$<CONFIG:Debug>,1,0>` (same as the
game's own player program). Link `m` on Unix.

## ROM gate

The USA **PRG0** dump only: 131,088 bytes headered (or 131,072 bare),
PRG CRC32 `3fe272fb`, PRG SHA-1
`a12d74c73a0481599a5d832361d168f4737bbcf6`. PRG1 / Rev A (PRG CRC
`eaf7ed72`) is explicitly NOT supported. The ROM is needed at build
time (configure-time 6502→C translation) AND at runtime (the launcher
prompts for it and validates it). Build time: the workflow fetches it
from the private data repo (`zelda-unified-data`, `zelda1/zelda.nes`,
`GAME_DATA_TOKEN`) before configure — never in git, only transient
on the runner. Runtime: imported by the user on the phone into
`Documents/zelda1/zelda.nes`, validated by `zelda1_validate_rom`
before it is accepted.

## Symbol collisions

None. The cycle backend has NO `func_*` symbols (legacy only).
Generated program surface is the `cyc_native_*` API
(`cyc_native_run`, `cyc_native_has`, `cyc_native_prg_guard_available`,
`cyc_native_prg_code_byte`, …) + `cyc_bits` / `cyc_chunks` / `cyc_rv*`
internals, all `cyc_`-prefixed; `cycp0_` applies only for
multi-image builds. `g_ram` is a MACRO, not a symbol
(`cyc_presentation.h:10` `#define g_ram cyc_presentation_ram`) — the
ALTTP `g_ram` collision does not occur. `g_controller1_buttons` is a
real framework global but the glue doesn't touch it (input via public
`cyc_set_controller()`). Only Zelda 1 uses this framework. Hidden
visibility on the engine target + the CI link test is the empirical
check.

## Host glue API (`engines/zelda1/host/zelda1_host.h`)

Pure C (no ObjC needed — the engine is C and the launcher calls C
functions). Mirrors `zelda_alttp_host.h` / the z2-ios shape:

- `zelda1_validate_rom(path)` — headered or bare, PRG CRC32 + PRG
  SHA-1. CRC32 + SHA-1 are small inline implementations in the glue
  (no dependency), testable on any host.
- `zelda1_start(rom_path, save_path)` — load, import SRAM, power on,
  enable audio at 44,100 Hz.
- `zelda1_step(pad_byte, pixels, pitch)` — the glue owns the pacer
  (NTSC 60.0988 Hz vs 60 Hz display): 0, 1 or 2 frames per tick, cap
  2, backlog dropped after a stall. Steps, drains audio into the
  glue FIFO, blits the latest 256×240 ARGB frame. Black when not
  running; frozen frame when paused.
- `zelda1_render_audio(out, frames)` — stereo interleaved from the
  glue FIFO (main thread fills, audio thread drains only; underrun
  pads with the last sample). Silence when not running.
- `zelda1_set_paused(bool)`, `zelda1_save_sram()` (atomic),
  `zelda1_reset()` (power on again, SRAM preserved),
  `zelda1_stop()` (save + park), `zelda1_is_running()`.

Audio threading: every engine call happens on the main thread. The
engine's APU ring is drained on the main thread after each stepped
frame into the glue FIFO; the audio thread only ever touches the
FIFO (under a mutex), never the engine. That matches the
framework's own SDL host, which also drains after each frame on its
main thread.

## Controls

NES set (A/B + Start/Select). A = sword, B = item. The button set is
the same `ZELDAPadButtonSetNES` as Zelda II; B gets the sword icon
per the v0.1.2 table.

## Known limits

- Beta: full-game audit open (later dungeons, bosses, both quests
  unvalidated).
- No iOS prior art for this framework — the real build test is CI,
  the real functional test is on-device.
- The host recompiler is required for the iOS (cross) build; the
  pre-generated-sources alternative is NOT supported
  (`prepare_project.py` always runs the host recompiler at configure;
  generated code is never committed).
