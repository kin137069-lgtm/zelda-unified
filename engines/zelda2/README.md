# Zelda II: The Adventure of Link — engine sources

Upstream: **troyedwardsjr/z2rs**, v0.6.0, commit **`4c5e344`**
(2026-10-22), MIT (see `z2rs/LICENSE`).

## What "native" means here — stated honestly

z2rs is NOT a standalone reimplementation (upstream `PROVENANCE.md`:
"z2rs is also not yet a standalone reimplementation. At run time it
executes your ROM in a 6502 interpreter, and wherever a routine has
been ported it runs the Rust version instead."). The user accepted
this as native for the app (2026-12-02). The engine is a 6502
interpreter with Rust routines swapped in via a trap table (nine
groups, ~70 fixed-bank trap registrations); a one-line switch
(`traps.enabled = false`, pure interpretation) is the diagnostic
fallback if a ported routine ever misbehaves.

## What is copied here (and what is not)

Copied from the pinned commit — the FULL upstream repo (9.5 MB), so
the workspace stays intact and `z2-core/build.rs`'s relative path to
`ram-map.toml` (`../../ram-map.toml`) keeps working with zero patches:

- `Cargo.toml` + `Cargo.lock` (workspace root), `ram-map.toml`
- `crates/` (all 15 crates — the iOS build uses only z2-core, z2-apu,
  z2-assets, z2-ppu, and z2-content transitively; the rest are never
  compiled for iOS), `tools/`, `vendor/`, `android/`, `guide/`,
  `packaging/`, `ports.toml`, `CONTRIBUTING.md`, `LEGAL.md`,
  `LICENSE`, `PROVENANCE.md`, `README.md`, `Makefile`

Not copied: `.git` (the pin is recorded here and in
`docs/ARCHITECTURE.md`).

The only change to an upstream file is ONE line in the vendored
workspace `Cargo.toml` members list — adding `crates/z2-ios` (our
glue crate, see `patches/README.md`). No engine code is patched in
phase 2.

## The iOS glue (our code)

`z2rs/crates/z2-ios/` (`Cargo.toml`, `src/lib.rs`) — `crate-type =
["staticlib"]`, deps = the 4 core crates only (no z2-native, no
winit/pixels/cpal/egui/gilrs, no z2-net, no z2-rando, no z2-render).
It mirrors upstream's own `z2-web` glue (same dependency set, same
trap wiring order, same audio tail) plus `z2-native`'s
`AudioPacer`/`pace_steps` frame pacing, ported as pure functions with
upstream's tests. The C API is `engines/zelda2/host/zelda2_host.h`
(start, step, render_audio, pause, save SRAM, reset, stop,
validate_rom) — the same shape as `zelda_alttp_host.h`. Every export
is wrapped in `catch_unwind` (a panic crossing into ObjC is UB).

Two deliberate deviations from upstream, both documented in the glue:
- `SendApu`: upstream's `Apu` is not `Send` (its `Box<dyn
  DmcSource>` lacks the bound). The only source ever installed is
  `PrgSource` (a `Vec<u8>` — `Send`), and all access is serialized
  by the state mutex on the main thread, so a private `unsafe impl
  Send` wrapper is sound.
- SRAM load: a present-but-wrong-length `sram.sav` is ignored (start
  with empty WRAM) instead of failing the start — a truncated file
  must never brick the game.

## Game data

The engine needs the user's own Zelda II (USA) `.nes` file — the
No-Intro dump (body CRC32 `BA322865`, SHA1
`11333adb723a5975e0ecca3aee8f4747aa8d2d26`), headered or bare. That
file is **never** in this repo, never in CI, never in the IPA. The
app accepts it at runtime through the import screen (Files /
document picker), validates it with the engine's own hash gate
(`z2_assets::rom::verify_body`) before accepting, and stores it in
the app's `Documents/zelda2/` folder. Saves live in
`Documents/zelda2/sram.sav` (8 KiB raw WRAM).

`assets.bin` is NOT needed: no game code reads it (only
`ensure_assets`/tooling), so phase 2 skips extraction entirely.

## Build

Built as a Rust static library (`libz2_ios.a`, `z2_ios` target in the
root `CMakeLists.txt`) via a Cargo step (`cargo build --release
--target aarch64-apple-ios -p z2-ios`, target dir under the CMake
binary dir). The workflow installs the pinned Rust toolchain
(1.100.1) + the `aarch64-apple-ios` target before configure. Only
the `zelda2_*` C functions are exported; Rust's mangled internal
symbols cannot collide with the C engines.
