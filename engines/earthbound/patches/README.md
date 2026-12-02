# Patches to Phase Distorter v0.5 (commit d6b5802)

**No upstream files were modified.** The vendored tree at
`engines/earthbound/phase-distorter/` is the upstream repo as
cloned, with only non-build inputs pruned:

- `releases/` removed (shipped ZIPs, ~119 MB — release artifacts,
  not build inputs).
- `launchers/linux/bin/` and `launchers/windows/bin/` removed
  (~75 MB of built desktop binaries, not build inputs).
- `docs/screenshots/` removed (PNGs, not build inputs).

Everything else is intact, including `generated/` (the pregenerated
C++ the standalone build needs — never prune it), `cpp/`,
`tools/`, `launchers/*/lib` and `launchers/*/share`.

The iOS integration lives entirely outside the vendored tree, in
`engines/earthbound/host/` (`earthbound_host.h` / `.cpp`), and in
the launcher (`apps/launcher/`). The top-level `CMakeLists.txt`
adds the vendored tree with `EB_BUILD_FRONTEND=OFF`,
`EB_BUILD_TESTS=OFF`, `EB_PREGENERATED_DIR` set — no upstream
`CMakeLists.txt` edit was needed.
