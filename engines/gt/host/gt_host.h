// Zelda Unified — GT Advance 2 engine host API.
//
// The launcher (UIKit) drives the mstan/gbarecomp engine through these
// functions only. The engine is the vendored framework runtime
// (engines/gt/gbarecomp) + the generated GT2 game library (private data
// repo, fetched before configure); this file is the only API the
// launcher calls, mirroring engines/earthbound/host/earthbound_host.h.
//
// Framing model (host-driven over the runtime's TCP debug seam): the
// launcher steps the engine one frame at a time on a CADisplayLink,
// exactly like ALTTP / Zelda II / EarthBound. Under the hood the game
// core runs on its own thread inside gbarecomp::run_game() (headless,
// --tcp), and this host drives it with the TCP debug server's step /
// screenshot / audio_samples commands on the loopback socket — the seam
// the GT2 spike proved end to end (7,000 frames, FULLY_STATIC, 0
// dispatch misses, 0 interpreted instructions). There is no SDL window
// and no SDL event loop; SDL is never linked in the iOS path (the
// framework builds its host_window stub).
//
// Input: the shared overlay mask (shared/controls/ZELDAPadInput.h) is
// translated to the GBA KEYINPUT order (A 0x0001, B 0x0002, Select
// 0x0004, Start 0x0008, Right 0x0010, Left 0x0020, Up 0x0040, Down
// 0x0080, R 0x0100, L 0x0200, active-low) before each step. The driving
// chords need no special handling — the overlay holds all pressed
// buttons in the mask at once (A+B nitro, L+R handbrake, L+R+A
// emergency brake).
//
// Audio: the TCP audio_samples drain is MONO at the guest mixer rate
// (65,536 Hz for GT Advance 2 — the game runs its Direct Sound at the
// high rate). gt_render_audio duplicates it to stereo for the
// launcher's AVAudioEngine source node, which runs at
// GT_AUDIO_SAMPLE_RATE. Stereo is a possible later improvement (the
// audio_cap ring carries per-channel arrays); mono is what the proven
// TCP seam offers.
//
// Saves: GT Advance 2 uses battery-backed EEPROM (8 KB). The runtime
// flushes the save only on exit in TCP mode, so gt_save() sends the
// flush_save command (a small addition to the vendored framework — see
// engines/gt/patches/README.md) and gt_stop() quits, which flushes
// again. The save file is Documents/gt2.sav (atomic temp+rename write
// by the runtime).
//
// Lifecycle: start() once per play session; stop() on quit to the
// picker (saves, destroys the session — the EarthBound model, not
// TMC's park/resume: run_game() cannot be restarted in-process once
// it returns). Relaunching starts it again from the kept ROM + save,
// back at the title screen.
//
// Upstream: mstan/gbarecomp @ 75540b2, PolyForm Noncommercial 1.0.0 —
// the app stays private. See engines/gt/README.md and docs/LICENSES.md.

#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Framebuffer geometry: the GBA's 240x160. The host hands over BGRA8
// pixels (0xFF000000 | r<<16 | g<<8 | b), which upload directly into a
// MTLPixelFormatBGRA8Unorm texture on little-endian arm64.
#define GT_FRAME_WIDTH 240
#define GT_FRAME_HEIGHT 160
#define GT_FRAME_BYTES_PER_PIXEL 4

// The guest mixer rate for GT Advance 2 (the TCP audio_samples drain
// reports it). It starts at 32,768 Hz (boot) and settles at 65,536 Hz
// once the game's sound engine starts; the host renders at 65,536 Hz
// and the ring's last-sample hold absorbs the early difference
// (zero-order-hold upsampling, correct pitch — the ring underruns
// while the game generates at half rate and pads with the last
// sample, so each early sample lasts two output samples).
#define GT_AUDIO_SAMPLE_RATE 65536

// EEPROM save image size (GT Advance 2, EEPROM_V).
#define GT_SAVE_SIZE 8192

