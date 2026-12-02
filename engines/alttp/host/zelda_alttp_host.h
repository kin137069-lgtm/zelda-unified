// Zelda Unified — A Link to the Past engine host API.
//
// The launcher (UIKit) drives the zelda3 engine through these functions
// only. The engine is a static library with hidden symbol visibility;
// these are its only exported entry points (see CMakeLists.txt).
//
// Framing model (host-driven): the launcher steps the engine one frame
// at a time on a CADisplayLink and presents the CPU framebuffer through
// one shared Metal view. There is no SDL window and no SDL event loop;
// SDL is initialised audio-only inside the engine host.
//
// Lifecycle: start() once per process. Quitting to the picker parks the
// engine (stop(): SRAM saved, audio paused) — it stays resident, because
// upstream has no teardown and re-running ZeldaInitialize() would leak
// its allocations. Relaunching a parked engine is reset() (back to the
// title screen, SRAM kept) + set_paused(false). A fresh process launch
// starts clean.
//
// Upstream: snesrev/zelda3, master 45a149d8 (2026-10-02), MIT.

#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Framebuffer geometry with the shipped 4:3 defaults (no extended aspect
// ratio, 224 lines). The PPU writes ARGB8888 pixels; on little-endian
// arm64 that is BGRA byte order, which uploads directly into a
// MTLPixelFormatBGRA8Unorm texture.
#define ZELDA_ALTTP_FRAME_WIDTH 256
#define ZELDA_ALTTP_FRAME_HEIGHT 224
#define ZELDA_ALTTP_FRAME_BYTES_PER_PIXEL 4

// Input bitmask, matching the engine's g_input1_state layout (see
// upstream main.c kKbdRemap: Up/Down/Left/Right are bits 4-7,
// Select/Start bits 2-3, A/B/X/Y/L/R bits 8/0/9/1/10/11).
#define ZELDA_ALTTP_INPUT_UP     0x0010
#define ZELDA_ALTTP_INPUT_DOWN   0x0020
#define ZELDA_ALTTP_INPUT_LEFT   0x0040
#define ZELDA_ALTTP_INPUT_RIGHT  0x0080
#define ZELDA_ALTTP_INPUT_SELECT 0x0004
#define ZELDA_ALTTP_INPUT_START  0x0008
#define ZELDA_ALTTP_INPUT_A      0x0100
#define ZELDA_ALTTP_INPUT_B      0x0001
#define ZELDA_ALTTP_INPUT_X      0x0200
#define ZELDA_ALTTP_INPUT_Y      0x0002
#define ZELDA_ALTTP_INPUT_L      0x0400
#define ZELDA_ALTTP_INPUT_R      0x0800

#if defined(__GNUC__)
#define ZELDA_ALTTP_EXPORT __attribute__((visibility("default")))
#else
#define ZELDA_ALTTP_EXPORT
#endif

// Validate a zelda3_assets.dat file without starting the engine: the
// file must exist, carry the assets signature, declare 165 assets, and
// pass the full per-asset offset walk. True when it checks out.
ZELDA_ALTTP_EXPORT bool zelda_alttp_validate_assets(const char *path);

// Start the engine. data_dir must contain zelda3_assets.dat (validated
// by the launcher first) and zelda3.ini; saves go to data_dir/saves/.
// Returns 0 on success, non-zero with a short message in errbuf.
// Audio: the engine renders its SPC audio through
// zelda_alttp_render_audio() below — the launcher drives that from an
// AVAudioEngine source node. SDL is never used for audio (its iOS
// driver left the device paused forever on this phone: the device
// starts paused and only upstream's main loop unpauses it, which this
// host does not have — v0.1.1 was silent for exactly that reason).
ZELDA_ALTTP_EXPORT int zelda_alttp_start(const char *data_dir, char *errbuf, size_t errbuf_size);

// Render `frames` frames of audio (interleaved int16, `channels`
// channels, at the 44100 Hz the shipped config uses) into buffer.
// Safe to call from a real-time audio thread: it takes the same APU
// mutex the frame step uses (SDL mutexes are recursive), and it fills
// the buffer with silence when the engine is not started or is paused.
// The launcher's AVAudioEngine source node calls this for every render
// block; audio failure never blocks launch — worst case it is silent.
ZELDA_ALTTP_EXPORT void zelda_alttp_render_audio(int16_t *buffer, int frames, int channels);

// Run one frame with the given input bitmask, drawing the PPU frame into
// pixels (ARGB8888, pitch bytes per row, at least 224 rows). No-op when
// the engine is not started or is paused.
ZELDA_ALTTP_EXPORT void zelda_alttp_step(int input_bits, uint8_t *pixels, size_t pitch);

// Pause/resume audio (call on resign-active / become-active).
ZELDA_ALTTP_EXPORT void zelda_alttp_set_paused(bool paused);

// Save SRAM now (call on quit to the picker and on backgrounding).
ZELDA_ALTTP_EXPORT void zelda_alttp_save_sram(void);

// Reset to the title screen, keeping SRAM (relaunch a parked engine).
ZELDA_ALTTP_EXPORT void zelda_alttp_reset(void);

// Park the engine: save SRAM and silence audio. The engine stays
// resident for the rest of the process; see the lifecycle note above.
ZELDA_ALTTP_EXPORT void zelda_alttp_stop(void);

// True once start() has succeeded.
ZELDA_ALTTP_EXPORT bool zelda_alttp_is_running(void);

#ifdef __cplusplus
}
#endif
