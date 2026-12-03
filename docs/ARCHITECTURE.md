# Zelda Unified — architecture (condensed)

Full design investigation: `~/workspace/zelda-unified/plan-first-four.md`
(kept out of this repo). This file is the condensed record of what
phase 1 actually builds.

## Shape

One Xcode app target, one engine static library per game, one UIKit
launcher. Phase 1: launcher + A Link to the Past only. Phase 2 adds
Zelda II (z2rs) as a second engine and Phase 3 adds Link's Awakening
(LinksAwakening) as a third, same launcher, same Metal view, same
AVAudioEngine audio path.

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

## Phase 7: EarthBound (Phase Distorter v0.5 @ d6b5802)

EarthBound joins the app alongside ALTTP, Zelda II and Minish Cap, on branch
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
## Phase 8 — GT Advance 2 (mstan/gbarecomp @ 75540b2)

GT Advance 2: Rally Racing (GBA, 2002) joins the app alongside ALTTP,
Zelda II, Minish Cap and EarthBound, on branch `phase-8-gt`. The shape
is the same (one engine static library + the `gt_*` C API in
`engines/gt/host/`), but the engine and its lifecycle differ in five
ways:

- **Static recompilation, not an emulator.** The game is recompiled
  to ARM64 ahead of time by mstan/gbarecomp (5,674 generated
  functions, `FULLY_STATIC`, 0 dispatch misses over the 7,000-frame
  spike) and runs as native code; the GBA hardware around it (bus,
  PPU, audio, input, EEPROM save) is the framework runtime. No JIT,
  no interpreter of ROM bytes at runtime. Strict-static is the iOS
  gate: `gt_start()` sets `GBARECOMP_STRICT_STATIC=1` and
  `GBARECOMP_SELFHEAL_RECOMPILE=0`, and the configure default for
  self-heal is off too — a device has no toolchain to recompile with,
  so a dispatch miss aborts loudly, never silently bridges.
- **Host-stepped over the runtime's TCP debug seam.** The game core
  runs on its own thread inside `gbarecomp::run_game()` (headless,
  `--tcp 19842` on loopback), and `gt_host` drives it with the TCP
  debug server's `step` / `screenshot` / `audio_samples` commands —
  one `step` round trip per display tick, carrying that frame's
  KEYINPUT, then the 240×160 RGB24 framebuffer (uploaded BGRA8 into
  the shared Metal view, alpha forced to 0xFF) and the mono audio
  drain. There is no SDL window and no SDL event loop; the framework
  builds its headless stub (SDL2 is a soft dependency, pinned off
  at configure so a host SDL2 on the build machine can never leak
  into the iOS link). Audio is **mono at 65,536 Hz** — the guest
  mixer rate once the game's sound engine starts (32,768 Hz during
  boot; the host renders at 65,536 Hz and the ring's last-sample
  hold absorbs the early difference) — duplicated to stereo by the
  host, so the host runs a
  third AVAudioEngine node at 65,536 Hz beside ALTTP's 44.1 kHz and
  EarthBound's 32 kHz nodes (the engine is rebuilt when the rate
  changes).