// The only ROM the import accepts: GT Advance 2 - Rally Racing (USA).
// 8,388,608 bytes, SHA-1 7a7c2a76bc5c7995b5186d90c5fdd7bc303f0e85,
// CRC32 f335db88, game code AGWE. SHA-1 is gbarecomp's ROM identity
// gate, so the host checks size + SHA-1 (the runtime re-verifies the
// SHA-1 at boot).
#define GT_EXPECTED_SHA1 "7a7c2a76bc5c7995b5186d90c5fdd7bc303f0e85"
#define GT_ROM_SIZE 8388608
#define GT_ROM_CRC32 0xf335db88u

#if defined(__GNUC__)
#define GT_EXPORT __attribute__((visibility("default")))
#else
#define GT_EXPORT
#endif

// Input bitmask: the shared overlay mask (shared/controls/ZELDAPadInput.h).
// The glue translates it to the GBA KEYINPUT layout before each step.

// Validate a .gba file without starting the engine: it must exist, be
// exactly GT_ROM_SIZE bytes, and SHA-1 to GT_EXPECTED_SHA1. True when
// it checks out. errbuf (may be NULL) gets a short message naming the
// failure and the expected hash, for the import screen.
GT_EXPORT bool gt_validate_rom(const char *path, char *errbuf, size_t errbuf_size);

// Start the engine. rom_path is the imported ROM
// (Documents/gt2/gtadvance2.gba); the save goes to save_path
// (Documents/gt2/gt2.sav); the runtime's player-owned state (config,
// diagnostics) goes under config_dir (Documents/gt2). The audio
// session must already be set up and active (the launcher does that,
// as for ALTTP); audio is rendered through gt_render_audio() below —
// the launcher drives that from an AVAudioEngine source node at
// GT_AUDIO_SAMPLE_RATE. Audio failure never blocks launch; worst case
// it is silent. Returns 0 on success, non-zero with a short message
// in errbuf. A second call while running is a no-op returning 0.
GT_EXPORT int gt_start(const char *rom_path, const char *save_path,
                       const char *config_dir,
                       char *errbuf, size_t errbuf_size);

// Run one frame (the guest's 59.7275 Hz frame) with the held keys
// (shared-layout bitmask), drawing the newest frame into bgra (BGRA
// bytes, pitch bytes per row, at least 160 rows). Returns 1 on a
// stepped frame, 0 when paused or not started, or <0 + message in
// errbuf on an engine fault (lost connection to the game thread) —
// the host parks the game and shows the error; a fault ends the
// session, it never corrupts a save (the save is only written on
// flush/quit, never mid-frame). No-op when the engine is not started
// or is paused.
GT_EXPORT int gt_step(uint32_t shared_mask, uint8_t *bgra, size_t pitch,
                      char *errbuf, size_t errbuf_size);

// Render `frames` frames of audio (interleaved int16, `channels`
// channels, at GT_AUDIO_SAMPLE_RATE) into buffer. Safe to call from a
// real-time audio thread: it only drains the mutex-protected FIFO the
// frame step fills, and never touches the socket or the session.
// Underrun pads with the last sample (upstream's PcmFifo behaviour),
// never zeros. Fills silence when the engine is not started or is
// paused.
GT_EXPORT void gt_render_audio(int16_t *buffer, int frames, int channels);

// Pause/resume stepping (call on resign-active / become-active).
// Pause = do not step; the guest's timing is driven by step calls, so
// not stepping freezes the game exactly. Audio outputs silence while
// paused.
GT_EXPORT void gt_set_paused(bool paused);

// Flush the battery save to disk now (call on quit to the picker and
// on backgrounding). Best-effort: a failed flush is logged, and
// gt_stop() flushes again on the way out.
GT_EXPORT void gt_save(void);

// Stop the engine: flush the save, quit the game thread, join the
// server thread. The engine is fully gone after this; relaunching
// starts it again from the kept ROM + save, back at the title screen.
GT_EXPORT void gt_stop(void);

// True once start() has succeeded and the session is live.
GT_EXPORT bool gt_is_running(void);

#ifdef __cplusplus
}
#endif
