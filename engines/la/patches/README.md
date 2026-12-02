# Patches — Link's Awakening (LinksAwakening v0.1.0 @ 58437d3, gb-recompiled @ c50ca3c)

No upstream files are modified. The vendored trees
(`linksawakening/` and its `gbrecomp/` runtime) are byte-identical to
the pinned commits, and the app does not build upstream's
`rom_main.c`, its `CMakeLists.txt`, or `platform_sdl.cpp`.

The iOS glue is new code, not a patch:

- `engines/la/la_host.h` + `engines/la/la_host.c` — the C API the
  launcher calls (`la_start`, `la_step`, `la_stop`, `la_reset`,
  `la_render_audio`, `la_set_paused`, `la_save_sram`,
  `la_is_running`), the 59.7275 Hz pacer (ported from Zelda II's
  `AudioPacer`), the stereo audio ring, and the save-path setup.
- `engines/la/platform_ios.c` — the iOS platform backend: all 13
  `gb_platform_*` functions (the three debug entry points are no-op
  stubs) + the `GBPlatformCallbacks` (audio push, battery RAM at
  `Documents/la/linksawakening.sav`, RTC no-ops, serial stubs).

## What the glue re-implements (mirroring upstream frontends)

| Upstream piece | Host-glue treatment |
|---|---|
| `rom_main.c` `frame()` (`gb_run_frame` → `frame_done` check → `gb_get_framebuffer` → render → `gb_reset_frame`) | Mirrored in `la_step`, driven by the launcher's CADisplayLink instead of the SDL while-loop (the Emscripten port's host-driven shape). |
| `rom_main.c` startup (`gb_context_create(NULL)` → `gb_platform_init` → `gb_platform_register_context` → `rom_init`) | Mirrored in `la_start`, same order (register before `rom_init` so the save loads during `gb_context_load_rom`). |
| `platform_sdl.cpp` audio ring (`on_audio_sample` → ring → SDL audio callback) | Mirrored with AVAudioEngine instead of SDL: `on_audio_sample` pushes into the host ring, `la_render_audio` drains it. SDL audio is gone entirely. |
| `platform_sdl.cpp` poll-based joypad rebuild | Mirrored: the shared input mask is translated into `g_joypad_dpad` / `g_joypad_buttons` from scratch every frame. |
| `platform_sdl.cpp` `sdl_load/save_battery_ram` (file next to the exe) | Mirrored at the fixed `Documents/la/linksawakening.sav` path, with an atomic write (temp file + rename). |
| `platform_3ds.c` / console backends (no SDL, callbacks + stubs) | The shape `platform_ios.c` follows; the 3DS backend is the closest precedent for a non-SDL platform. |
| `z2-ios` `AudioPacer` + `pace_steps` (Zelda II) | Ported as C in `la_host.c` (wall-clock accumulation, 0..=5 steps per tick, FIFO-depth nudge rate-limited to 1/s), with the game clock 59.7275 Hz instead of 60.0988 Hz. |
| SDL2 window / renderer / event loop, ImGui menu, asset viewer, multiplayer (`la-mp`), save states (F5/F7) | Dropped. Menu/asset-viewer are the runtime's own stubs; multiplayer is forced off; save states are out of scope (battery save only). |

## Lifecycle

Upstream has no teardown for the `GBContext` either (`rom_main.c`
destroys it only at process exit), so phase 3 parks like ALTTP:
start once per process, `la_stop()` saves SRAM and silences audio,
relaunch is `la_reset()` + unpause. A fresh process launch starts
clean. The context is never destroyed in-process, so the destroy-time
auto-save never runs — the save is written explicitly by
`la_save_sram()` / `la_stop()` instead.

## Generated code

`gen/` (`rom.h`, `rom.c`, `rom_rom.c`) is recompiler output from the
user's own ROM — never in the public repo, never in CI's source tree.
It is fetched from the private data repo before configure (see
`engines/la/README.md` and the workflow's LA data-fetch step).
