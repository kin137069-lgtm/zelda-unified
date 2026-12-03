# GT engine — upstream patches

The vendored framework (`engines/gt/gbarecomp/`) is mstan/gbarecomp @
75540b2, pristine except for the changes listed below. Nothing else in
the tree differs from that commit.

## Vendor scope

Copied from the upstream checkout excluding `.git/`, `build/`,
`third_party/mgba/` (112 MB — the mGBA oracle, used only by the spike's
framebuffer comparison, never by the app) and `.github/` (upstream CI).
All 635 non-submodule files were verified byte-identical to upstream
HEAD 75540b2 after the copy; the 388 remaining files are the
`external/shared-cores` and `platform/android` submodule contents at
their pinned commits (arm-recomp-core ef8e277, rbengine 2a03e73,
recomp-net 8c76fb6 (v0.1.11), shared-cores audio 40d04b4,
diagnostics 7ffe0fb, input 9eb46f9, mod 7bf874d, persistence 6d5d4a1,
presentation 44f71f7).

Deliberately NOT carried: a spike-local Linux oracle link fix in
`oracle/CMakeLists.txt` (`png z`) — the oracle is never built in the
app, and the vendored `oracle/CMakeLists.txt` is pristine upstream.

## Why patches at all

iOS secondary threads default to a 512 KiB stack; the framework's own
docs say recompiled guest code needs a large stack (the desktop
reserves 256 MiB for the game thread), and the stack guard that would
catch an overrun is Linux-only upstream. The TCP debug seam — the
proven iOS host seam — also flushes the battery save only on exit, so
a host that parks without quitting (mobile backgrounding) could not
save. The self-heal overlay compiler shells out with `system()`,
which the iOS SDK bans outright. Each patch below is the smallest
change that closes one of those gaps; none changes guest behaviour,
pixels, or audio.

Verified on Linux (patch-test host, `/tmp/gt-patch-test`): the patched
binary re-ran the spike's 7,000-frame TCP drive byte-identical to the
unpatched run — same audio totals (7,687,170 samples, 6,632,290
non-zero, max 20784, 65,536 Hz), same screenshot non-black counts at
every 1,000-frame mark, `self_heal_coverage=FULLY_STATIC
dispatch_misses=0 interpreted_insns=0` — and `flush_save` answers
`{"ok":true,"flushed":true}`.

Build-staleness note: the first patch-test build linked a stale
`tcp_debug_server.cpp.o` (compiled from the pre-patch source even
though the source mtime postdated it); the binary contained no
`flush_save` string and the command answered "unknown command".
Forcing a rebuild of that translation unit fixed it. If a patched
command ever answers "unknown command" again, check
`strings <binary> | grep flush_save` before doubting the patch — and
prefer clean builds (CI always builds clean, so it cannot hit this).

## Patch 1 — `StackedThread`: an explicitly-sized thread

Files: `src/runtime/mobile_platform.h`, `src/runtime/mobile_platform.cpp`

New class `StackedThread`: same contract as `std::thread` (joinable
until joined, destroying it while joinable terminates), plus
`detach()`. On Apple it creates the thread with
`pthread_attr_setstacksize` (the requested size — 256 MiB
`kMobileGameStackBytes` for the game thread, 16 MiB for the TCP
server thread); a rejected size request retries once with the default
stack, and total failure throws `std::system_error`. Elsewhere it is
a plain `std::thread` (the platform default stack is already large
there) and the size argument is ignored. `detach()` exists for the
host's bounded stop-join: a wedged game thread must never hang the UI,
so `gt_stop()` waits 5 s, then detaches and logs loudly instead of
blocking forever.

## Patch 2 — stack guard on Apple

Files: `src/runtime/mobile_platform.h`, `src/runtime/mobile_platform.cpp`

`host_stack_guard_supported()` now returns true on `__APPLE__` as
well as `__linux__`, and `host_stack_guard_arm_current()` gains a
Darwin branch using `pthread_get_stackaddr_np` /
`pthread_get_stacksize_np` (the lowest stack address; the stack
occupies `[base, base + size)`). Same margin/critical-threshold
arithmetic as the Linux branch.

Evidence it guards against: the 512 KiB iOS default was never
measured against the tested boot→race path (that path ran on an 8 MiB
Linux stack, and again on a 512 KiB Linux stack — both passed 7,000
frames byte-identical). Untested paths (other menus, the garage, later
legs) could nest deeper than the tested path, so the guard is the
safety net, not the proof.

## Patch 3 — TCP game thread runs on the mobile stack reservation

File: `src/runtime/runtime.cpp`

