/* recomp_persistence/atomic_file.h — minimal replacement for the
 * framework's shared-core header (mstan/recomp-persistence-core),
 * which is a git submodule that was never initialized and is NOT
 * vendored.
 *
 * cyc_state.c includes this header for exactly one function,
 * recomp_atomic_file_store(), used only by cyc_state_save_file() —
 * the save-state-to-disk path. The unified app never calls that path
 * (saves go through cyc_nvram_export in the glue), but the function
 * must exist for the link. This is our own implementation, not
 * upstream code: write to a temp file and rename over the target,
 * the same atomic pattern the glue's SRAM save uses.
 */
#ifndef ZELDA1_RECOMP_ATOMIC_FILE_H
#define ZELDA1_RECOMP_ATOMIC_FILE_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Atomically store `len` bytes at `path` (temp file + rename).
 * Returns non-zero on success, 0 on failure. */
int recomp_atomic_file_store(const char *path, const void *data, size_t len);

#ifdef __cplusplus
}
#endif

#endif /* ZELDA1_RECOMP_ATOMIC_FILE_H */
