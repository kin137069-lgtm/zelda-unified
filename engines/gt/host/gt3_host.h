// Zelda Unified — GT Advance 3 engine host API.
//
// The launcher (UIKit) drives the mstan/gbarecomp engine through these
// functions only. The engine is the vendored framework runtime
// (engines/gt/gbarecomp) + the generated GT3 game library (private data
// repo, gt3/, generated with --output-prefix gt3_ — see
// ~/workspace/zelda-unified/phase9-notes.md "The two-program problem");
// this file is the only API the launcher calls, mirroring
// engines/earthbound/host/earthbound_host.h.
//
// Framing model (host-driven over the runtime's TCP debug seam): the
// launcher steps the engine one frame at a time on a CADisplayLink,
// exactly like ALTTP / Zelda II / EarthBound. Under the hood the game
// core runs on its own thread inside gbarecomp::run_game() (headless,
// --tcp), and this host drives it with the TCP debug server's step /
// screenshot / audio_samples commands on the loopback socket — the seam
// the GT3 spike proved end to end (16,000-frame race path + 19,000-frame
// save path, FULLY_STATIC, 0 dispatch misses, 0 interpreted instructions).
// There is no SDL window and no SDL event loop; SDL is never linked in
// the iOS path (the framework builds its host_window stub).
//
// Program selection: GT Advance 3 is the SECOND native program in the
// executable — GT Advance 2's unprefixed code is the stock program
// (kDispatchTable). gt3_start() selects GT3 via
// RunOptions::select_native_program = &gt3_kNativeProgram (Patch 6, see
// engines/gt/patches/README.md); run_game() installs the selection
// after ROM verification and resets it to the stock program on return,
// so GT2 can never inherit a stale GT3 selection in the same process.
// A missing/empty dispatch table fails the run loudly, never silently
// runs the wrong game.
//
// Input: the shared overlay mask (shared/controls/ZELDAPadInput.h) is
// translated to the GBA KEYINPUT order (A 0x0001, B 0x0002, Select
// 0x0004, Start 0x0008, Right 0x0010, Left 0x0020, Up 0x0040, Down
// 0x0080, R 0x0100, L 0x0200, active-low) before each step. Driving
// layout: D-pad steer, A accelerate, B brake/reverse, L shift down,
// R shift up, Start pause, Select change view — the same shared layout
// as GT Advance 2. GT3 defines NO button chords: there is no nitro and
// no handbrake (those are GT2 rally mechanics); drifting is brake-tap
// + steer, and Select does nothing in-game. The overlay holds all
// pressed buttons in the mask at once, so no chord handling is needed
// either way.
//
// Audio: the TCP audio_samples drain is MONO at the guest mixer rate.
// gt3_render_audio duplicates it to stereo for the launcher's
// AVAudioEngine source node, which runs at GT3_AUDIO_SAMPLE_RATE.
// The spike did not verify audio samples; the host test checks the
// rate the game actually reports and that the render path yields
// non-zero samples. Stereo is a possible later improvement (the
// audio_cap ring carries per-channel arrays); mono is what the proven
// TCP seam offers.
//
// Saves: GT Advance 3 uses battery-backed EEPROM (512 B, 4 Kbit). The
// runtime flushes the save only on exit in TCP mode, so gt3_save()
// sends the flush_save command (a small addition to the vendored
// framework — see engines/gt/patches/README.md) and gt3_stop() quits,
// which flushes again. The save file is Documents/gt3/gt3.sav (atomic
// temp+rename write by the runtime). Unlike GT2, the save round-trip
// IS proven: the spike's save path wrote the 512-byte EEPROM via the
// garage SAVE menu and reloaded it (clear dot persists).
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
#define GT3_FRAME_WIDTH 240
#define GT3_FRAME_HEIGHT 160
#define GT3_FRAME_BYTES_PER_PIXEL 4

