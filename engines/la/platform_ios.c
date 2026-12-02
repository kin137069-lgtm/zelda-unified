// Zelda Unified — iOS platform backend for the gb-recompiled runtime.
//
// Implements the 13 gb_platform_* functions (docs/PORTING.md) for the
// unified app, following the console backends' precedent (platform_3ds.c
// et al.): no SDL anywhere. The host (la_host.c) owns the frame loop —
// it steps the engine, copies the framebuffer into the shared Metal
// texture and drains audio through AVAudioEngine — so render_frame,
// vsync and poll_events are no-ops here, and the three debug entry
// points (set_input_script, set_dump_frames, set_screenshot_prefix)
// are stubs.
//
// Input: the host rebuilds g_joypad_dpad / g_joypad_buttons from the
// shared input mask every frame (la_apply_input); gb_read8(0xFF00)
// reads those globals directly, so get_joypad only mirrors them for
// the contract.
//
// Saves: battery RAM lives at a fixed path set by la_start()
// (Documents/la/linksawakening.sav, 32 KiB). The runtime only invokes
// save_battery_ram via gb_context_save_ram / gb_context_destroy —
// never on SRAM writes during play — but the write is atomic
// (temp file + rename) either way, so a crash mid-write cannot
// corrupt the save.
//
// No upstream files modified: this file is new code, written for this
// app. Upstream: sp00nznet/gb-recompiled @ c50ca3c, MIT.

#include "platform_sdl.h"  // gb_platform_* prototypes + joypad globals
#include "gbrt.h"
#include "la_host.h"

#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>  // rename()

// Joypad state, active low (0 = pressed, 1 = released), 0xFF = nothing
// pressed. Defined here because gbrt.c's gb_read8(0xFF00) reads them
// directly (platform_sdl.h declares them extern).
uint8_t g_joypad_buttons = 0xFF;  // A 0x01, B 0x02, Select 0x04, Start 0x08
uint8_t g_joypad_dpad = 0xFF;     // Up 0x04, Down 0x08, Left 0x02, Right 0x01

// The battery-RAM file, set by la_start() before rom_init so the save
// loads during gb_context_load_rom.
static char g_save_path[1024];

void la_platform_set_save_path(const char *path) {
    if (path == NULL) {
        g_save_path[0] = '\0';
        return;
    }
    snprintf(g_save_path, sizeof(g_save_path), "%s", path);
}

// ---------------------------------------------------------------- callbacks

static void ios_on_audio_sample(GBContext *ctx, int16_t left, int16_t right) {
    (void)ctx;
    la_audio_push(left, right);
}

static uint8_t ios_get_joypad(GBContext *ctx) {
    (void)ctx;
    return (uint8_t)(g_joypad_buttons & g_joypad_dpad);
}

static bool ios_load_battery_ram(GBContext *ctx, const char *rom_name, void *data, size_t size) {
    (void)ctx;
    (void)rom_name;
    if (g_save_path[0] == '\0' || data == NULL || size == 0) return false;
    FILE *f = fopen(g_save_path, "rb");
    if (f == NULL) return false;
    size_t read = fread(data, 1, size, f);
    fclose(f);
    return read == size;
}

static bool ios_save_battery_ram(GBContext *ctx, const char *rom_name, const void *data, size_t size) {
    (void)ctx;
    (void)rom_name;
    if (g_save_path[0] == '\0' || data == NULL || size == 0) return false;
    // Atomic write-through: write a temp file, then rename over the
    // save, so a crash mid-write leaves the previous save intact.
    char tmp_path[1100];
    if (snprintf(tmp_path, sizeof(tmp_path), "%s.tmp", g_save_path) >= (int)sizeof(tmp_path))
        return false;
    FILE *f = fopen(tmp_path, "wb");
    if (f == NULL) return false;
    size_t written = fwrite(data, 1, size, f);
    if (fclose(f) != 0) {
        remove(tmp_path);
        return false;
    }
    if (written != size) {
        remove(tmp_path);
        return false;
    }
    if (rename(tmp_path, g_save_path) != 0) {
        remove(tmp_path);
        return false;
    }
    return true;
}

// DX is MBC5 without a timer, so these never fire; no-ops returning
// false (no saved RTC state) are the correct answer.
static bool ios_load_rtc_state(GBContext *ctx, const char *rom_name, void *data, size_t size) {
    (void)ctx; (void)rom_name; (void)data; (void)size;
    return false;
}

static bool ios_save_rtc_state(GBContext *ctx, const char *rom_name, const void *data, size_t size) {
    (void)ctx; (void)rom_name; (void)data; (void)size;
    return false;
}

// Single-player only: no link-cable partner. 0xFF is what a
// disconnected cable shifts back.
static uint8_t ios_serial_exchange(GBContext *ctx, uint8_t out_byte, uint8_t mode, uint32_t timeout_ms) {
    (void)ctx; (void)out_byte; (void)mode; (void)timeout_ms;
    return 0xFF;
}

// ------------------------------------------------------- gb_platform_* API

bool gb_platform_init(int scale) {
    (void)scale;  // No window on iOS; the host owns the Metal view.
    return true;
}

void gb_platform_shutdown(void) {
    // Nothing to tear down: no window, no SDL, no audio device.
}

void gb_platform_register_context(GBContext *ctx) {
    GBPlatformCallbacks callbacks;
    memset(&callbacks, 0, sizeof(callbacks));
    // on_vblank stays NULL: the runtime never calls it, and the host
    // presents finished frames via frame_done, not vblank.
    callbacks.on_audio_sample = ios_on_audio_sample;
    callbacks.get_joypad = ios_get_joypad;
    // on_serial_byte stays NULL: single-player, nothing listens.
    callbacks.load_battery_ram = ios_load_battery_ram;
    callbacks.save_battery_ram = ios_save_battery_ram;
    callbacks.load_rtc_state = ios_load_rtc_state;
    callbacks.save_rtc_state = ios_save_rtc_state;
    callbacks.serial_exchange = ios_serial_exchange;
    gb_set_platform_callbacks(ctx, &callbacks);
}

bool gb_platform_poll_events(GBContext *ctx) {
    (void)ctx;
    // No event queue on iOS: input is polled by the host every frame
    // (la_apply_input), and quitting is the launcher's job. Always
    // "keep running".
    return true;
}

void gb_platform_render_frame(const uint32_t *framebuffer) {
    (void)framebuffer;
    // The host copies the framebuffer in la_step(); nothing to draw here.
}

uint8_t gb_platform_get_joypad(void) {
    return (uint8_t)(g_joypad_buttons & g_joypad_dpad);
}

void gb_platform_vsync(void) {
    // CADisplayLink paces the host; nothing to wait on here.
}

void gb_platform_set_title(const char *title) {
    (void)title;  // No window title on iOS.
}

// Save states (F5/F7 on desktop) are out of scope for phase 3 —
// battery save only, same as the other phases.
void gb_platform_save_state(GBContext *ctx) {
    (void)ctx;
}

void gb_platform_load_state(GBContext *ctx) {
    (void)ctx;
}

// Debug entry points — no-op stubs on iOS.
void gb_platform_set_input_script(const char *script) {
    (void)script;
}

void gb_platform_set_dump_frames(const char *frames) {
    (void)frames;
}

void gb_platform_set_screenshot_prefix(const char *prefix) {
    (void)prefix;
}
