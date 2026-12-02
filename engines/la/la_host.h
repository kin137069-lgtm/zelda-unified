// Zelda Unified — Link's Awakening engine host API.
//
// The launcher (UIKit) drives the LinksAwakening engine through these
// functions only. The engine is sp00nznet/LinksAwakening v0.1.0
// (gb-recompiled runtime) built as static libraries with hidden symbol
// visibility; these are its only exported entry points (see
// CMakeLists.txt).
//
// Framing model (host-driven): the launcher steps the engine one frame
// at a time on a CADisplayLink and presents the CPU framebuffer through
// one shared Metal view. There is no SDL window, renderer or event
// loop, and no SDL audio: the runtime's APU pushes stereo int16 PCM at
// 44,100 Hz into the host's ring buffer through the on_audio_sample
// callback, and the launcher's AVAudioEngine source node drains it
// (see la_render_audio).
//
// Lifecycle: start() once per process. Quitting to the picker parks the
// engine (stop(): SRAM saved, audio paused) — it stays resident, because
// a full teardown + rebuild is unnecessary work. Relaunching a parked
// engine is reset() (back to the title screen, SRAM kept) +
// set_paused(false). A fresh process launch starts clean. The context
// is created once (gb_context_create(NULL) = CGB) and rom_init runs
// once; there is no in-process teardown path (same as ALTTP), so
// gb_context_destroy never runs in-process — the save is written
// explicitly by save_sram()/stop() instead.
//
// The game is a static recomp plus a small interpreter fallback
// (gb_interpret) for the few jumps the recompiler cannot resolve — the
// same shape as Zelda II, which the user already accepted as native.
// No JIT anywhere.
//
// Upstream: sp00nznet/LinksAwakening, v0.1.0, commit 58437d3
// (2026-10-20), MIT; runtime sp00nznet/gb-recompiled @ c50ca3c, MIT.
// Game data: gen/rom.c + gen/rom_rom.c are generated privately from the
// user's own DX ROM (SHA-1 1c091225…) and fetched from the private data
// repo before configure — never in this repo, never in CI's source
// tree. See engines/la/README.md.

#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Framebuffer geometry: the PPU renders a 160x144 ARGB8888 frame; on
// little-endian arm64 that is BGRA byte order, which uploads directly
// into a MTLPixelFormatBGRA8Unorm texture (same as ALTTP's 256x224).
#define LA_FRAME_WIDTH 160
#define LA_FRAME_HEIGHT 144
#define LA_FRAME_BYTES_PER_PIXEL 4

// The Game Boy runs at 59.7275 Hz; the display runs at 60 Hz. la_step
// paces with the same wall-clock accumulator Zelda II uses (0..=5
// frames per tick, FIFO-depth nudge rate-limited to once per second),
// so the audio ring neither grows nor starves.
#define LA_FRAME_RATE 59.7275

// Input bitmask, matching the shared layout in ZELDAPadInput.h (the
// same layout ALTTP expects): Up/Down/Left/Right bits 4-7,
// Select/Start bits 2-3, A bit 8, B bit 0. The host translates this
// into the runtime's active-low g_joypad_dpad / g_joypad_buttons
// globals each frame (dpad Up 0x04 Down 0x08 Left 0x02 Right 0x01;
// buttons A 0x01 B 0x02 Select 0x04 Start 0x08).
#define LA_INPUT_UP     0x0010
#define LA_INPUT_DOWN   0x0020
#define LA_INPUT_LEFT   0x0040
#define LA_INPUT_RIGHT  0x0080
#define LA_INPUT_SELECT 0x0004
#define LA_INPUT_START  0x0008
#define LA_INPUT_A      0x0100
#define LA_INPUT_B      0x0001

#if defined(__GNUC__)
#define LA_EXPORT __attribute__((visibility("default")))
#else
#define LA_EXPORT
#endif

// Start the engine. data_dir is Documents/la; saves go to
// data_dir/linksawakening.sav (32 KiB battery RAM, atomic
// write-through). Returns 0 on success, non-zero with a short message
// in errbuf. Audio: the runtime pushes 44,100 Hz stereo int16 PCM
// into the host ring (see la_render_audio); audio failure never blocks
// launch — worst case it is silent.
LA_EXPORT int la_start(const char *data_dir, char *errbuf, size_t errbuf_size);

// Render `frames` frames of audio (interleaved int16, `channels`
// channels, at 44100 Hz) into buffer. Safe to call from a real-time
// audio thread: it touches only the audio ring mutex, and it fills
// the buffer with silence when the engine is not started or is paused.
// The launcher's AVAudioEngine source node calls this for every render
// block.
LA_EXPORT void la_render_audio(int16_t *buffer, int frames, int channels);

// Run the pacer (0..=5 frames at 59.7275 Hz) with the given input
// bitmask, drawing the PPU frame into pixels (ARGB8888, pitch bytes
// per row, at least 144 rows). Presents the last frame when paused or
// when the pacer steps zero frames. No-op when the engine is not
// started.
LA_EXPORT void la_step(int input_bits, uint8_t *pixels, size_t pitch);

// Pause/resume stepping and audio (call on resign-active /
// become-active).
LA_EXPORT void la_set_paused(bool paused);

// Save SRAM now (call on quit to the picker and on backgrounding).
LA_EXPORT void la_save_sram(void);

// Reset to the title screen, keeping SRAM (relaunch a parked engine).
LA_EXPORT void la_reset(void);

// Park the engine: save SRAM and silence audio. The engine stays
// resident for the rest of the process; see the lifecycle note above.
LA_EXPORT void la_stop(void);

// True once start() has succeeded.
LA_EXPORT bool la_is_running(void);

// --- Internal to the host glue (not launcher-facing) ------------------
// Push one stereo sample into the audio ring. Called by
// platform_ios.c's on_audio_sample callback.
void la_audio_push(int16_t left, int16_t right);

// Set the battery-RAM file path used by platform_ios.c's
// load/save_battery_ram callbacks. Called by la_start().
void la_platform_set_save_path(const char *path);

#ifdef __cplusplus
}
#endif