In `run_game()`'s TCP branch, the inner game thread changes from
`std::thread` to `gbarecomp::StackedThread` with
`kMobileGameStackBytes`. Join site unchanged. This is the thread the
guest code runs on, so it is the one that needs the reservation.

## Patch 4 — `flush_save` TCP command

Files: `src/debug/tcp_debug_server.h`, `src/debug/tcp_debug_server.cpp`,
`src/runtime/runtime.cpp`

New `Context::flush_save` callback (`std::function<bool()>`), a
dispatch branch for `{"cmd":"flush_save"}` answering
`{"ok":true,"flushed":true}` (or an error when the callback is not
wired / the flush fails), and the wiring in `run_game()`'s TCP branch:
park the core at a frame boundary (`park_and_wait(2000)`, the same
rule as `savestate_save`), then `flush_save() != SaveFlush::Failed`.
The flush is atomic (temp file + rename) and returns Clean when
nothing is dirty, so calling it when the game never wrote its EEPROM
is a harmless no-op — verified: two `flush_save` calls on the boot
path both answered `flushed:true` with no `.sav` created, because
GT Advance 2 never wrote its EEPROM in 7,000 frames.

## Patch 5 — no `system()` on Apple (overlay compiler stub)

File: `src/runtime/overlay_compile.cpp`

The POSIX `run_process()` (the self-heal overlay compiler's child
spawner) shells out with `std::system()` — which the iOS SDK bans
(`'system' is unavailable: not available on iOS`), the only error in
CI run 46905782273. On Apple the function now reports the spawn as
failed (`-1` + "overlay compilation is not available on Apple
platforms") instead of calling `system()`. This is unreachable in
the app — the self-heal path is pinned off on iOS (strict-static +
`GBARECOMP_SELFHEAL_RECOMPILE=0`) and no compiler exists on a device
— it only needs to compile. The `dlopen`-based `load_and_resolve`
beside it is untouched (it compiles on iOS; it just never runs).
The Linux/macOS `system()` path is unchanged.

## Patch 6 — direct native-program selection (Phase 9, GT Advance 3; reused unchanged by Phase 10, Colin McRae Rally 2.0)

Files: `src/runtime/runtime.h`, `src/runtime/runtime.cpp`

GT Advance 2 and GT Advance 3 are two separately generated native
programs in one executable. Upstream's only selection mechanism is
the mods catalog (`RunOptions::mod_native_programs`): it needs the
mods runtime (`GBARECOMP_ENABLE_MODS`, off by default) plus a package
catalog on disk (`mod_runtime_initialize` scans `<exe>/mods/packages`,
creating it — on iOS the executable dir is the read-only signed .app
bundle, so the catalog would have to be shipped inside the bundle)
plus a `prepare_mod_rom_data` callback. That is the right mechanism
for user-installed mod packages; it is the wrong mechanism for
shipping two first-party games in one app.

So `RunOptions` gains `select_native_program` (null keeps the stock
unprefixed program), and `run_game()` installs it after ROM
verification, next to the catalog selection. A pre-installed
selection cannot be used instead: `run_game()` clears any selection
at entry and resets it on every return path — the entry clear is
what protects GT Advance 2 from a stale GT Advance 3 selection in
the same process, and it is why the in-run selection point matters.
Validation is loud: a missing/empty dispatch table, or a direct
selection combined with a catalog selection, fails the run (return
1) — a wrong-game silent run must never happen.

GT Advance 3 is generated with `--output-prefix gt3_` (symbols
`gt3_gf_*`, `gt3_kDispatchTable`, descriptor `gt3_kNativeProgram`;
no auto-registration static initializers — those only emit for the
unprefixed table symbol) and selected by `gt3_start()` via this
field. Verified on Linux (prefixed verification host,
`~/workspace/zelda-unified/gt-spike/gt3-host-prefixed/`): the host
links both programs, selects GT3, and re-runs the spike's strict-
static race path (16,000 frames, FULLY_STATIC, 0 misses) and save
path (19,000 frames, 512-byte EEPROM written and reloaded) — see
`~/workspace/zelda-unified/phase9-notes.md`. Colin McRae Rally 2.0
(Phase 10) reuses this patch unchanged: generated with its own
`--output-prefix cmr2_`, selected by `cmr2_start()` via the same
field — see `~/workspace/zelda-unified/phase10-notes.md`.

## Re-vendoring

To update the framework: copy the new upstream tree over
`engines/gt/gbarecomp/` with the same exclusions, then re-apply the
six patches above (they are small and self-contained; the diffs
against 75540b2 are the reference). Re-run the 7,000-frame TCP drive
and the `flush_save` probe before calling it done.
