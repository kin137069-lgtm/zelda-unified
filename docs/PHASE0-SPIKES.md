# Phase-0 spikes — verdicts (ALTTP only; 2026-12-01)

Spikes 0c (Rust iOS) and 0f (Zelda 1 re-check) belong to later phases
and were skipped. Spike 0b's full multi-engine link test is deferred
until a second engine exists.

## 0a. SDL vs UIKit — HOST-DRIVEN FRAMING WORKS

Verdict: the launcher owns the app; the engine is stepped one frame at
a time on a CADisplayLink and its CPU framebuffer is presented through
one shared Metal view. SDL is initialised audio-only.

Evidence (read from `snesrev/zelda3` @ `45a149d8`, `src/main.c` +
`src/zelda_rtl.c` + `src/zelda_rtl.h` + `snes/ppu.c`):
- `ZeldaRunFrame(int input)` and `ZeldaDrawPpuFrame(pixel_buffer,
  pitch, flags)` are public functions in `zelda_rtl.h` and contain no
  SDL calls (`zelda_rtl.c` and `snes/ppu.c` have zero `SDL_` references).
- `ZeldaRenderAudio(int16*, samples, channels)` (`src/audio.c:450`) is
  a pure render function; upstream's SDL audio callback only pulls
  blocks from it.
- SDL is used only in `main.c` (window/renderer/events/audio),
  `config.c` (SDL keycodes for the keyboard map), and `spc_player.c`
  (inside `#if WITH_SPC_PLAYER_DEBUGGING`, which is 0 — not compiled).
- Upstream `main()` is preceded by `#undef main` (line 278), which
  defeats SDL's `main`→`SDL_main` rename — the host-driven path avoids
  the issue entirely by not compiling `main.c` at all.
- The PadMint/BlueWake fallback ("SDL owns the delegate while a game
  runs") was not needed for ALTTP.

Residual risk (RESOLVED in v0.1.2): SDL audio-only init under a UIKit
app was a documented pattern, but it played silent on device — SDL's
iOS driver opens its device paused and only upstream's main loop
unpauses it, which this host does not have. The fallback named here
(drive `ZeldaRenderAudio` from an AVAudioEngine source node instead of
the SDL callback) is now the audio path; SDL never touches audio.

## 0b. Link test — DEFERRED (single engine in phase 1)

Phase 1 links one engine only, so there is no cross-engine collision
to test. The ALTTP library is built with `-fvisibility=hidden` and
exactly one exported API surface (`zelda_alttp_*` in
`engines/alttp/host/zelda_alttp_host.h`). The full link test (ALTTP lib
+ LA `gbrt` lib + Zelda 1 generated lib into one throwaway target)
runs when the second engine lands.

## 0d. Data-file generation — DONE, 683,888 bytes

`zelda3_assets.dat` was generated privately on this machine from the
user's verified USA ROM (`zelda3.sfc`, 1,048,576 B, SHA-256
`66871d66be19ad2c34c927d6b14cd8eb6fc3181965b6e517cb361f7316009cfb`):
```
python3 assets/restool.py --extract-from-rom
```
(run from the zelda3 repo root, with `zelda3.sfc` beside it; needs
Python 3 + Pillow + PyYAML). Output: **683,888 bytes**, header
signature valid, 165 assets, SHA-256
`0fe2e4bd75d70f06fb9a74cd3a9cb336c838149b831b56e8792114a89292c793`.
The same command works on his Windows PC. The file is never in git,
never in CI, never in the IPA — the user imports it at runtime.

## 0e. Lifecycle — KEEP RESIDENT + RESET TO RELAUNCH

Verdict: start once per process; park on quit; reset to relaunch.

Evidence: `ZeldaInitialize()` (`zelda_rtl.c:265`) allocates dma/ppu/
sram/SPC state with no matching shutdown — re-running it would leak.
`ZeldaReset(true)` (`zelda_rtl.c:379`) resets dma/ppu/RAM and keeps
SRAM — it is the engine's own in-game reset path (upstream `Ctrl+R`),
so it returns the game to the title screen. `ZeldaWriteSram()` is also
called by the engine itself at in-game save points
(`select_file.c`, `messaging.c`); the launcher additionally saves SRAM
on quit to the picker and on backgrounding.

Acceptance check for the device test: quit to the picker and relaunch
ALTTP repeatedly — RAM must not grow (nothing is re-allocated on a
park/relaunch cycle).