// The guest mixer rate for GT Advance 3 (the TCP audio_samples drain
// reports it). The host renders at 65,536 Hz — the same rate as GT
// Advance 2 — and the ring's last-sample hold absorbs any difference
// (zero-order-hold upsampling, correct pitch — the ring underruns
// while the game generates at half rate and pads with the last
// sample, so each early sample lasts two output samples). The rate
// GT3 actually reports is recorded by the host test.
#define GT3_AUDIO_SAMPLE_RATE 65536

// EEPROM save image size (GT Advance 3, EEPROM_V).
#define GT3_SAVE_SIZE 512

// The only ROM the import accepts: GT Advance 3 - Pro Concept Racing
// (USA). 8,388,608 bytes, SHA-1 f1b9dd89d0e1151b47545eab381fb44c8f4dcca5,
// CRC32 0a331e11, game code A2GE. SHA-1 is gbarecomp's ROM identity
// gate, so the host checks size + SHA-1 (the runtime re-verifies the
// SHA-1 at boot).
#define GT3_EXPECTED_SHA1 "f1b9dd89d0e1151b47545eab381fb44c8f4dcca5"
#define GT3_ROM_SIZE 8388608
#define GT3_ROM_CRC32 0x0a331e11u

#if defined(__GNUC__)
#define GT3_EXPORT __attribute__((visibility("default")))
#else
#define GT3_EXPORT
#endif

// Input bitmask: the shared overlay mask (shared/controls/ZELDAPadInput.h).
// The glue translates it to the GBA KEYINPUT layout before each step.

// Validate a .gba file without starting the engine: it must exist, be
// exactly GT3_ROM_SIZE bytes, and SHA-1 to GT3_EXPECTED_SHA1. True when
// it checks out. errbuf (may be NULL) gets a short message naming the
// failure and the expected hash, for the import screen.
GT3_EXPORT bool gt3_validate_rom(const char *path, char *errbuf, size_t errbuf_size);

// Start the engine. rom_path is the imported ROM
// (Documents/gt3/gtadvance3.gba); the save goes to save_path
// (Documents/gt3/gt3.sav); the runtime's player-owned state (config,
// diagnostics) goes under config_dir (Documents/gt3). The audio
// session must already be set up and active (the launcher does that,
// as for ALTTP); audio is rendered through gt3_render_audio() below —
// the launcher drives that from an AVAudioEngine source node at
// GT3_AUDIO_SAMPLE_RATE. Audio failure never blocks launch; worst case
// it is silent. Returns 0 on success, non-zero with a short message
// in errbuf. A second call while running is a no-op returning 0.
GT3_EXPORT int gt3_start(const char *rom_path, const char *save_path,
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
GT3_EXPORT int gt3_step(uint32_t shared_mask, uint8_t *bgra, size_t pitch,
                      char *errbuf, size_t errbuf_size);

// Render `frames` frames of audio (interleaved int16, `channels`
// channels, at GT3_AUDIO_SAMPLE_RATE) into buffer. Safe to call from a
// real-time audio thread: it only drains the mutex-protected FIFO the
// frame step fills, and never touches the socket or the session.
// Underrun pads with the last sample (upstream's PcmFifo behaviour),
// never zeros. Fills silence when the engine is not started or is
// paused.
GT3_EXPORT void gt3_render_audio(int16_t *buffer, int frames, int channels);

// Pause/resume stepping (call on resign-active / become-active).
// Pause = do not step; the guest's timing is driven by step calls, so
// not stepping freezes the game exactly. Audio outputs silence while
// paused.
GT3_EXPORT void gt3_set_paused(bool paused);

// Flush the battery save to disk now (call on quit to the picker and
// on backgrounding). Best-effort: a failed flush is logged, and
// gt3_stop() flushes again on the way out.
GT3_EXPORT void gt3_save(void);

// Stop the engine: flush the save, quit the game thread, join the
// server thread. The engine is fully gone after this; relaunching
// starts it again from the kept ROM + save, back at the title screen.
GT3_EXPORT void gt3_stop(void);

// True once start() has succeeded and the session is live.
GT3_EXPORT bool gt3_is_running(void);

#ifdef __cplusplus
}
#endif
