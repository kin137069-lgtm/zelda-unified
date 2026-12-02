// Zelda Unified — Zelda II engine host API.
//
// The launcher (UIKit) drives the z2rs engine through these functions
// only. The engine is a Rust static library (crate z2-ios, see
// engines/zelda2/z2rs/crates/z2-ios/); these are its only exported
// entry points (see CMakeLists.txt).
//
// Framing model (host-driven): the launcher steps the engine one frame
// at a time on a CADisplayLink and presents the CPU framebuffer through
// one shared Metal view. There is no SDL and no winit in the iOS path
// at all; the engine is a 6502 interpreter with Rust routines swapped
// in via traps (see engines/zelda2/README.md).
//
// Lifecycle: start() once per process. Quitting to the picker parks the
// engine (stop(): SRAM saved, audio paused) — it stays resident, because
// a full teardown + rebuild is unnecessary work. Relaunching a parked
// engine is reset() (back to the title screen, SRAM kept) +
// set_paused(false). A fresh process launch starts clean.
//
// Upstream: troyedwardsjr/z2rs, v0.6.0, commit 4c5e344 (2026-10-22),
// MIT.

#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Framebuffer geometry: the PPU renders a 256x240 indexed frame; the
// glue blits it to RGBA (R/B swapped for the host's BGRA8Unorm Metal
// texture) at 4 bytes per pixel.
#define ZELDA2_FRAME_WIDTH 256
#define ZELDA2_FRAME_HEIGHT 240
#define ZELDA2_FRAME_BYTES_PER_PIXEL 4

// Input pad byte (NES contract, LSB-first): A=bit 0, B=bit 1,
// Select=bit 2, Start=bit 3, Up=bit 4, Down=bit 5, Left=bit 6,
// Right=bit 7. The host translates its shared input mask
// (ZELDAPadInput.h) into this byte. Single player only (pad 2 unused).
#define ZELDA2_INPUT_A      0x01
#define ZELDA2_INPUT_B      0x02
#define ZELDA2_INPUT_SELECT 0x04
#define ZELDA2_INPUT_START  0x08
#define ZELDA2_INPUT_UP     0x10
#define ZELDA2_INPUT_DOWN   0x20
#define ZELDA2_INPUT_LEFT   0x40
#define ZELDA2_INPUT_RIGHT  0x80

#if defined(__GNUC__)
#define ZELDA2_EXPORT __attribute__((visibility("default")))
#else
#define ZELDA2_EXPORT
#endif

// Validate a Zelda II .nes file without starting the engine: the file
// must be the No-Intro USA dump — headered (262,160 bytes) or bare
// (262,144 bytes), body CRC32 BA322865, SHA1
// 11333adb723a5975e0ecca3aee8f4747aa8d2d26. True only for that dump.
// Used by the import screen before accepting the file.
ZELDA2_EXPORT bool zelda2_validate_rom(const char *path);

// Start the engine. data_dir must contain zelda2.nes (validated by
// the launcher first); saves go to data_dir/sram.sav (8 KiB raw WRAM).
// Returns 0 on success, non-zero with a short message in errbuf.
// Audio: the engine renders its APU audio through
// zelda2_render_audio() below — the launcher drives that from an
// AVAudioEngine source node, the same pattern as ALTTP.
ZELDA2_EXPORT int zelda2_start(const char *data_dir, char *errbuf, size_t errbuf_size);

// Render `frames` frames of audio (interleaved int16, `channels`
// channels, at 44100 Hz) into buffer. Safe to call from a real-time
// audio thread: it touches only the audio FIFO mutex, and it fills
// the buffer with silence when the engine is not started or is
// paused. The launcher's AVAudioEngine source node calls this for
// every render block; audio failure never blocks launch — worst case
// it is silent.
ZELDA2_EXPORT void zelda2_render_audio(int16_t *buffer, int frames, int channels);

// Run frames with the given pad byte (see ZELDA2_INPUT_* above),
// drawing the frame into pixels (RGBA, pitch bytes per row, at
// least 240 rows). The frame pacer decides how many frames to step
// per tick (0..=5: the game runs at 60.0988 Hz, the display at 60 Hz).
// No-op when the engine is not started; presents the last frame when
// paused.
ZELDA2_EXPORT void zelda2_step(uint8_t pad_byte, uint8_t *pixels, size_t pitch);

// Pause/resume stepping and audio (call on resign-active /
// become-active).
ZELDA2_EXPORT void zelda2_set_paused(bool paused);

// Save SRAM now (call on quit to the picker and on backgrounding).
// Writes nothing when the interpreter has faulted (a faulted frame
// must not persist a corrupt save).
ZELDA2_EXPORT void zelda2_save_sram(void);

// Reset to the title screen, keeping SRAM (relaunch a parked engine).
ZELDA2_EXPORT void zelda2_reset(void);

// Park the engine: save SRAM and silence audio. The engine stays
// resident for the rest of the process; see the lifecycle note above.
ZELDA2_EXPORT void zelda2_stop(void);

// True once start() has succeeded.
ZELDA2_EXPORT bool zelda2_is_running(void);

#ifdef __cplusplus
}
#endif
