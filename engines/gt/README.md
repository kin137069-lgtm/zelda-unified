# GT Advance 2 — engine notes

GT Advance 2: Rally Racing (GBA, 2002) in the unified Zelda iOS app.
Native recomp, not an emulator: the game is recompiled to ARM64 ahead
of time by mstan/gbarecomp and runs as native code.

## What lives here

- `gbarecomp/` — the vendored mstan/gbarecomp framework @ 75540b2
  (pristine except for the six small patches in `patches/README.md`).
- `host/gt_host.h`, `host/gt_host.cpp` — the only API the launcher
  calls. Host-stepped over the runtime's TCP debug seam (see below).
- `host/cmr2_host.h`, `host/cmr2_host.cpp` — the same shape for
  Colin McRae Rally 2.0 (own session, TCP port 19844, CMR2 SHA-1
  gate, 512-byte EEPROM save). See "Colin McRae Rally 2.0" below.
- `gt2.toml` — the spike's per-binary config (self-heal rounds 1–9,
  identity, entry). Provenance only; the app build does not read it —
  the generated code was built from it once, and the runtime falls
  back to the built-in identity in `gt_host.cpp`.
- `cmr2.toml` — the same for Colin McRae Rally 2.0 (self-heal
  rounds 1–8, 264 `[[extra_func]]` seeds, identity, entry).
- `patches/README.md` — vendor scope, the six patches with reasons,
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
drives it with the TCP debug server's `run_frames` / `screenshot` /
`audio_samples` commands on the loopback socket — the seam the spike
proved end to end (7,000 frames, `FULLY_STATIC`, 0 dispatch misses, 0
interpreted instructions, 366.5 fps headless). One `run_frames`
round trip per frame carries the frame's KEYINPUT; `screenshot`
returns the 240×160 RGB24 framebuffer; `audio_samples` drains the
mono mixer (65,536 Hz, duplicated to stereo by the host).

**The `step` trap (found 2026-12-02, fixed in both hosts):** the
first version of `gt_step`/`gt3_step` sent
`{"cmd":"step","n":1,"keyinput":N}` — but the TCP server's `"step"`
handler (`tcp_debug_server.cpp`) calls `ctx.step()` once and NEVER
reads the `"keyinput"` field, so every key was silently dropped and
the game read KEYINPUT=0x03FF (nothing pressed) forever. The game
sat in attract mode: frames advanced, pixels changed, audio played
— and the GT2 host test's weak checks (non-black counts, hash
changes) passed on attract mode without ever noticing. The GT3
host test caught it because its save check requires real menu
navigation (START → mode → class → garage → race → RESULTS →
garage → SAVE), which never happened. The fix is `"run_frames"`
with `n=1`: that handler writes KEYINPUT via `set_keyinput` first,
then steps. (The input-replay path the spikes used —
`GBARECOMP_INPUT_REPLAY` — applies keys internally and was never
affected, which is why the spikes' visual proofs were real while
the TCP hosts were not.) Any future TCP seam work must be verified
by a check that requires input to land — non-black pixels and
changing hashes do not prove it.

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
  guest exactly, since its timing is driven by `run_frames` calls).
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
  scanline wrap while `run_frames` stops at VBlank-start); the host counts
  its own steps and treats the server frame as diagnostic only.

## GT Advance 3 — second program in the same executable

GT Advance 3: Pro Concept Racing (GBA, 2002) joins on branch
`phase-9-gt3`, sharing the framework, the TCP seam, the driving
layout and the lifecycle above — but it is a SECOND generated native
program in the same executable, and that changes three things:

- **Prefixed generation.** GT2's and GT3's generated code define the
  same symbols unprefixed (`kDispatchTable`, `kDispatchTableLen`,
  `gf_*` — 838 colliding symbols, verified with `nm`), so GT3 is
  generated with `--output-prefix gt3_` (symbols `gt3_gf_*`,
  `gt3_kDispatchTable`, descriptor `gt3_kNativeProgram`). The
  prefixed output does NOT auto-register (no `RegisterNativeRam` /
  `RegisterImageDependencies` static initializers — those only emit
  for the unprefixed table symbol). GT2 stays the stock program.
  Regeneration was verified byte-equivalent to the final spike
  generation modulo the prefix: same 7,928 functions, same 359 RAM
  templates, same dispatch-table length (58,730).
- **Direct program selection (Patch 6).** `gt3_start()` hands
  `&gt3_kNativeProgram` to `run_game()` via
  `RunOptions::select_native_program`; the runtime installs it after
  ROM verification and resets to the stock program on return. See
  `patches/README.md` for why the mods catalog was not used, and
  `~/workspace/zelda-unified/phase9-notes.md` for the full reasoning.
  The host API is `gt3_*` (`host/gt3_host.h`, `host/gt3_host.cpp` —
  own session, TCP port 19843, GT3 SHA-1 gate, 512-byte EEPROM save);
  `gt_host.*` is untouched.
