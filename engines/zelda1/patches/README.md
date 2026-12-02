# Patches to the vendored Zelda 1 code

None. Both vendored trees are unmodified copies:

- `LegendOfZeldaNESRecomp/` — `jorimwalter/LegendOfZeldaNESRecomp`
  v1.12.4 @ `33855145`, minus its `nesrecomp/` + `recomp-ui/`
  submodule dirs (empty at vendor time).
- `nesrecomp/` — `mstan/nesrecomp` @ `41a3354`, minus `.git`.

The only Zelda-1-specific code we own lives in `host/`:

- `zelda1_host.h` / `zelda1_host.c` — the C host glue (ROM gate,
  start/step/audio/pause/save/reset/stop, pacer, audio FIFO).
- `recomp_persistence/atomic_file.h` / `.c` — a minimal replacement
  for one missing submodule header (see `engines/zelda1/README.md`):
  our own temp-file + rename implementation of
  `recomp_atomic_file_store`, the one function `cyc_state.c` needs
  from it.

If a future change needs a real patch to a vendored file, record it
here with the file, the reason, and the upstream issue — do not edit
vendored files silently.
