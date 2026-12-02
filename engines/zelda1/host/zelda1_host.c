/* zelda1_host.c — host glue for The Legend of Zelda (NES, 1986).
 *
 * Engine: jorimwalter/LegendOfZeldaNESRecomp v1.12.4 @ 33855145, on the
 * mstan/nesrecomp cycle backend @ 41a3354. Pure C; the launcher (ObjC)
 * calls these functions, the engine never calls back into the app.
 *
 * Threading: every engine call happens on the main thread. Audio is
 * drained on the main thread after each stepped frame into a small
 * glue FIFO; the audio thread only ever touches that FIFO (under a
 * mutex), never the engine. That matches the framework's own SDL
 * host, which also drains after each frame on its main thread.
 *
 * The CRC32 + SHA-1 here are small inline implementations (no
 * dependency) so the ROM gate is testable on any host; the host test
 * checks both against Python's hashlib on the verified ROM.
 */

/* strdup is POSIX, not ISO C: under a strict -std=c11 build <string.h>
 * does NOT declare it, the compiler then assumes it returns int, and
 * the 64-bit heap pointer is truncated to 32 bits — s_save_path
 * becomes garbage and strlen() in zelda1_save_sram segfaults (the
 * harness died this way, exit 139, fault address 0x90; reproduced
 * with a 3-line test). This define must come before ANY include. */
#define _POSIX_C_SOURCE 200809L

#include "zelda1_host.h"

#include "cyc_core.h"
#include "cyc_run.h"

#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ------------------------------------------------------------------ */
/* CRC32 (IEEE, polynomial 0xEDB88320) + SHA-1 (FIPS 180-1).          */
/* ------------------------------------------------------------------ */

static uint32_t zelda1_crc32(const uint8_t *data, size_t len) {
    static uint32_t table[256];
    static int ready = 0;
    if (!ready) {
        for (uint32_t i = 0; i < 256; i++) {
            uint32_t c = i;
            for (int k = 0; k < 8; k++)
                c = (c & 1) ? (0xEDB88320u ^ (c >> 1)) : (c >> 1);
            table[i] = c;
        }
        ready = 1;
    }
    uint32_t crc = 0xFFFFFFFFu;
    for (size_t i = 0; i < len; i++)
        crc = table[(crc ^ data[i]) & 0xFFu] ^ (crc >> 8);
    return crc ^ 0xFFFFFFFFu;
}

typedef struct {
    uint32_t h[5];
    uint64_t total_len;
    uint8_t block[64];
    size_t block_len;
} zelda1_sha1_ctx;

static uint32_t zelda1_rol32(uint32_t x, unsigned n) {
    return (x << n) | (x >> (32 - n));
}

