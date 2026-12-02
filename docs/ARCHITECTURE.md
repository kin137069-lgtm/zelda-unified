# Zelda Unified — architecture (condensed)

Full design investigation: `~/workspace/zelda-unified/plan-first-four.md`
(kept out of this repo). This file is the condensed record of what
phase 1 actually builds.

## Shape

One Xcode app target, one engine static library per game, one UIKit
launcher. Phase 1: launcher + A Link to the Past only.

```
zelda-unified/
├── CMakeLists.txt                  superbuild: SDL2 (ExternalProject)
│                                   + zelda3 static lib + launcher app
├── apps/launcher/                  UIKit shell (ObjC) — the only main()
│   ├── main.m                      the app's only main()
│   ├── AppDelegate.m               window + root navigation controller
│   ├── LibraryViewController.*     the picker grid
│   ├── GameImportViewController.*  per-game document-picker import
│   ├── EngineHostViewController.*  hosts one engine's Metal view + overlay
│   ├── GameRegistry.*              the five games' metadata + save paths
│   ├── Info.plist, LaunchScreen.storyboard, Assets.xcassets
├── engines/alttp/                  pinned snesrev/zelda3 @ 45a149d8 + host glue
├── shared/controls/                ZELDAPadOverlay (D-pad + bubble buttons)
└── .github/workflows/ios-app-only.yml
```

## Framing: host-driven (phase-0 spike 0a verdict)

The launcher owns the app and steps the engine one frame at a time on
a `CADisplayLink`, presenting the engine's CPU framebuffer through one
shared Metal view. Audio comes from an AVAudioEngine source node that
pulls `ZeldaRenderAudio()` (see `zelda_alttp_render_audio`); SDL is not
used for audio, video, or events, and never touches the app delegate.
(The audio-only SDL path was tried in v0.1.1 and played silent on
device — SDL's iOS driver opens its device paused and only upstream's
main loop unpauses it, which this host does not have.)

The seam exists upstream: `ZeldaRunFrame(input)` and
`ZeldaDrawPpuFrame(pixel_buffer, pitch, flags)` are SDL-free
(`zelda_rtl.c`, `snes/ppu.c` contain no SDL calls), and
`ZeldaRenderAudio()` is a pure render function the launcher's
AVAudioEngine source node pulls from. The fallback (SDL owns the
delegate while a game runs, the PadMint/BlueWake pattern) was not
needed for ALTTP.

## Entry point

Upstream `src/main.c` is **not compiled**. Its responsibilities live in
`engines/alttp/zelda3/src/zelda_alttp_host.c` — see
`engines/alttp/patches/README.md` for the piece-by-piece mapping.
The engine exposes exactly one API (`zelda_alttp_host.h`): start, step,
pause, save SRAM, reset, stop. The library is built with hidden symbol
visibility; only the `zelda_alttp_*` functions are exported.

## Controls

Shared 2D model (`shared/controls/`): a floating 8-way D-pad (default;
appears where the left thumb lands, with a Fixed toggle in the editor)
+ bubble buttons (kwshd look: coloured disc, white shine top-left,
navy rim, white pressed wash; X/Y add a dashed white ring). Action
buttons carry code-drawn picture icons instead of letters
(ZELDAButtonIcon): ALTTP gets a sword on B, a bomb on Y (the item-use
button — Y, not A, per the engine code), and II on Start; A keeps its
letter (context action). ALTTP set (v0.1.3): D-pad + A/B/Y +
Start/Select only — X/L/R are hidden because they are dead as shipped
(their only reads are gated on ItemSwitchLR, and the shipped zelda3.ini
has ItemSwitchLR = 0). Start/Select sit at the top centre as small
pills (defaults; a saved layout still wins). Y is LIVE: it shows the
item Link has equipped — bow, bombs, hookshot, ... — one code-drawn
glyph per item (ZELDAButtonIconForALTTPItem), driven by the host
accessor zelda_alttp_current_item() (current_item_y, g_ram+0x303);
the generic bomb is the fallback for an id with no glyph yet.
Layout editor: drag to move,
snap-to-grid 0.025, pinch to resize 0.6–1.75×, remove/restore, grid
background. Layouts, opacity (default 0.45) and size are saved per game.

## Presentation

One shared Metal view. The engine renders 256×224 ARGB8888 into a CPU
buffer; the host uploads it into a BGRA8Unorm texture (same byte order
on little-endian arm64) and draws it aspect-fit with a nearest sampler
so the pixels stay crisp. No GPU textures from ROM data, no BC-texture
issue (software PPU → RGBA texture).

## Saves and files

Each game's files live under its own folder in the app container
(`Documents/alttp/`). The host `chdir`s there before starting the
engine, so the engine's CWD-relative paths (`zelda3_assets.dat`,
`zelda3.ini`, `saves/sram.dat`) land in the right place. In-game saves
write SRAM themselves; the launcher also saves SRAM on quit to the
picker and on backgrounding.

