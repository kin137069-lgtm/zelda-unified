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

## Phase 4 — The Legend of Zelda (NESRecomp cycle backend)

Full findings + exact plan (as implemented):
`~/workspace/zelda-unified/phase4-notes.md` (kept out of this repo).

The engine is `jorimwalter/LegendOfZeldaNESRecomp` v1.12.4 @ 33855145
on the `mstan/nesrecomp` cycle backend @ 41a3354 — a cycle-accurate
6502 recompilation (game code translated to C at configure time), no
JIT, no SDL. It fits the host-driven model exactly: the public seam
is `cyc_core.h` + `cyc_run.h` (boot → `cyc_set_controller` +
`cyc_run_frame` per tick → `cyc_frame_argb()` 256×240 ARGB8888 →
`cyc_audio_read()` mono int16 at 44,100 Hz). No SDL, no session, no
mods, no recomp-ui, no game extras in the iOS path.

**Verdict: feasible, as a beta.** The legacy bugs do not describe
this release (`ISSUES.md` is the older investigation log; the legacy
backend is removed; the cycle backend's v1.10.0 checks cover cave /
Level 1 entry and exit and lethal enemy contact). Full-game audit is
still open (later dungeons, bosses, both quests unvalidated).

**Build:** `nesrecomp_add_cycle_game` is executable-only, so the iOS
CMake does not call it — it replicates configure-time codegen
(`prepare_project.py` + a host-built `NESRecomp` binary, built by the
workflow with the host compiler before configure) and builds a
`zelda1` static library from the minimal source set (machine core +
hooks/mods + render/video/disk + generated `game_cyc*.c` +
glue). The pre-generated-sources alternative is not supported
(`prepare_project.py` always runs the host recompiler; generated code
is never committed). The ROM is a private build input
(`zelda-unified-data`, `zelda1/zelda.nes`, fetched with
`GAME_DATA_TOKEN` before configure) and is also imported by the user
on the phone at runtime.

**Host wiring:** `EngineHostViewController` branches on the game —
same Metal view, same AVAudioEngine node, same CADisplayLink. Frame
geometry is per-game (ALTTP 256×224, Zelda 1 256×240). The input byte
is MSB-first (A=bit7 … Right=bit0) — the opposite order from Zelda
II's LSB-first byte — translated by `ZELDA1NESPadByte` in the
controller. The glue owns the pacer (NTSC 60.0988 Hz, 0/1/2 frames
per tick) and a mono audio FIFO (main thread fills after each stepped
frame, audio thread drains only). Saves are battery SRAM to
`Documents/zelda1/zelda1.sav` (atomic), on quit + background.
`cyc_power_on` preserves the committed NVRAM, so Reset to Title
keeps SRAM. The ROM gate is PRG0 only (PRG CRC32 `3fe272fb`, PRG
SHA-1 `a12d74c7…bcf6`); PRG1 / Rev A is rejected.

**Symbol collisions: none.** The cycle backend has no `func_*`
symbols; the generated surface is `cyc_native_*` + `cyc_`-prefixed
internals; `g_ram` is a macro, not a symbol; the glue never touches
`g_controller1_buttons`. Hidden visibility on the engine target +
the CI link test is the empirical check.

**Host test (Linux):** builds the host recompiler with gcc, runs the
same configure-time codegen on the verified ROM, links the library +
glue + a harness, and checks: ROM gate accepts the verified ROM and
rejects garbage / wrong-size / PRG1; the title is non-black and
animated (sampled at tick 60 — by tick 900 the game has faded the
title to black and started its attract demo, which is correct game
behaviour, not a dead PPU; the demo's colours return by tick 1800);
audio is non-zero 44.1 kHz stereo; SRAM survives a stop/start
round-trip (8192-byte save file); reset returns to the title;
the exact undefined-symbol set at link time is enumerated (no
mod-runtime stubs needed — the link proved nothing references those
symbols). Lesson recorded here: the glue uses `strdup`, which is
POSIX — under a strict `-std=c11` build it is undeclared, the
pointer is truncated to `int`, and `zelda1_save_sram` segfaults;
`_POSIX_C_SOURCE=200809L` is set in the glue, on the host-test
command line, and on the zelda1 CMake target, and the host test
builds with `-Werror=implicit-function-declaration` and never `-w`.
The real playthrough test is on-device.