static void zelda1_sha1_block(zelda1_sha1_ctx *ctx, const uint8_t *p) {
    uint32_t w[80];
    for (int i = 0; i < 16; i++)
        w[i] = ((uint32_t)p[i * 4] << 24) | ((uint32_t)p[i * 4 + 1] << 16) |
               ((uint32_t)p[i * 4 + 2] << 8) | (uint32_t)p[i * 4 + 3];
    for (int i = 16; i < 80; i++)
        w[i] = zelda1_rol32(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
    uint32_t a = ctx->h[0], b = ctx->h[1], cc = ctx->h[2];
    uint32_t d = ctx->h[3], e = ctx->h[4];
    for (int i = 0; i < 80; i++) {
        uint32_t f, k;
        if (i < 20) {
            f = (b & cc) | ((~b) & d);
            k = 0x5A827999u;
        } else if (i < 40) {
            f = b ^ cc ^ d;
            k = 0x6ED9EBA1u;
        } else if (i < 60) {
            f = (b & cc) | (b & d) | (cc & d);
            k = 0x8F1BBCDCu;
        } else {
            f = b ^ cc ^ d;
            k = 0xCA62C1D6u;
        }
        uint32_t tmp = zelda1_rol32(a, 5) + f + e + k + w[i];
        e = d;
        d = cc;
        cc = zelda1_rol32(b, 30);
        b = a;
        a = tmp;
    }
    ctx->h[0] += a;
    ctx->h[1] += b;
    ctx->h[2] += cc;
    ctx->h[3] += d;
    ctx->h[4] += e;
}

static void zelda1_sha1_init(zelda1_sha1_ctx *ctx) {
    ctx->h[0] = 0x67452301u;
    ctx->h[1] = 0xEFCDAB89u;
    ctx->h[2] = 0x98BADCFEu;
    ctx->h[3] = 0x10325476u;
    ctx->h[4] = 0xC3D2E1F0u;
    ctx->total_len = 0;
    ctx->block_len = 0;
}

static void zelda1_sha1_update(zelda1_sha1_ctx *ctx, const uint8_t *data,
                               size_t len) {
    ctx->total_len += len;
    while (len > 0) {
        size_t take = 64 - ctx->block_len;
        if (take > len) take = len;
        memcpy(ctx->block + ctx->block_len, data, take);
        ctx->block_len += take;
        data += take;
        len -= take;
        if (ctx->block_len == 64) {
            zelda1_sha1_block(ctx, ctx->block);
            ctx->block_len = 0;
        }
    }
}

static void zelda1_sha1_final(zelda1_sha1_ctx *ctx, uint8_t out[20]) {
    uint64_t bits = ctx->total_len * 8;
    uint8_t pad = 0x80;
    zelda1_sha1_update(ctx, &pad, 1);
    uint8_t zero = 0;
    while (ctx->block_len != 56)
        zelda1_sha1_update(ctx, &zero, 1);
    uint8_t lenbuf[8];
    for (int i = 0; i < 8; i++)
        lenbuf[i] = (uint8_t)(bits >> (56 - 8 * i));
    zelda1_sha1_update(ctx, lenbuf, 8);
    for (int i = 0; i < 5; i++) {
        out[i * 4] = (uint8_t)(ctx->h[i] >> 24);
        out[i * 4 + 1] = (uint8_t)(ctx->h[i] >> 16);
        out[i * 4 + 2] = (uint8_t)(ctx->h[i] >> 8);
        out[i * 4 + 3] = (uint8_t)(ctx->h[i]);
    }
}

static void zelda1_sha1_hex(const uint8_t *data, size_t len, char out[41]) {
    zelda1_sha1_ctx ctx;
    uint8_t digest[20];
    zelda1_sha1_init(&ctx);
    zelda1_sha1_update(&ctx, data, len);
    zelda1_sha1_final(&ctx, digest);
    static const char hexd[] = "0123456789abcdef";
    for (int i = 0; i < 20; i++) {
        out[i * 2] = hexd[digest[i] >> 4];
        out[i * 2 + 1] = hexd[digest[i] & 0xF];
    }
    out[40] = '\0';
}

const char *const ZELDA1_PRG_SHA1_HEX =
    "a12d74c73a0481599a5d832361d168f4737bbcf6";

/* ------------------------------------------------------------------ */
/* File helpers.                                                      */
/* ------------------------------------------------------------------ */

static uint8_t *zelda1_read_file(const char *path, size_t *len_out) {
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    if (fseek(f, 0, SEEK_END) != 0) {
        fclose(f);
        return NULL;
    }
    long size = ftell(f);
    if (size < 0) {
        fclose(f);
        return NULL;
    }
    if (fseek(f, 0, SEEK_SET) != 0) {
        fclose(f);
        return NULL;
    }
    uint8_t *buf = (uint8_t *)malloc((size_t)size + 1);
    if (!buf) {
        fclose(f);
        return NULL;
    }
    if (size > 0 && fread(buf, 1, (size_t)size, f) != (size_t)size) {
        free(buf);
        fclose(f);
        return NULL;
    }
    fclose(f);
    if (len_out) *len_out = (size_t)size;
    return buf;
}

/* ------------------------------------------------------------------ */
/* ROM gate.                                                          */
/* ------------------------------------------------------------------ */

bool zelda1_validate_rom(const char *path) {
    if (!path) return false;
    size_t len = 0;
    uint8_t *file = zelda1_read_file(path, &len);
    if (!file) return false;
    const uint8_t *prg = NULL;
    if (len == 16 + ZELDA1_PRG_SIZE) {
        /* Headered iNES: check the magic, then skip the header. */
        if (memcmp(file, "NES\x1a", 4) != 0) {
            free(file);
            return false;
        }
        prg = file + 16;
    } else if (len == ZELDA1_PRG_SIZE) {
        prg = file;
    } else {
        free(file);
        return false;
    }
    bool ok = false;
    if (zelda1_crc32(prg, ZELDA1_PRG_SIZE) == ZELDA1_PRG_CRC32) {
        char hex[41];
        zelda1_sha1_hex(prg, ZELDA1_PRG_SIZE, hex);
        ok = (strcmp(hex, ZELDA1_PRG_SHA1_HEX) == 0);
    }
    free(file);
    return ok;
}

/* ------------------------------------------------------------------ */
/* Engine state.                                                      */
/* ------------------------------------------------------------------ */

static bool s_running = false;
static bool s_paused = false;
static char *s_save_path = NULL;
/* Pacer: NTSC 60.0988 Hz game vs 60 Hz display. Debt accumulates
 * 60.0988/60 per tick; each tick steps 0, 1 or 2 frames; a stall
 * backlog over 2 frames is dropped rather than caught up. */
static double s_pacer_debt = 0.0;

/* Mono audio FIFO: the main thread fills it after each stepped
 * frame, the audio thread drains it. Capped at one second so a
 * stalled audio thread cannot grow it without bound; overflow drops
 * the oldest samples (the engine's own ring does the same). */
#define ZELDA1_AUDIO_FIFO_CAP 44100
static int16_t s_audio_fifo[ZELDA1_AUDIO_FIFO_CAP];
static size_t s_audio_head = 0; /* next sample to read */
static size_t s_audio_tail = 0; /* next slot to write */
static size_t s_audio_count = 0;
static int16_t s_audio_last = 0;
static pthread_mutex_t s_audio_mutex = PTHREAD_MUTEX_INITIALIZER;

static void zelda1_audio_fifo_push(const int16_t *samples, size_t count) {
    pthread_mutex_lock(&s_audio_mutex);
    for (size_t i = 0; i < count; i++) {
        if (s_audio_count == ZELDA1_AUDIO_FIFO_CAP) {
            /* Full: drop the oldest sample. */
            s_audio_head = (s_audio_head + 1) % ZELDA1_AUDIO_FIFO_CAP;
            s_audio_count--;
        }
        s_audio_fifo[s_audio_tail] = samples[i];
        s_audio_tail = (s_audio_tail + 1) % ZELDA1_AUDIO_FIFO_CAP;
        s_audio_count++;
    }
    pthread_mutex_unlock(&s_audio_mutex);
}

static void zelda1_audio_fifo_clear(void) {
    pthread_mutex_lock(&s_audio_mutex);
    s_audio_head = 0;
    s_audio_tail = 0;
    s_audio_count = 0;
    s_audio_last = 0;
    pthread_mutex_unlock(&s_audio_mutex);
}

/* Drain the engine's APU ring into the glue FIFO. Main thread only. */
static void zelda1_drain_audio(void) {
    int16_t tmp[4096];
    size_t n;
    while ((n = cyc_audio_read(tmp, 4096)) > 0)
        zelda1_audio_fifo_push(tmp, n);
}

/* ------------------------------------------------------------------ */
/* Lifecycle.                                                         */
/* ------------------------------------------------------------------ */

bool zelda1_start(const char *rom_path, const char *save_path) {
    if (!rom_path || s_running) return false;
    size_t rom_len = 0;
    uint8_t *rom = zelda1_read_file(rom_path, &rom_len);
    if (!rom) return false;

    bool ok = false;
    cyc_set_region(CYC_REGION_NTSC);
    if (cyc_load_ines(rom, rom_len)) {
        /* Battery SRAM, if a save already exists. */
        size_t save_len = 0;
        uint8_t *save = NULL;
        if (save_path) save = zelda1_read_file(save_path, &save_len);
        if (save) {
            cyc_nvram_import(0, save, save_len);
            free(save);
        }
        cyc_set_console(CYC_CONSOLE_NES);
        /* cyc_power_on / cyc_run_power_on return void — the load
         * above is the fallible step; the framework's own hosts call
         * these unconditionally too. */
        cyc_power_on(0);
        cyc_run_power_on();
        cyc_audio_enable(44100);
        if (save_path) {
            free(s_save_path);
            s_save_path = strdup(save_path);
        }
        s_pacer_debt = 0.0;
        s_paused = false;
        s_running = true;
        ok = true;
    }
    free(rom);
    return ok;
}

void zelda1_step(uint8_t pad_byte, uint8_t *pixels, size_t pitch) {
    if (!pixels || pitch < (size_t)ZELDA1_FRAME_WIDTH * 4) return;
    if (!s_running) {
        memset(pixels, 0, pitch * (size_t)ZELDA1_FRAME_HEIGHT);
        return;
    }
    if (!s_paused) {
        s_pacer_debt += 60.0988 / 60.0;
        int steps = (int)s_pacer_debt;
        if (steps > 2) {
            steps = 2;
            s_pacer_debt = 0.0;
        } else {
            s_pacer_debt -= steps;
        }
        for (int i = 0; i < steps; i++) {
            cyc_set_controller(0, pad_byte);
            cyc_run_frame();
        }
        /* Drain whatever the stepped frames produced, even when
         * steps == 0 (the APU ring may still hold samples). */
        zelda1_drain_audio();
    }
    const uint32_t *fb = cyc_frame_argb();
    if (!fb) {
        memset(pixels, 0, pitch * (size_t)ZELDA1_FRAME_HEIGHT);
        return;
    }
    for (int y = 0; y < ZELDA1_FRAME_HEIGHT; y++)
        memcpy(pixels + (size_t)y * pitch, fb + (size_t)y * ZELDA1_FRAME_WIDTH,
               (size_t)ZELDA1_FRAME_WIDTH * 4);
}

void zelda1_render_audio(int16_t *out, size_t frames) {
    if (!out) return;
    if (!s_running) {
        memset(out, 0, frames * 2 * sizeof(int16_t));
        return;
    }
    pthread_mutex_lock(&s_audio_mutex);
    for (size_t i = 0; i < frames; i++) {
        int16_t s;
        if (s_audio_count > 0) {
            s = s_audio_fifo[s_audio_head];
            s_audio_head = (s_audio_head + 1) % ZELDA1_AUDIO_FIFO_CAP;
            s_audio_count--;
            s_audio_last = s;
        } else {
            /* Underrun: hold the last sample (no click). */
            s = s_audio_last;
        }
        out[i * 2] = s;
        out[i * 2 + 1] = s;
    }
    pthread_mutex_unlock(&s_audio_mutex);
}

void zelda1_set_paused(bool paused) {
    s_paused = paused;
    if (paused) s_pacer_debt = 0.0;
}

bool zelda1_save_sram(void) {
    if (!s_running || !s_save_path) return true;
    size_t size = cyc_nvram_size(0);
    if (size == 0) return true;
    uint8_t *buf = (uint8_t *)malloc(size);
    if (!buf) return false;
    /* cyc_nvram_export returns bool, not a byte count. */
    bool ok = cyc_nvram_export(0, buf, size);
    if (ok) {
        /* Atomic replace: temp file + rename. A short write must not
         * rename a partial file over a good save. */
        size_t path_len = strlen(s_save_path);
        char *tmp = (char *)malloc(path_len + 5);
        if (tmp) {
            memcpy(tmp, s_save_path, path_len);
            memcpy(tmp + path_len, ".tmp", 5);
            FILE *f = fopen(tmp, "wb");
            if (f) {
                ok = (fwrite(buf, 1, size, f) == size);
                fclose(f);
            } else {
                ok = false;
            }
            if (ok) ok = (rename(tmp, s_save_path) == 0);
            if (!ok) remove(tmp);
            free(tmp);
        } else {
            ok = false;
        }
    }
    free(buf);
    return ok;
}

void zelda1_reset(void) {
    if (!s_running) return;
    cyc_power_on(0);
    cyc_run_power_on();
    cyc_audio_enable(44100);
    s_pacer_debt = 0.0;
    zelda1_audio_fifo_clear();
}

void zelda1_stop(void) {
    if (!s_running) return;
    zelda1_save_sram();
    s_running = false;
    s_paused = false;
    s_pacer_debt = 0.0;
    zelda1_audio_fifo_clear();
}

bool zelda1_is_running(void) {
    return s_running;
}
