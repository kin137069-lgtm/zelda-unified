# Link's Awakening — engine sources

Upstream: **sp00nznet/LinksAwakening**, v0.1.0 **`58437d3`** (2026-10-20),
MIT. Runtime: **sp00nznet/gb-recompiled** **`c50ca3c`**, MIT (the
`gbrecomp/` submodule — vendored here from that pin, because the
submodule was never initialised in the research clone).

## Status: beta — playable through dungeons, completion unverified

Upstream's own claim (README + CHANGELOG v0.0.1): "the recompiled game
boots and plays through dungeons on Windows", with screenshots through
Tail Cave (dungeon 1) and zero open gameplay bug reports. There is no
full-playthrough evidence (no Wind Fish egg / final boss / ending) and
the conformance harness that would prove it is not built yet, so this
ships as a beta on the same honesty standard as EarthBound: the picker
must not claim a full playthrough. If on-device testing finds a
progression blocker, that is a bug report to upstream, not a reason to
have held the build.

## What is copied here (and what is not)

Copied from the pinned commits — the whole `LinksAwakening` tree
(`linksawakening/`, including `rom_main.c`, its own `CMakeLists.txt`,
docs and screenshots as reference) with `gbrecomp/` filled in from
the pinned runtime commit. No upstream files are modified (see
`patches/README.md`).

Not built by the app: `linksawakening/rom_main.c` (replaced by
`la_host.c` + `platform_ios.c` — see below), the repo's own
`CMakeLists.txt` (reference only), `gbrecomp/runtime/src/platform_sdl.cpp`
(SDL2 backend — the app builds the explicit source list instead),
the ImGui menu / asset viewer (stubs), multiplayer (`la-mp` — forced
off), the recompiler tool itself (used once, privately, to generate
`gen/`).

New code, written for this app: `la_host.h` / `la_host.c` (the C API
the launcher calls) and `platform_ios.c` (the iOS platform backend —
all 13 `gb_platform_*` functions + the `GBPlatformCallbacks`).

## Game data

The engine needs `gen/rom.c` + `gen/rom_rom.c` + `gen/rom.h`,
generated once from the user's own Link's Awakening DX (USA, Europe)
(Rev 2) ROM (SHA-1 `1c091225688d966928cc74336dbef2e07d12a47c`) with
`gbrecomp rom.gbc -o gen`. Those files are **never** in this repo,
never in CI's source tree: the workflow fetches them from the private
data repo (`kin137069-lgtm/zelda-unified-data`, `la/gen/`) into the
build directory before configure. `rom.c` is stored there gzip-compressed
(`rom.c.gz`, 7.5 MB — the raw file is 105,226,452 bytes, over GitHub's
100 MiB per-file limit); the workflow gunzips it and verifies the
decompressed SHA-1. The ROM bytes are compiled into the binary
(`gen/rom_rom.c` holds them as a C array), so the phone never needs
the `.gbc` — there is no import flow and no import UI. Saves live in
`Documents/la/linksawakening.sav` (32 KiB battery RAM, atomic
write-through).

## Build

Three static libraries in the root `CMakeLists.txt`, all with hidden
symbol visibility; only the `la_*` functions in `la_host.h` are
exported:

- `la_gbrt` — the runtime from the explicit source list (`gbrt.c`,
  `interpreter.c`, `ppu.c`, `audio.c`, `hwtrace.c`,
  `menu_gui_stubs.c`, `asset_viewer_stubs.c`, `platform_ios.c`).
  `LA_HAS_IMGUI=OFF`, `LA_HAS_MULTIPLAYER=OFF`, C11.
- `la_game` — `gen/rom.c` + `gen/rom_rom.c` (include dir `gen/`).
  One 105 MB translation unit; expect 5–15 min on the macOS runner.
  `rom.c` exports only `rom_init` / `rom_run` plus the strong
  `gb_dispatch` / `gb_dispatch_call` (the runtime's copies are weak,
  by design) and `rom_data` / `rom_size` — no collisions with the
  other engines (checked 2026-12-02).
- `la_host` — `la_host.c` + `platform_ios.c`'s glue (C11).

## Framing, audio, input

Host-driven, like ALTTP: the launcher steps the engine on a
CADisplayLink; `la_step` runs the 59.7275 Hz pacer (ported from
Zelda II's `AudioPacer`: wall-clock accumulation, 0..=5 frames per
tick, FIFO-depth nudge rate-limited to once per second) and copies
the finished 160x144 ARGB8888 framebuffer into the shared Metal
texture (`MTLPixelFormatBGRA8Unorm`, nearest-neighbour upscale).
The APU is pure synthesis — no SDL in the audio path — and pushes
stereo int16 PCM at 44,100 Hz into a host ring buffer through
`on_audio_sample`; the launcher's AVAudioEngine source node drains
it via `la_render_audio`. Audio failure never blocks launch.

Input is the shared mask (`ZELDAPadInput.h`, NES set: A/B +
Start/Select), translated each frame into the runtime's active-low
`g_joypad_dpad` / `g_joypad_buttons` globals (dpad Up 0x04 Down
0x08 Left 0x02 Right 0x01; buttons A 0x01 B 0x02 Select 0x04
Start 0x08). The game is a static recomp plus a small interpreter
fallback (`gb_interpret`) for the few jumps the recompiler cannot
resolve — the same shape as Zelda II, which the user already accepted
as native. No JIT anywhere. Link-cable serial is stubbed (0xFF =
no partner); DX has no RTC, so the RTC callbacks are no-ops.

## Lifecycle

`la_start` once per process (`gb_context_create(NULL)` = CGB,
`gb_platform_register_context` before `rom_init` so the save loads
during `gb_context_load_rom`). Quitting parks the engine (`la_stop`:
SRAM saved, audio silenced); relaunch is `la_reset` (title screen,
SRAM kept) + `la_set_paused(false)`. There is no in-process teardown
path, so `gb_context_destroy` never runs in-process — the save is
written explicitly instead. Peak runtime is well under 100 MB
(context ~50 KB + 32 KiB ERAM + 92 KiB framebuffer + ~20 MB mapped
code); no entitlement needed.
