# GT Advance 2 — engine notes

GT Advance 2: Rally Racing (GBA, 2002) in the unified Zelda iOS app.
Native recomp, not an emulator: the game is recompiled to ARM64 ahead
of time by mstan/gbarecomp and runs as native code.

## What lives here

- `gbarecomp/` — the vendored mstan/gbarecomp framework @ 75540b2
  (pristine except for the five small patches in `patches/README.md`).
- `host/gt_host.h`, `host/gt_host.cpp` — the only API the launcher
  calls. Host-stepped over the runtime's TCP debug seam (see below).
- `gt2.toml` — the spike's per-binary config (self-heal rounds 1–9,
  identity, entry). Provenance only; the app build does not read it —
  the generated code was built from it once, and the runtime falls
  back to the built-in identity in `gt_host.cpp`.
- `patches/README.md` — vendor scope, the five patches with reasons,
  and the verification evidence.

## What does NOT live here

- The ROM. `GT Advance 2 - Rally Racing (USA).gba` (8,388,608 B,
  CRC32 f335db88, SHA-1 7a7c2a76bc5c7995b5186d90c5fdd7bc303f0e85, code
  AGWE) is private and never in git or CI. The import screen gates on
  size + SHA-1 (`gt_validate_rom`); the runtime re-verifies the SHA-1
  at boot.
- The generated code (`recompiled.h`, `recompiled_000–003.cpp`,
  `dispatch_table.cpp`, `symbol_map.cpp`, 41 MB, 5,674 functions). It
  lives in the private data repo kin137069-lgtm/zelda-unified-data
  under `gt2/` and is fetched by the workflow before configure — the
  same pattern as TMC's data. The `.gitignore` keeps it out of this
  repo.
- The mGBA oracle (`third_party/mgba`, 112 MB). It was used only by
  the spike's framebuffer comparison and is not vendored.

## How it runs

The launcher drives the engine one frame at a time on a
CADisplayLink, exactly like ALTTP / Zelda II / EarthBound. Under the
hood the game core runs on its own thread inside
`gbarecomp::run_game()` (headless, `--tcp 19842`), and `gt_host`
drives it with the TCP debug server's `step` / `screenshot` /
`audio_samples` commands on the loopback socket — the seam the spike
proved end to end (7,000 frames, `FULLY_STATIC`, 0 dispatch misses, 0
interpreted instructions, 366.5 fps headless). One `step` round trip
per frame carries the frame's KEYINPUT; `screenshot` returns the
240×160 RGB24 framebuffer; `audio_samples` drains the mono mixer
(65,536 Hz, duplicated to stereo by the host).

Strict-static is the iOS gate: `GBARECOMP_STRICT_STATIC=1` and
`GBARECOMP_SELFHEAL_RECOMPILE=0` are set in `gt_start()` before the
server thread spawns. There is no interpreter and no JIT self-heal on
a device — a dispatch miss aborts loudly, never silently bridges.

There is no SDL window and no SDL event loop in the iOS path; the
framework builds its headless stub (SDL is a soft dependency and the
app never links it for GT).

## Input

The shared overlay mask (`shared/controls/ZELDAPadInput.h`) is
translated to the GBA KEYINPUT order (active-low) before each step.
Driving layout: D-pad steer, A accelerate, B brake/reverse, L shift
down, R shift up, Start pause, Select change view. The chords need no
special handling — the overlay holds all pressed buttons in the mask
at once (A+B nitro, L+R handbrake, L+R+A emergency brake).
Multi-touch hold is mandatory: releasing A stops accelerating.

## Saves

GT Advance 2 uses battery-backed EEPROM (8 KB, signature EEPROM_V),
not SRAM. The runtime flushes the save only on exit in TCP mode, so
`gt_save()` sends the `flush_save` command (vendored addition — see
`patches/README.md`) and `gt_stop()` quits, which flushes again. The
save file is `Documents/gt2/gt2.sav` (atomic temp+rename write by the
runtime).

Open item: the EEPROM leg-completion save was never demonstrated — in
every spike path the car never finished leg 1, so the game never wrote
its EEPROM and no `.sav` ever appeared. A save round-trip test needs
a longer drive (or a leg completion) and is still to be done; the host
test reports it honestly when it cannot produce one.

## Lifecycle

EarthBound-style stop-on-quit, not TMC's park/resume: `run_game()`
cannot be restarted in-process once it returns. `gt_stop()` quits the
server (which flushes the save), closes the socket, and joins the
server thread with a 5 s bound (then detaches, loudly, rather than
hanging the UI on a wedged game thread). Relaunching starts fresh
from the kept ROM + save, back at the title screen.

- Resign-active → `gt_set_paused(true)` (not stepping freezes the
  guest exactly, since its timing is driven by step calls).
- Become-active → unpause.
- Background → `gt_save()`.
- Quit to picker → `gt_stop()`.

## Frame / audio facts (spike, verified)

- 240×160, BGRA8 upload to the shared Metal texture.
- Audio is MONO at 65,536 Hz (`audio_samples` drain, ~1,098 samples
  per frame); the host duplicates it to stereo. The rate starts at
  32,768 Hz (boot) and settles at 65,536 Hz once the game's sound
  engine starts; `gt_step()` logs the change. The host renders at
  65,536 Hz and the ring's last-sample hold absorbs the early
  difference (zero-order-hold upsampling, correct pitch).
- The server's `frame` counter lags by one at boot (it increments at
  scanline wrap while `step` stops at VBlank-start); the host counts
  its own steps and treats the server frame as diagnostic only.

## License

mstan/gbarecomp is PolyForm Noncommercial 1.0.0 — the app stays
private. See `docs/LICENSES.md`. The mGBA-derived BIOS/solar code in
the framework is MPL-2.0 (see the framework's
`third_party/README.md`); the oracle that uses it is not shipped.
