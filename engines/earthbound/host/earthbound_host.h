// Zelda Unified — EarthBound engine host API.
//
// The launcher (UIKit) drives the Phase Distorter engine through these
// functions only. The engine is a set of static libraries with hidden
// symbol visibility; these are its only exported entry points (see
// CMakeLists.txt).
//
// Framing model (host-driven): the launcher steps the engine one frame
// at a time on a CADisplayLink and presents the CPU framebuffer through
// one shared Metal view. There is no SDL window and no SDL event loop;
// SDL is never linked in the iOS path (EB_BUILD_FRONTEND=OFF).
//
// The engine is a static recompilation: the game code runs as compiled
// C++, the SNES hardware around it (CPU model, bus, PPU, SPC, DSP) is
// emulated in C++. No JIT, no interpreter of ROM bytes at runtime.
// The shipped path is the compatibility runtime (translated code +
// hardware model); the in-progress native engine / NativeSession route
// is out of scope.
//
// Lifecycle: start() once per play session. Quitting to the picker
// destroys the session (SRAM saved first) — GameSession has a real
// destructor, unlike zelda3, so teardown is safe and proven by the
// desktop's per-run construction. Relaunching rebuilds from the kept
// image + SRAM, back at the title screen. A fresh process launch
// starts clean. RAM does not grow across cycles.
//
// The game file is Documents/earthbound/earthbound.ebpak, produced on
// the phone by importing the user's own EarthBound (USA) ROM
// (SHA-256 a8fe2226… — the only dump the gate accepts). The donor ROM
// is never kept on the phone after import and never modified.
//
// Upstream: TheRunaway5/Phase-Distorter, v0.5, commit d6b5802, MIT.
// See engines/earthbound/README.md and docs/LICENSES.md.

#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Framebuffer geometry: native 4:3, 224 lines. The engine hands over
// 0xAARRGGBB words; on little-endian arm64 that is BGRA byte order,
// which uploads directly into a MTLPixelFormatBGRA8Unorm texture
// (alpha forced to 0xFF by the blit, as the desktop presenter does).
#define EARTHBOUND_FRAME_WIDTH 256
#define EARTHBOUND_FRAME_HEIGHT 224
#define EARTHBOUND_FRAME_BYTES_PER_PIXEL 4

// The DSP renders stereo int16 PCM at this rate. The launcher's
// AVAudioEngine source node runs at 32 kHz for this game (a second
// node beside ALTTP's 44.1 kHz node).
#define EARTHBOUND_AUDIO_SAMPLE_RATE 32000

// Battery SRAM size (one 8,192-byte hardware image; the game itself
// manages its three save slots — the host only mirrors the window to
// disk and never edits slots).
#define EARTHBOUND_SRAM_SIZE 8192

// Input bitmask: the shared overlay mask (shared/controls/ZELDAPadInput.h).
// The glue translates it to the SNES JOY1 layout the engine expects
// (bits 15..4: B=15, Y=14, Select=13, Start=12, Up=11, Down=10,
// Left=9, Right=8, A=7, X=6, L=5, R=4) before each step.

#if defined(__GNUC__)
#define EARTHBOUND_EXPORT __attribute__((visibility("default")))
#else
#define EARTHBOUND_EXPORT
#endif

// Validate a ROM file without importing it: true only for the
// unmodified EarthBound (USA) dump (SHA-256 a8fe2226…). A 512-byte
// copier header (.smc) is accepted and stripped before hashing; any
// other revision is rejected. Used by the import screen before
// accepting the file.
EARTHBOUND_EXPORT bool earthbound_validate_rom(const char *path);

// Validate an asset pack without starting the engine: true only when
// the pack decodes and its reconstructed image hashes to the USA ROM.
// Used by the picker status check (the pack, not the ROM, is what
// lives in Documents/earthbound/ after import).
EARTHBOUND_EXPORT bool earthbound_validate_pack(const char *path);

// Import a ROM into an asset pack: identify (USA only) + write
// pack_path (magic EBCDATA1, asset ranges only, atomic replace).
// The donor ROM is never modified. Returns 0 on success, non-zero
// with a short message in errbuf.
EARTHBOUND_EXPORT int earthbound_import_rom(const char *rom_path, const char *pack_path,
                                            char *errbuf, size_t errbuf_size);

// Start the engine. data_dir must contain earthbound.ebpak (+
// earthbound.srm if a save exists). Returns 0 on success, non-zero
// with a short message in errbuf. Audio: the engine renders its DSP
// audio through earthbound_render_audio() below — the launcher drives
// that from an AVAudioEngine source node at 32 kHz. Audio failure
// never blocks launch; worst case it is silent.
EARTHBOUND_EXPORT int earthbound_start(const char *data_dir, char *errbuf, size_t errbuf_size);

// Run 0, 1 or 2 frames (upstream eb::FramePacer at 60.0988 Hz decides
// how many are due on this tick; cap 2), drawing the newest frame
// into rgba (BGRA bytes, pitch bytes per row, at least 224 rows).
// Returns frames stepped, or <0 + message in errbuf on an engine
// fault (STP / unknown code) — the host parks the game and shows the
// error; a fault ends the session, it never corrupts a save (SRAM is
// only written on quit/background, never mid-frame). No-op when the
// engine is not started or is paused.
EARTHBOUND_EXPORT int earthbound_step(uint16_t pad_bits, uint8_t *rgba, size_t pitch,
                                      char *errbuf, size_t errbuf_size);

// Render `frames` frames of audio (interleaved int16, `channels`
// channels, at 32000 Hz) into buffer. Safe to call from a real-time
// audio thread: it only drains the mutex-protected FIFO the frame
// step fills, and never touches the session or DSP. Underrun pads
// with the last sample (upstream's PcmFifo behaviour), never zeros.
// Fills silence when the engine is not started or is paused.
EARTHBOUND_EXPORT void earthbound_render_audio(int16_t *buffer, int frames, int channels);

// Pause/resume stepping (call on resign-active / become-active).
// Pause = do not step; NMI timing is driven by step calls, so not
// stepping freezes the game exactly. Audio outputs silence while
// paused.
EARTHBOUND_EXPORT void earthbound_set_paused(bool paused);

// Save SRAM now (call on quit to the picker and on backgrounding).
// Atomic replace (temp file + rename).
EARTHBOUND_EXPORT void earthbound_save_sram(void);

// Reset to the title screen, keeping SRAM (relaunch a parked engine):
// destroy the session and rebuild it from the kept image + SRAM.
EARTHBOUND_EXPORT void earthbound_reset(void);

// Stop the engine: save SRAM, silence audio, destroy the session.
// The engine is fully gone after this; relaunching starts it again
// from the kept image + SRAM.
EARTHBOUND_EXPORT void earthbound_stop(void);

// True once start() has succeeded and the session is live.
EARTHBOUND_EXPORT bool earthbound_is_running(void);

#ifdef __cplusplus
}
#endif
