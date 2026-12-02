# Patches — Zelda II (z2rs v0.6.0 @ 4c5e344)

No upstream engine code is modified. The iOS glue lives in its own
crate, `z2rs/crates/z2-ios/` (see `engines/zelda2/README.md`), and the
only change to an upstream file is ONE line in the vendored workspace
`Cargo.toml` members list:

```diff
     "crates/z2-content",
+    "crates/z2-ios",
     "tools/xtask",
```

Without that line Cargo would not consider `crates/z2-ios` part of
the workspace (it sits under the vendored workspace root), and
`cargo build -p z2-ios` would fail. Everything else in the vendored
tree is byte-identical to upstream v0.6.0.

## What the glue re-implements (mirroring upstream frontends)

| Upstream piece | Host-glue treatment |
|---|---|
| `z2-native/src/app.rs` `emu_from_trusted_body_with` (trap wiring + reset order) | Mirrored in `z2-ios` start: `Game::from_ines` → register the nine trap groups → `reset()` → `Apu::new` + DMC source from the parsed PRG → load SRAM. Traps first, then reset (native order). |
| `z2-web/src/lib.rs` `step_one` + `audio_after_step` | Mirrored: `game.step(pad)` → drain `game.apu.drain_log()` into the synth → `apu.audio()` → push into the shared FIFO. |
| `z2-native/src/app.rs` `blit_indexed_slice_to_rgba` | Mirrored, with R/B swapped: `indexed_to_rgba` returns [R,G,B,A] and the host's Metal texture is BGRA8Unorm. |
| `z2-native/src/app.rs` `AudioPacer` + `pace_steps` | Ported as pure functions (wall-clock accumulation, 0..=5 steps per tick, FIFO-depth nudge rate-limited to 1/s) with upstream's tests. |
| `z2-native/src/app.rs` `save_sram_named` / `load_sram_named` | Mirrored (8,192-byte raw WRAM copy, autosave every 600 frames + quit + background, only when `exec_errors == 0`). One deviation: a wrong-length save file is ignored instead of failing the start (see README). |
| `z2-web` `canonical_ines` | Re-implemented inline (3 lines: magic + [8, 16, 0x10] + body) so the iOS crate does not pull in `z2-rando`. |
| `z2-native` (winit/pixels/cpal/egui/gilrs), `z2-net`, `z2-rando`, `z2-render`, `z2-verify`, co-op, enhancements, save states, egui overlay | Dropped. All features off (vanilla); the iOS host never calls the desktop windowed loop. |

## Lifecycle

Upstream has no teardown for the `Game` struct, but unlike ALTTP a
full teardown (drop + rebuild) is possible — parking is simpler and
proven, so phase 2 parks like ALTTP: start once per process, stop()
saves SRAM and pauses, relaunch is reset() + unpause. A fresh process
launch starts clean. RAM does not grow across park/relaunch cycles.