- **The vendored framework is patched, not pristine.** Six small
  patches (see `engines/gt/patches/README.md`): `StackedThread` (an
  explicitly-sized thread — iOS secondary threads default to 512 KiB,
  the guest needs the framework's 256 MiB mobile reservation),
  the stack guard on Apple (Linux-only upstream), the TCP game
  thread on the mobile reservation, a `flush_save` TCP command
  (the TCP path otherwise flushes the battery save only on exit),
  a no-`system()` stub for the overlay compiler on Apple (the
  iOS SDK bans `system()` outright), and direct native-program
  selection (Patch 6 — lets a second generated program in the same
  executable be selected per run; added for GT Advance 3, see
  Phase 9).
  The mGBA oracle (`third_party/mgba`) is not vendored — it was
  spike-only.
- **Stop-on-quit lifecycle, EarthBound-style.** `run_game()` cannot
  be restarted in-process once it returns, so `gt_stop()` quits the
  server (which flushes the EEPROM save), closes the socket and
  joins the server thread with a 5 s bound (then detaches, loudly,
  rather than hanging the UI on a wedged game thread). Quitting to
  the picker and relaunching starts fresh from the kept ROM + save,
  back at the title screen. Pause is not stepping (the guest's
  timing is driven by step calls, so not stepping freezes it
  exactly); backgrounding calls `gt_save()`.
- **Driving layout, GBA set.** D-pad steers, A accelerates, B
  brakes/reverses, L shifts down, R shifts up, Start pauses, Select
  changes view. The chords need no special handling — the overlay
  holds all pressed buttons in the mask at once (A+B nitro, L+R
  handbrake, L+R+A emergency brake). The save is EEPROM (8 KB,
  `Documents/gt2/gt2.sav`, atomic temp+rename by the runtime), not
  SRAM. The ROM is hash-gated at import (8,388,608 bytes, SHA-1
  `7a7c2a76…`, the USA dump only) and re-verified by the runtime at
  boot; the generated code comes from the private data repo
  (`gt2/`, fetched by the workflow before configure), never from
  git or CI.

Completeness is bounded, not certified: the spike proved the boot
path framebuffer byte-identical to the mGBA oracle and drove 7,000
frames (boot → title → menu → Round 1 Australia → garage → 64 s of
racing) with no misses, but the EEPROM leg-completion save was never
demonstrated — in every spike path the car never finished leg 1, so
the game never wrote its EEPROM and no `.sav` ever appeared. A save
round-trip test needs a longer drive and is still open. Phase 8
ships as a beta.

## Phase 9 — GT Advance 3 (mstan/gbarecomp @ 75540b2, second program)

GT Advance 3: Pro Concept Racing (GBA, 2002) joins the app on branch
`phase-9-gt3`, on the same framework as Phase 8 — same TCP seam, same
driving layout, same stop-on-quit lifecycle, same `gt3_*` host shape.
It differs in one structural way: it is a SECOND generated native
program in the same executable, and GT2's and GT3's generated code
define the same symbols unprefixed (838 colliding symbols:
`kDispatchTable`, `kDispatchTableLen`, `gf_*`).

- **Prefixed generation.** GT3 is generated with
  `--output-prefix gt3_` (symbols `gt3_gf_*`,
  `gt3_kDispatchTable`, descriptor `gt3_kNativeProgram`; no
  auto-registration static initializers). GT2 stays the stock
  unprefixed program. Regeneration verified byte-equivalent to the
  final spike generation modulo the prefix (7,928 functions, 359 RAM
  templates, 58,730-entry dispatch table).
- **Direct program selection (Patch 6).** A minimal vendored-framework
  addition: `RunOptions::select_native_program`, installed by
  `run_game()` after ROM verification. The mods catalog was ruled out
  — it needs the mods runtime plus a package catalog on disk, and on
  iOS the executable dir is the read-only signed bundle. A
  pre-installed selection cannot work either: `run_game()` clears any
  selection at entry (which is also what protects GT2 from a stale GT3
  selection in the same process). Validation is loud: a missing/empty
  dispatch table fails the run. See `engines/gt/patches/README.md`
  and `~/workspace/zelda-unified/phase9-notes.md`.
- **The symbol map is published but not built in.**
  `gt3_symbol_map.cpp` ships in the private data repo for offline
  PC → name resolution, but linking it would register into the
  runtime's single global cart map (last-wins) and make GT2's debug
  PCs resolve against GT3 names. GT2 keeps its correct map; GT3
  degrades to raw PCs.
- **What differs in the game itself.** The save is EEPROM 4 Kbit
  (512 B, `Documents/gt3/gt3.sav`) — and unlike GT2, the save
  round-trip IS proven (garage SAVE menu writes it, reload shows the
  cleared-stage dot persisting). Controls are the same shared driving
  layout, but GT3 defines NO button chords (no nitro, no handbrake —
  GT2 rally mechanics); drifting is brake-tap + steer, Select does
  nothing in-game. Audio renders at 65,536 Hz like GT2.

Completeness is bounded, not certified: the spike drove the full path
(boot → title → MODE SELECT → CLASS → GARAGE → RACE → live 3D race →
RESULTS PASSED) with `FULLY_STATIC`, 0 dispatch misses, on both the
16,000-frame race path and the 19,000-frame save path, and the frame
differential (static vs interpreter bridge) matched 7/7 sampled
frames — but only Beginner's Class, first race, Straight course are
verified; later classes/courses and other modes are not. Phase 9
ships as a beta.
## Phase 10 — Colin McRae Rally 2.0 (mstan/gbarecomp @ 75540b2, third program)

Colin McRae Rally 2.0 (GBA, 2002) joins the app on branch
`phase-10-cmr2`, on the same framework as Phases 8–9 — same TCP seam,
same driving layout, same stop-on-quit lifecycle, same `cmr2_*` host
shape. It differs in one structural way: it is a THIRD generated
native program in the same executable, and GT2's and CMR2's generated
code define the same symbols unprefixed (838 colliding symbols:
`kDispatchTable`, `kDispatchTableLen`, `gf_*`).

- **Prefixed generation.** CMR2 is generated with
  `--output-prefix cmr2_` (symbols `cmr2_gf_*`,
  `cmr2_kDispatchTable`, descriptor `cmr2_kNativeProgram`; no
  auto-registration static initializers). GT2 stays the stock
  unprefixed program. Regeneration verified byte-equivalent to the
  final spike generation modulo the prefix (5,022 functions, 281 RAM
  templates, 51,589-entry dispatch table).
- **Direct program selection (Patch 6, reused unchanged).**
  `cmr2_start()` hands `&cmr2_kNativeProgram` to `run_game()` via
  `RunOptions::select_native_program`, installed after ROM
  verification. See `engines/gt/patches/README.md` and
  `~/workspace/zelda-unified/phase10-notes.md`.
- **The symbol map is published but not built in.**
  `cmr2_symbol_map.cpp` ships in the private data repo for offline
  PC → name resolution, but linking it would register into the
  runtime's single global cart map (last-wins) and make GT2's debug
  PCs resolve against CMR2 names. GT2 keeps its correct map; CMR2
  degrades to raw PCs.
- **The `step` trap, fixed from the start.** `cmr2_step` sends
  `"run_frames"` with `n=1`, never `"step"` — the TCP server's
  `"step"` handler never reads the `"keyinput"` field, so keys sent
  with `"step"` are silently dropped (found 2026-12-02 on GT Advance
  3). The host test's full-path drive proves input lands: the menus
  only advance if the keys arrive.
- **What differs in the game itself.** The save is EEPROM 4 Kbit
  (512 B, `Documents/cmr2/cmr2.sav`) — and unlike GT3, the save
  round-trip is NOT proven (the game writes EEPROM only when a stage
  is finished, and no spike drive finished the 6 km Finland stage —
  blind driving, not a recomp bug; same open item as GT2, provable
  on-device by a human driver). Controls are the same shared driving
  layout, but CMR2's L/R are change view / handbrake — there is NO
  gear shifting (the shared layout's L/R shift paddles do not apply).
  Audio renders at 65,536 Hz like GT2. The race-scene sky renders
  blue in the recomp vs orange sunset in the mGBA oracle — visual
  only; game logic, physics, timer and speed all match mGBA.

Completeness is bounded, not certified: the spike drove the full path
(boot → Ubi Soft logo → title → language → main menu → Rally →
Championship → New Game → Novice → one player → name "PL1" → car
select → Automatic → Finland hub → Race → live race, car drives,
gearbox shifts, timer runs) with `FULLY_STATIC`, 0 dispatch misses,
on the 16,000-frame race path, and the prefixed build re-verified it
(final frame byte-identical to the spike, SHA-256 6b51aa83…) — but
only the Finland hub and the first stage's opening are verified;
later countries/stages, other modes, and the 5-car selection are
not. Phase 10 ships as a beta.

## v0.1.7 — bundled ROMs, EarthBound save, racing controls, startup animation

The merged IPA now ships the five import-needed ROMs inside the app
bundle (injected at packaging, never in git or CI — same pattern as
`zelda3_assets.dat` + the picker icons), so every card reads Ready
with no import step. The import screens stay as the fallback: an
imported file always wins, and the CI-built app-only IPA still
contains no game data at all.

- **Bundle-first lookup (GameRegistry).** `dataFilePath` already
  returned the imported file, else the bundled copy; the five ROMs
  are injected under the registry's `dataFileName` (`zelda.nes`,
  `zelda2.nes`, `minishcap.gba`, `gtadvance2.gba`), so Zelda 1,
  Zelda II and GT2 read Ready off the bundled copy through the same
  hash gates the import path uses (PRG CRC `3fe272fb`, body CRC
  `BA322865`, SHA-1 `7a7c2a76…`). EarthBound differs: its data file
  is the `.ebpak` built from the ROM, so `bundledRomPath` returns the
  bundled `earthbound.sfc` and the status is Ready when the pack
  validates OR the bundled ROM validates.
- **First-launch derivation (ZELDABundledData, new).** One serial
  queue, run once per process from the picker: Minish Cap's staged
  extraction (`tmc_extract` → `gamedata.bin`, background), and
  EarthBound's pack build (`earthbound_import_rom`) + save seed. The
  serial queue matters: `RomDataExtract` writes a pid-named temp
  file, so two concurrent extractions would clobber each other — the
  host's synchronous `ensureTMCCache` /
  `ensureEarthBoundPackAndSave` calls before starting a game share
  the queue, so a Play tapped mid-prep waits instead of racing.
- **Status changes.** Minish Cap no longer requires the cache for
  Ready — `tmc_start` re-extracts a missing/stale cache
  synchronously, and the prep extracts it in the background so the
  first Play is normally instant.
- **Start-path fixes (EngineHostViewController).** Zelda 1 now starts
  from `dataFilePath` (it previously read only
  `Documents/zelda1/zelda.nes`, so a bundled ROM showed Ready but
  failed to start). Zelda II seeds the validated bundled ROM into
  `Documents/zelda2/` before `zelda2_start` (ALTTP `.dat` pattern —
  the engine reads the ROM from its data directory). GT2 already
  used `dataFilePath`.
- **EarthBound save.** The bundled `earthbound.srm` (his Game Box M4
  save, 8,192 B) is copied to `Documents/earthbound/earthbound.srm`
  ONLY when no save exists yet — an existing save is the player's
  progress and is never overwritten, including across an
  install-over (Documents survives). A wrong-sized bundled file is
  never copied in. All save paths are otherwise untouched.
- **Startup animation (LibraryViewController).** First appearance
  only: the "Zelda" title (a titleView label) fades + scales in
  (0.35 s), then the game tiles animate in staggered (0.4 s each,
  0.06 s apart, ~0.7 s total). No splash, no delay to playing — the
  picker is interactive throughout. Skipped when Reduce Motion is on.
- **Racing controls (ZELDAPadOverlay + ZELDAPadLook).** Racing games
  (`ZELDAIsRacingGame` in ZELDAPadInput.h — `gt2` now, `gt3` +
  `cmr2` inherit by naming their id there) replace the floating
  compass stick and the bubbles: a FIXED 4-arrow D-pad at the
  bottom-left on a dark base (left/right steer; up/down also drive
  the pedals — up = Up + A accelerate, down = Down + B brake, OR'd
  into the same mask as the pedals, so up+B and down+A both read as
  A+B, which is nitro in GT2; the pad is 4-way only, no diagonals,
  centre/corners neutral, sliding across cells steers live) and
  pedal/paddle buttons (tall green gas + red brake pedals on the
  right, L/R shift paddles at the top, Start/Select stay text
  pills). Letters stay on every racing button; the fast-forward
  button is TMC-only (it was dead in GT2). The arrow pad and the
  pedals work with the layout editor like the other controls
  (drag/pinch/remove/restore, per-game saved layout), the Fixed
  D-pad switch is forced on + disabled for racing, and hit targets
  never shrink (pedals are taller than the bubbles they replace).
  The Zelda/EarthBound games keep the compass stick and the bubbles.
  Known caveat: in menus, the up arrow also acts as confirm (A) and
  the down arrow as cancel/back (B), because the arrows carry the
  pedal bits — menu navigation with the arrows alone selects as it
  moves.