## Lifecycle (phase-0 spike 0e verdict)

Upstream has no teardown (`ZeldaInitialize()` has no matching
shutdown; re-running it would leak its allocations). So the engine is
started **once per process** and **parked** on quit to the picker
(SRAM saved, audio paused). Relaunching a parked engine is
`ZeldaReset(true)` — back to the title screen, SRAM kept. A fresh
process launch starts clean. RAM does not grow across park/relaunch
cycles because nothing is re-allocated.

## Rendering defaults

4:3, optional features off: `ExtendedAspectRatio = 4:3`,
`NewRenderer = 0`, `EnhancedMode7 = 0`, `NoSpriteLimits = 0`, all
`[Features]` off, `EnableMSU = false`. The widescreen/enhanced paths
carry the known RAM-mismatch bug reports (upstream #246, #255, #245,
#242); the stock path is the fully-playable one.

## Phase 7: EarthBound (Phase Distorter v0.5 @ d6b5802)

EarthBound joins the app as a second engine beside ALTTP, on branch
`phase-7-earthbound`. The shape is the same (one static-library set
+ the `earthbound_*` C API in `engines/earthbound/host/`), but the
engine and its lifecycle differ in five ways:

- **Static recompilation, not a C port.** The game code runs as
  compiled C++; the SNES hardware around it (CPU model, bus, PPU,
  SPC, DSP) is emulated in C++. No JIT, no interpreter of ROM bytes
  at runtime. The shipped path is the **compatibility runtime**;
  the in-progress native engine / `NativeSession` route is out of
  scope.
- **SDL-free session.** `eb::GameSession` takes explicit controller
  input and has no host clock, SDL window, input polling, file
  access, or presentation-rate policy. `advance_frame(buttons)`
  steps one 60.0988 Hz frame, `native_pixels()` hands over the
  256×224 `0xAARRGGBB` framebuffer, `take_audio_samples()` returns
  stereo int16 PCM at **32,000 Hz** — so the host runs a second
  AVAudioEngine node at 32 kHz beside ALTTP's 44.1 kHz node (the
  engine is rebuilt when the rate changes). The OpenGL presenter
  (`frame_presenter.cpp`) is never built; the host blits into the
  shared Metal view exactly as ALTTP does (alpha forced to 0xFF).
  Ship 256×224 native 4:3 — no widescreen, CRT filter,
  photosensitivity filter, direct rendering, or native sprite
  runtime.
- **Pacing is upstream's.** The glue reuses `eb::FramePacer`
  (60.09881389744051 Hz, header-only) and steps 0/1/2 frames per
  display-link tick by deadline, cap 2. Do not step 1/tick and hope:
  the drift is ~0.0988 frames/second, unbounded.
- **Real teardown.** `GameSession` has a real destructor, so
  `earthbound_stop()` destroys the session outright (SRAM saved
  first) — unlike zelda3, which stays resident. Quitting to the
  picker and relaunching rebuilds the session from the kept image +
  SRAM, back at the title screen. Engine faults (STP / unknown code)
  throw out of `advance_frame`; the glue catches them, destroys
  the session, and the host parks the game with the message — a
  fault never corrupts a save (SRAM is only written on
  quit/background, never mid-frame).
- **The game file is built on the phone.** The user imports their
  own EarthBound (USA) ROM (`.sfc`/`.smc`) in the import screen;
  the engine hash-gates it (SHA-256 `a8fe2226…` — the only dump
  accepted) and writes `Documents/earthbound/earthbound.ebpak`
  (magic `EBCDATA1`, asset ranges only, atomic replace). The donor
  ROM is never kept afterwards and never modified. Saves live in
  `Documents/earthbound/earthbound.srm` (8,192 bytes, atomic
  replace). There is no bundled copy and no merged-IPA pattern for
  this game: the ROM is his file, imported on the phone, never in
  git or CI.

Input is the full SNES set (letters only — EarthBound has no sword,
and its button roles are not the sword/item shape). The pad
translation (shared mask → SNES JOY1 bits 15..4) lives in the glue,
so the host passes `_overlay.inputMask` straight through, as it
does for ALTTP.

Build: the vendored tree is added with `EB_BUILD_FRONTEND=OFF`,
`EB_BUILD_TESTS=OFF`, `EB_PREGENERATED_DIR` set — no Python, no
ca65/ld65, no SDL2, no new workflow toolchain step. The glue links
`eb_session eb_core eb_assets` (+ transitive `eb_scene`,
`eb_audio`, `eb_dsp`, `eb_native_engine`); `eb_native_asset_profiles`
is not linked (`asset_profiles()` already lives in `eb_core`).
No upstream files were modified (see
`engines/earthbound/patches/README.md`).

Completeness is bounded, not certified: a 26,097-frame US audit
replay and a 12,000-frame new-game replay reaching Ness's bedroom
match bsnes pixel-for-pixel, but two upstream test results are
unresolved and no full playthrough exists. Phase 7 ships as a beta.