- **The symbol map is published but not built in.**
  `gt3_symbol_map.cpp` ships in the private data repo (`gt3/`) for
  offline PC → name resolution, but it is NOT compiled into the app:
  its table registers into the runtime's single global cart map
  (last-wins), so linking it would make GT Advance 2's debug PCs
  resolve against GT Advance 3 names. GT Advance 2 keeps its correct
  map; GT Advance 3 degrades to raw PCs (documented framework
  behaviour). Full findings + exact plan:
  `~/workspace/zelda-unified/phase9-notes.md` (kept out of this repo).

GT3 facts that differ from GT2: the save is EEPROM 4 Kbit (512 B,
`Documents/gt3/gt3.sav`) — and unlike GT2, the save round-trip IS
proven (spike save path: garage SAVE menu writes the 512-byte EEPROM,
reload shows the cleared-stage dot persisting). Controls are the same
shared driving layout, but GT3 defines NO button chords — no nitro,
no handbrake (those are GT2 rally mechanics); drifting is brake-tap +
steer, and Select does nothing in-game. Audio renders at 65,536 Hz
like GT2; the rate GT3 actually reports is recorded by the host
test. The spike drove the full path (boot → title → MODE SELECT →
CLASS → GARAGE → RACE → live 3D race → RESULTS PASSED) with
`FULLY_STATIC`, 0 misses, on both the 16,000-frame race path and the
19,000-frame save path. Ship as a beta: no full playthrough (only
Beginner's Class, first race, Straight course verified).

## Colin McRae Rally 2.0 — third program in the same executable

Colin McRae Rally 2.0 (GBA, 2002) joins on branch `phase-10-cmr2`,
sharing the framework, the TCP seam, the driving layout and the
lifecycle above — but it is a THIRD generated native program in the
same executable, and that changes three things (same pattern as GT
Advance 3, Phase 9):

- **Prefixed generation.** GT2's and CMR2's generated code define the
  same symbols unprefixed (`kDispatchTable`, `kDispatchTableLen`,
  `gf_*` — 838 colliding symbols, verified with `nm`), so CMR2 is
  generated with `--output-prefix cmr2_` (symbols `cmr2_gf_*`,
  `cmr2_kDispatchTable`, descriptor `cmr2_kNativeProgram`). The
  prefixed output does NOT auto-register (no `RegisterNativeRam` /
  `RegisterImageDependencies` static initializers — those only emit
  for the unprefixed table symbol). GT2 stays the stock program.
  Regeneration was verified byte-equivalent to the final spike
  generation modulo the prefix: same 5,022 functions, same 281 RAM
  templates, same dispatch-table length (51,589).
- **Direct program selection (Patch 6).** `cmr2_start()` hands
  `&cmr2_kNativeProgram` to `run_game()` via
  `RunOptions::select_native_program`; the runtime installs it after
  ROM verification and resets to the stock program on return. See
  `patches/README.md`. The host API is `cmr2_*`
  (`host/cmr2_host.h`, `host/cmr2_host.cpp` — own session, TCP port
  19844, CMR2 SHA-1 gate, 512-byte EEPROM save).
- **The symbol map is published but not built in.**
  `cmr2_symbol_map.cpp` ships in the private data repo (`cmr2/`) for
  offline PC → name resolution, but it is NOT compiled into the app:
  its table registers into the runtime's single global cart map
  (last-wins), so linking it would make GT Advance 2's debug PCs
  resolve against CMR2 names. GT Advance 2 keeps its correct map;
  CMR2 degrades to raw PCs (documented framework behaviour). Full
  findings + exact plan:
  `~/workspace/zelda-unified/phase10-notes.md` (kept out of this repo).

**The `step` trap (found 2026-12-02 on GT Advance 3, fixed in the
CMR2 host from the start):** `cmr2_step` sends `"run_frames"` with
`n=1`, NOT `"step"` — the TCP server's `"step"` handler
(`tcp_debug_server.cpp`) calls `ctx.step()` once and NEVER reads the
`"keyinput"` field, so keys sent with `"step"` are silently dropped
and the game reads KEYINPUT=0x03FF (nothing pressed) forever. The
`"run_frames"` handler writes KEYINPUT via `set_keyinput` first,
then steps. Any future TCP seam work must be verified by a check
that requires input to land — non-black pixels and changing hashes
do not prove it. (GT2's host had the same trap; fixed by the Phase 9 branch, now on main.)

CMR2 facts that differ from GT2: the save is EEPROM 4 Kbit (512 B,
`Documents/cmr2/cmr2.sav`) — and the save round-trip is NOT yet
proven (the game writes EEPROM only when a stage is finished, and
no spike drive finished the 6 km Finland stage — blind driving, not
a recomp bug; same open item as GT2, provable on-device by a human
driver). Controls are the same shared driving layout, but CMR2's
L/R are change view / handbrake — there is NO gear shifting (the
shared layout's L/R shift paddles do not apply); Select pauses,
Start starts the race. Audio renders at 65,536 Hz like GT2. The
race-scene sky renders blue in the recomp vs orange sunset in the
mGBA oracle — visual only; game logic, physics, timer and speed
all match mGBA.

## License

mstan/gbarecomp is PolyForm Noncommercial 1.0.0 — the app stays
private. See `docs/LICENSES.md`. The mGBA-derived BIOS/solar code in
the framework is MPL-2.0 (see the framework's
`third_party/README.md`); the oracle that uses it is not shipped.
