# Zelda Unified — architecture (condensed)

Full design investigation: `~/workspace/zelda-unified/plan-first-four.md`
(kept out of this repo). This file is the condensed record of what
phase 1 actually builds.

## Shape

One Xcode app target, one engine static library per game, one UIKit
launcher. Phase 1: launcher + A Link to the Past only. Phase 3 adds
Link's Awakening (LinksAwakening) as the second engine, same launcher,
same Metal view, same AVAudioEngine audio path.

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
├── engines/la/                     pinned sp00nznet/LinksAwakening v0.1.0 @ 58437d3 + host glue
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

## Phase 3 — Link's Awakening (LinksAwakening v0.1.0 @ 58437d3, gb-recompiled @ c50ca3c)

Full findings + exact plan (as implemented):
`~/workspace/zelda-unified/phase3-notes.md` (kept out of this repo).

The engine is a static recomp plus a small interpreter fallback
(`gb_interpret`) for the few jumps the recompiler cannot resolve —
the same shape as Zelda II, which the user already accepted as native.
It fits the host-driven model exactly: `gb_run_frame` runs one frame
at 59.7275 Hz, `gb_get_framebuffer` is already a 160×144 ARGB8888 CPU
framebuffer, and audio is already a push callback (`on_audio_sample`,
stereo int16 at 44,100 Hz). There is no SDL in the audio path at all
(the APU is pure synthesis; SDL audio lives only in the desktop
platform backend, which is not built).

**Beta, not certified:** upstream's claim is "boots and plays through
dungeons on Windows" (screenshots through Tail Cave), with zero open
gameplay bug reports — but no full playthrough to the end and no
conformance harness yet. The picker must not claim a full
playthrough. The ROM is compiled into the binary (`gen/rom_rom.c`),
so there is no import flow: the registry marks LA installed once the
binary lands, and saves are `Documents/la/linksawakening.sav` (32 KiB
battery RAM, atomic write-through). `gen/` itself is generated
privately from the user's own DX ROM (SHA-1 `1c091225…`) and fetched
from the private data repo before configure — `rom.c` is stored
gzip-compressed there (raw 105,226,452 B, over GitHub's 100 MiB
per-file limit) and gunzipped + SHA-1-verified by the workflow.

**Host wiring:** `EngineHostViewController` branches on the game —
same Metal view, same AVAudioEngine node, same CADisplayLink. Frame
geometry is per-game (ALTTP 256×224, LA 160×144). The shared input
mask translates to the runtime's active-low joypad globals inside
`la_host.c` (dpad Up 0x04 Down 0x08 Left 0x02 Right 0x01; buttons A
0x01 B 0x02 Select 0x04 Start 0x08). LA uses the NES button set (A/B
+ Start/Select, B = sword icon). The 59.7275 Hz pacer lives in
`la_step` (ported from Zelda II's `AudioPacer`: wall-clock
accumulation, 0..=5 steps per tick, FIFO-depth nudge rate-limited to
once per second).

**Build:** CMake adds `la_gbrt` (explicit source list, NOT the
runtime's CMake — it would drag in `platform_sdl.cpp`), `la_game`
(`gen/rom.c` + `gen/rom_rom.c`) and `la_host`, linked as plain target
entries; `LA_HAS_IMGUI=OFF`, `LA_HAS_MULTIPLAYER=OFF`. The 105 MB
`rom.c` TU takes 5–15 min on the macOS runner (workflow timeout 180
min, Release/`-O2`). `rom.c`'s `gb_dispatch` / `gb_dispatch_call`
are the strong definitions; the runtime's copies are weak by design.
Host test (Linux): headless harness stepping frames — title renders
(non-zero pixels), non-zero audio samples, SRAM round-trip.
