// Zelda Unified — Link's Awakening host glue (see la_host.h).
//
// Drives the gb-recompiled runtime host-side: context lifecycle,
// the 59.7275 Hz frame pacer (ported from Zelda II's AudioPacer),
// the stereo audio ring the runtime's APU pushes into, and the
// battery-RAM save path. The platform backend (platform_ios.c)
// supplies the gb_platform_* functions and the GBPlatformCallbacks;
// this file owns the state they feed into.

#include "la_host.h"

#include "gbrt.h"
#include "rom.h"
#include "platform_sdl.h"  // gb_platform_* prototypes + joypad globals

#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

// ------------------------------------------------------------------ state

static GBContext *g_ctx;
static bool g_started;
static bool g_paused;
static char g_save_path[1024];

// ------------------------------------------------------------------ audio
// Push model: the runtime's APU calls on_audio_sample (platform_ios.c
// -> la_audio_push) once per stereo sample as frames run, at 44,100 Hz
// (~739 stereo samples per 59.7275 Hz frame). The launcher's
// AVAudioEngine source node drains the ring from a real-time thread.
// Ring of 8192 stereo frames (~186 ms); when full, new samples are
// dropped — the ring can never grow, so a stalled audio engine costs
// silence, not memory. One pthread mutex guards the indices; the
// render block holds it only for a memcpy.

#define LA_AUDIO_RATE 44100
#define LA_AUDIO_RING_FRAMES 8192

static int16_t g_audio_ring[LA_AUDIO_RING_FRAMES * 2];
static size_t g_audio_read;
static size_t g_audio_write;
static pthread_mutex_t g_audio_mutex = PTHREAD_MUTEX_INITIALIZER;

void la_audio_push(int16_t left, int16_t right) {
    pthread_mutex_lock(&g_audio_mutex);
    size_t next = (g_audio_write + 1) % LA_AUDIO_RING_FRAMES;
    if (next != g_audio_read) {
        g_audio_ring[g_audio_write * 2] = left;
        g_audio_ring[g_audio_write * 2 + 1] = right;
        g_audio_write = next;
    }
    // Ring full: drop the sample. The pacer keeps the depth at 2-6
    // frames, so this only happens when the audio engine is not
    // draining (failed start) — silence, not growth.
    pthread_mutex_unlock(&g_audio_mutex);
}

static size_t la_audio_depth_frames(void) {
    // Call with g_audio_mutex held.
    return (g_audio_write + LA_AUDIO_RING_FRAMES - g_audio_read) % LA_AUDIO_RING_FRAMES;
}

static void la_audio_clear(void) {
    pthread_mutex_lock(&g_audio_mutex);
    g_audio_read = g_audio_write = 0;
    pthread_mutex_unlock(&g_audio_mutex);
}

void la_render_audio(int16_t *buffer, int frames, int channels) {
    if (buffer == NULL || frames <= 0) return;
    if (channels != 2) {
        // The launcher always asks for stereo; anything else gets
        // silence rather than a mis-shaped write.
        memset(buffer, 0, (size_t)frames * (size_t)channels * sizeof(int16_t));
        return;
    }
    pthread_mutex_lock(&g_audio_mutex);
    if (!g_started || g_paused) {
        pthread_mutex_unlock(&g_audio_mutex);
        memset(buffer, 0, (size_t)frames * 2 * sizeof(int16_t));
        return;
    }
    size_t depth = la_audio_depth_frames();
    size_t take = depth < (size_t)frames ? depth : (size_t)frames;
    for (size_t i = 0; i < take; i++) {
        buffer[i * 2] = g_audio_ring[g_audio_read * 2];
        buffer[i * 2 + 1] = g_audio_ring[g_audio_read * 2 + 1];
        g_audio_read = (g_audio_read + 1) % LA_AUDIO_RING_FRAMES;
    }
    pthread_mutex_unlock(&g_audio_mutex);
    if (take < (size_t)frames)
        memset(buffer + take * 2, 0, ((size_t)frames - take) * 2 * sizeof(int16_t));
}

