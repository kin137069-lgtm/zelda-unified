# Zelda Unified — architecture (condensed)

Full design investigation: `~/workspace/zelda-unified/plan-first-four.md`
(kept out of this repo). This file is the condensed record of what
phase 1 actually builds.

## Shape

One Xcode app target, one engine static library per game, one UIKit
launcher. Phase 1: launcher + A Link to the Past only. Phase 2 adds
Zelda II (z2rs) as the second engine, same launcher, same Metal view,
same AVAudioEngine audio path.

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
├── engines/zelda2/                 pinned troyedwardsjr/z2rs v0.6.0 @ 4c5e344 + z2-ios glue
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

## Phase 2 — Zelda II (z2rs v0.6.0 @ 4c5e344)

Full findings + exact plan (as implemented):
`~/workspace/zelda-unified/phase2-notes.md` (kept out of this repo).

The engine is a 6502 interpreter with Rust routines swapped in via
traps — not a standalone reimplementation — and the user accepted
that as native for the app (2026-12-02). It fits the host-driven
model exactly, with no fallback needed: `Game::step(input)` is
already a single-frame step at 60.0988 Hz, `frame_indexed()` is
already a 256×240 CPU framebuffer, and audio is already a PCM FIFO
(mono i16 at 44,100 Hz, ~735 samples/frame). There is no SDL and no
winit in the iOS path at all.

**Dependency decision:** the iOS crate (`z2-ios`, staticlib) depends
directly on the four core crates (`z2-core`, `z2-apu`, `z2-assets`,
`z2-ppu`) — the `z2-web` dependency set — NOT on `z2-native`, which
would drag in winit/pixels/cpal/egui plus `gilrs` (no iOS backend)
for a windowed loop the host never calls. The core crates contain
zero platform-specific code; the only build script is
`z2-core/build.rs` (dependency-free, reads `ram-map.toml` from the
workspace root), which is why the vendor is a full copy with zero
patches — the only upstream change is one line in the vendored
workspace members list (see `engines/zelda2/patches/README.md`).

**Host wiring:** `EngineHostViewController` branches on the game —
same Metal view, same AVAudioEngine node, same CADisplayLink. Frame
geometry is per-game (ALTTP 256×224, Zelda II 256×240); the
framebuffer, texture, and aspect-fit all use the per-game dims. The
shared input mask translates to the NES pad byte (LSB-first A=0 …
Right=7). Zelda II uses the NES button set (A/B + Start/Select, B =
sword icon, Start = II pause glyph) and its own import flow: the ROM
itself is imported (`.nes`, hash-gated by the engine's own
`verify_body` — body CRC32 `BA322865`, SHA1 `11333adb…d26`) into
`Documents/zelda2/zelda2.nes`; saves are `Documents/zelda2/sram.sav`
(8 KiB raw WRAM, autosaved every 600 frames + quit + background,
only when `exec_errors == 0`). No `assets.bin` (no game code reads
it). The merged-IPA pattern does not apply to Zelda II: the ROM is
his file, imported on the phone, never in git/CI.

**Frame pacing is mandatory, not optional:** 60.0988 Hz game vs
60 Hz display — the glue ports upstream's `AudioPacer` + `pace_steps`
(0..=5 steps per tick from wall-clock accumulation, FIFO-depth nudge
rate-limited to once per second) or the FIFO drifts ~72 samples/sec.

**Build:** CMake Cargo step (`cargo build --release --target
aarch64-apple-ios -p z2-ios`, target dir under the CMake binary dir)
+ workflow Rust step (pinned toolchain 1.100.1 + target add). The
Rust staticlib needs `-framework Security` (std's getrandom). Host
test (Linux): 9 unit tests in the crate (pacer + ROM-gate negatives
+ synthetic `Game::new()` step/audio/blit smoke test, no ROM) plus a
C harness against the built staticlib — the real playthrough test
needs his USA ROM on device.

## Phase 5 — The Minish Cap (thread-owned engine)

Minish Cap is the first engine the launcher does **not** step. The
awkitsune port runs `AgbMain()` on its own game thread
(`port/src/apple/game.c`); the launcher feeds keys, copies the
newest published frame, and drives `DisplaySyncTick` from its display
link (display-sync pacing at the display's rate; the accurate 59.73
Hz timer is the engine's own fallback). One shared Metal view still
presents the frame — 240×160 BGRA8 into a BGRA8Unorm texture, same
path as ALTTP, sized per game. Audio is the port's own RemoteIO unit
(`port/src/apple/audio.c`), started after the launcher activates the
shared AVAudioSession — not the launcher's AVAudioEngine node.

Lifecycle differs from ALTTP: park on quit-to-picker (pause at a loop
boundary + audio stopped) and **resume in place** — no reset, the
game keeps its exact spot. Reset to the title screen is a separate
menu action through the game's own soft reset
(`FrontendRequestReset`). `FrontendStopGame` is never called: it
parks the game thread forever with no restart in-process.

The build carries no game data (`--no-bake`): extraction headers,
the pre-generated data dir + stamp, and the pre-generated
`state_map.c` are fetched from the private data repo
`kin137069-lgtm/zelda-unified-data` before CMake configure (secret
`GAME_DATA_TOKEN`); no datagen or statemap runs in CI. The generated
files carry the absolute generation path — the workflow rewrites it
to the fetched location before configure. At runtime the imported
USA ROM (SHA-1 `b4bd50e4…`, checked at import and again at
extraction) is extracted on-device into `Documents/tmc/gamedata.bin`;
the ROM is kept so the cache can be re-extracted. The save is the
8 KB EEPROM image at `Documents/tmc.sav`, written through on every
block write.

Controls: the GBA set (D-pad + A/B + L/R + Start/Select). B carries
the sword picture, Start the II pause glyph (the v0.1.2 icon table
already listed Minish Cap). The overlay gains a ⏩ fast-forward
button for the GBA set (held, up to 4×, movable in the editor like
any control). No widescreen (240×160), no GPU PPU, no save-states UI.
