# EarthBound — Phase Distorter (phase 7)

EarthBound (SNES, 1994) in the unified app, from TheRunaway5's
**Phase Distorter v0.5**, pinned at commit `d6b5802` ("Add MacOS
support to README"). MIT, in-repo (`phase-distorter/LICENSE`,
Copyright 2026 TheRunaway5).

## What it is

A static recompilation: the US EarthBound assembly is rebuilt into
compiled C++ instruction sites, plus the SPC700 sound driver, with
the SNES hardware (CPU model, bus, PPU, SPC, DSP) emulated in C++.
No JIT, no interpreter of ROM bytes at runtime. The shipped path is
the **compatibility runtime** (translated code + hardware model);
the in-progress native engine / `NativeSession` route is out of
scope.

`eb::GameSession` (`cpp/include/eb/game_session.hpp`) is explicitly
SDL-free and fits the host-driven framing model exactly:
`advance_frame(buttons)` steps one 60.0988 Hz frame,
`native_pixels()` hands over the 256×224 `0xAARRGGBB` framebuffer,
`take_audio_samples()` returns stereo int16 PCM at 32,000 Hz.

## Layout

- `phase-distorter/` — the upstream repo, vendored whole at `d6b5802`
  (see `patches/README.md` for the pruning; no upstream files were
  modified). `EB_PREGENERATED_DIR` points at its `generated/` dir,
  so the build needs no Python, no ca65/ld65, no SDL2, no new
  workflow toolchain step.
- `host/` — the iOS glue (`earthbound_host.h` / `.cpp`): the C API
  the launcher calls, the FramePacer, the audio FIFO, the ARGB→BGRA
  blit, SRAM load/store. Every export wraps its body in try/catch.
- `patches/README.md` — what was (not) changed upstream.

## The game file

The user imports their own EarthBound (USA) ROM (`.sfc`/`.smc`) on
the phone. The import screen hash-gates it (SHA-256
`a8fe2226…` — the only dump accepted; a 512-byte copier header is
accepted) and writes `Documents/earthbound/earthbound.ebpak`
(magic `EBCDATA1`, asset ranges only). The donor ROM is never kept
on the phone after import and never modified. Saves live in
`Documents/earthbound/earthbound.srm` (8,192 bytes, atomic replace).

## What is NOT in phase 7

Widescreen, CRT filter, photosensitivity filter, direct rendering,
native sprite runtime, host sprite resources, the native-session
route, save states (`.PDSNAP`), the ImGui debug panel, MSU-1, Redux,
achievements. The native engine (`eb_native_engine`) is linked only
because `eb_core` depends on it; `GameSession` never uses it in the
compatibility runtime.

## Completeness (honest)

Bounded, not certified: a 26,097-frame US exploration audit replay
and a 12,000-frame new-game input replay reaching Ness's bedroom,
matching bsnes pixel-for-pixel — but two upstream test results are
unresolved and no full playthrough exists. Phase 7 ships as a beta
on the same honesty standard as Link's Awakening: the on-device test
covers title → new game → Onett → first save; full-story completion
is NOT certified.

## Build

`engines/earthbound/phase-distorter/cpp` is added with
`EB_BUILD_FRONTEND=OFF`, `EB_BUILD_TESTS=OFF`,
`EB_PREGENERATED_DIR=<vendored>/generated`. The glue target
`earthbound_host` (C++20, hidden visibility, only the
`earthbound_*` symbols exported) links `eb_session eb_core
eb_assets` (+ transitive `eb_scene`/`eb_audio`/`eb_dsp`/
`eb_native_engine`). It does NOT link `eb_video`, `eb_desktop`,
`eb_imgui`, `eb_debug_panel`, `eb_desktop_support`, `eb_filter`,
`eb_native_audio`, `eb_native_asset_profiles` (unnecessary:
`asset_profiles()` already lives in `eb_core` — `generated_assets.cpp`
is in `EB_CORE_GENERATED_SOURCES`).