// ------------------------------------------------------------------ pacer
// Zelda II's AudioPacer + pace_steps, ported verbatim in behaviour:
// wall-clock accumulation yields the base step count (0..=5 per tick),
// then the FIFO-depth nudge adds or holds back one frame, rate-limited
// to once per second. The game clock is 59.7275 Hz here (60.0988 Hz
// there); the display is 60 Hz either way.

#define LA_MAX_STEPS_PER_TICK 5
#define LA_PACE_LOW_FRAMES 2    // ~33 ms of audio in the ring
#define LA_PACE_HIGH_FRAMES 6   // ~100 ms of audio in the ring
#define LA_PACE_NUDGE_INTERVAL_SECS 1.0

static const double kFrameDt = 1.0 / LA_FRAME_RATE;
static double g_pace_acc;
static double g_pace_cooldown;
static struct timespec g_pace_last;
static bool g_pace_clock_set;

static double la_now_seconds(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

static int la_base_steps(void) {
    double now = la_now_seconds();
    double dt = 0.0;
    if (g_pace_clock_set) {
        double last = (double)g_pace_last.tv_sec + (double)g_pace_last.tv_nsec / 1e9;
        dt = now - last;
        if (dt < 0.0) dt = 0.0;
        if (dt > 0.1) dt = 0.1;
    }
    g_pace_last.tv_sec = (time_t)now;
    g_pace_last.tv_nsec = (long)((now - (double)g_pace_last.tv_sec) * 1e9);
    g_pace_clock_set = true;
    g_pace_cooldown -= dt;
    if (g_pace_cooldown < 0.0) g_pace_cooldown = 0.0;
    g_pace_acc += dt;
    int steps = 0;
    while (g_pace_acc >= kFrameDt && steps < LA_MAX_STEPS_PER_TICK) {
        g_pace_acc -= kFrameDt;
        steps++;
    }
    if (g_pace_acc >= kFrameDt) {
        // Spiral-of-death guard: drop backlog beyond the cap.
        g_pace_acc = 0.0;
    }
    return steps;
}

static int la_paced_steps(void) {
    int steps = la_base_steps();
    if (g_pace_cooldown > 0.0) return steps;
    size_t depth;
    pthread_mutex_lock(&g_audio_mutex);
    depth = la_audio_depth_frames();
    pthread_mutex_unlock(&g_audio_mutex);
    size_t frame = (size_t)(LA_AUDIO_RATE / 60);
    if (frame < 1) frame = 1;
    int nudged = steps;
    if (depth < LA_PACE_LOW_FRAMES * frame)
        nudged = steps + 1;
    else if (depth > LA_PACE_HIGH_FRAMES * frame)
        nudged = steps - 1;
    if (nudged < 0) nudged = 0;
    if (nudged > LA_MAX_STEPS_PER_TICK + 1) nudged = LA_MAX_STEPS_PER_TICK + 1;
    if (nudged != steps) g_pace_cooldown = LA_PACE_NUDGE_INTERVAL_SECS;
    return nudged;
}

static void la_pacer_reset(void) {
    g_pace_acc = 0.0;
    g_pace_cooldown = 0.0;
    g_pace_clock_set = false;
}

// ------------------------------------------------------------------ input
// Shared input mask (ZELDAPadInput.h) -> the runtime's active-low
// joypad globals, rebuilt from scratch every frame (poll-based, like
// the SDL backend — no event ordering to go stale).

static void la_apply_input(int input_bits) {
    uint8_t dpad = 0xFF;
    uint8_t buttons = 0xFF;
    if (input_bits & LA_INPUT_UP) dpad &= (uint8_t)~0x04;
    if (input_bits & LA_INPUT_DOWN) dpad &= (uint8_t)~0x08;
    if (input_bits & LA_INPUT_LEFT) dpad &= (uint8_t)~0x02;
    if (input_bits & LA_INPUT_RIGHT) dpad &= (uint8_t)~0x01;
    if (input_bits & LA_INPUT_A) buttons &= (uint8_t)~0x01;
    if (input_bits & LA_INPUT_B) buttons &= (uint8_t)~0x02;
    if (input_bits & LA_INPUT_SELECT) buttons &= (uint8_t)~0x04;
    if (input_bits & LA_INPUT_START) buttons &= (uint8_t)~0x08;
    g_joypad_dpad = dpad;
    g_joypad_buttons = buttons;
}

// ------------------------------------------------------------------ lifecycle

int la_start(const char *data_dir, char *errbuf, size_t errbuf_size) {
    if (g_started) return 0;
    if (data_dir == NULL || data_dir[0] == '\0') {
        if (errbuf != NULL && errbuf_size > 0)
            snprintf(errbuf, errbuf_size, "no data directory");
        return 1;
    }
    if (snprintf(g_save_path, sizeof(g_save_path), "%s/linksawakening.sav", data_dir) >= (int)sizeof(g_save_path)) {
        if (errbuf != NULL && errbuf_size > 0)
            snprintf(errbuf, errbuf_size, "data directory path too long");
        return 1;
    }
    la_platform_set_save_path(g_save_path);

    g_ctx = gb_context_create(NULL);  // NULL config = CGB, correct for DX
    if (g_ctx == NULL) {
        if (errbuf != NULL && errbuf_size > 0)
            snprintf(errbuf, errbuf_size, "could not create the Game Boy context");
        return 1;
    }
    if (!gb_platform_init(3)) {
        gb_context_destroy(g_ctx);
        g_ctx = NULL;
        if (errbuf != NULL && errbuf_size > 0)
            snprintf(errbuf, errbuf_size, "could not initialise the platform backend");
        return 1;
    }
    // Before rom_init, so the save file loads during
    // gb_context_load_rom (same order as upstream rom_main.c).
    gb_platform_register_context(g_ctx);
    rom_init(g_ctx);

    g_paused = false;
    la_pacer_reset();
    la_audio_clear();
    g_started = true;
    return 0;
}

void la_step(int input_bits, uint8_t *pixels, size_t pitch) {
    if (!g_started || g_paused || g_ctx == NULL) return;
    int steps = la_paced_steps();
    for (int i = 0; i < steps; i++) {
        la_apply_input(input_bits);
        gb_run_frame(g_ctx);
        // gb_run_frame runs one full frame (looping until frame_done);
        // honour the flag anyway, like upstream rom_main.c: only
        // present a finished frame.
        if (g_ctx->frame_done && pixels != NULL) {
            const uint32_t *fb = gb_get_framebuffer(g_ctx);
            if (fb != NULL) {
                size_t row_bytes = (size_t)LA_FRAME_WIDTH * LA_FRAME_BYTES_PER_PIXEL;
                size_t copy_pitch = pitch < row_bytes ? pitch : row_bytes;
                for (int y = 0; y < LA_FRAME_HEIGHT; y++)
                    memcpy(pixels + (size_t)y * pitch,
                           (const uint8_t *)fb + (size_t)y * row_bytes,
                           copy_pitch);
            }
        }
        if (g_ctx->frame_done) gb_reset_frame(g_ctx);
        g_ctx->stopped = 0;
    }
}

void la_set_paused(bool paused) {
    if (!g_started) return;
    if (paused && !g_paused) {
        // Clear the ring so stale audio does not play on resume.
        la_audio_clear();
        // Re-anchor the pacer clock so the pause does not read as a
        // huge dt on resume (dt is clamped to 0.1 s anyway, but a
        // clean re-anchor costs nothing).
        la_pacer_reset();
    }
    g_paused = paused;
}

void la_save_sram(void) {
    if (!g_started || g_ctx == NULL) return;
    gb_context_save_ram(g_ctx);
}

void la_reset(void) {
    if (!g_started || g_ctx == NULL) return;
    // Back to the title screen, post-bootrom state (pc=0x0100,
    // A=0x11 CGB). gb_context_reset does not touch ERAM, so the save
    // survives; the game re-reads it from the save file on load.
    gb_context_reset(g_ctx, true);
    la_pacer_reset();
    la_audio_clear();
}

void la_stop(void) {
    if (!g_started) return;
    gb_context_save_ram(g_ctx);
    g_paused = true;
    la_audio_clear();
    // Parked, not destroyed: the context stays resident for the rest
    // of the process (same as ALTTP — there is no in-process teardown
    // path, and re-running rom_init would reload the save over live
    // state). Relaunch is la_reset() + la_set_paused(false).
}

bool la_is_running(void) {
    return g_started;
}
