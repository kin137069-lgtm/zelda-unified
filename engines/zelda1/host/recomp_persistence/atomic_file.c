/* recomp_persistence/atomic_file.c — minimal replacement for the
 * framework's shared-core implementation (mstan/recomp-persistence-core),
 * which is a git submodule that was never initialized and is NOT
 * vendored. See atomic_file.h.
 *
 * Our own implementation: write the bytes to "<path>.tmp", then
 * rename over the target. A short write or a failed rename leaves
 * the old file (if any) untouched and removes the temp file.
 */
#include "recomp_persistence/atomic_file.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int recomp_atomic_file_store(const char *path, const void *data, size_t len) {
    if (!path || (!data && len != 0)) return 0;
    size_t path_len = strlen(path);
    char *tmp = (char *)malloc(path_len + 5);
    if (!tmp) return 0;
    memcpy(tmp, path, path_len);
    memcpy(tmp + path_len, ".tmp", 5);
    int ok = 0;
    FILE *f = fopen(tmp, "wb");
    if (f) {
        if (len == 0 || fwrite(data, 1, len, f) == len) ok = 1;
        fclose(f);
    }
    if (ok) ok = (rename(tmp, path) == 0);
    if (!ok) remove(tmp);
    free(tmp);
    return ok;
}
