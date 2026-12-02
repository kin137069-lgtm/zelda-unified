// Zelda Unified — The Minish Cap engine host API.
//
// The launcher (UIKit) drives the awkitsune/tmc_macos engine through
// these functions only. The engine is three static libraries
// (tmc_game + tmc_port + tmc_data, hidden symbol visibility); this
// file is the only API the launcher calls, mirroring
// engines/alttp/host/zelda_alttp_host.h.
//
// Framing model (thread-owned, NOT host-driven): unlike ALTTP, the
// launcher does not step this engine. AgbMain() runs its own loop on
// a game thread (port/src/apple/game.c); the launcher feeds keys,
// copies the newest published frame through the shared Metal view,
// and drives DisplaySyncTick from its display link. Pacing is
// display-sync (one game frame per display refresh); the accurate
// 59.73 Hz timer is the fallback the engine picks itself when the
// display cannot be followed.
//
// Lifecycle: start() once per process. Quitting to the picker PARKS
// the engine (set_paused(true) + audio stopped) — it keeps its exact
// place, like awkitsune's own app pausing on background. Relaunching
// a parked engine resumes in place (set_paused(false)); reset() is
// the separate "back to title" path. NEVER call tmc_stop() on quit:
// FrontendStopGame parks the game thread forever and it cannot be
// restarted in-process. A fresh process launch starts clean.
//
// Upstream: awkitsune/tmc_macos @ dbb54d1 (2026-11-19), v1.2.1,
// unlicensed — the app stays private. See engines/tmc/README.md.
//
// Framebuffer geometry: the GBA's 240x160. The port publishes BGRA8
// pixels (0xFF000000 | r<<16 | g<<8 | b), which upload directly into
// a MTLPixelFormatBGRA8Unorm texture on little-endian arm64.

#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define TMC_FRAME_WIDTH 240
#define TMC_FRAME_HEIGHT 160
#define TMC_FRAME_BYTES_PER_PIXEL 4

// The only ROM the import accepts: The Minish Cap (USA). SHA-1 of
// the 16,777,216-byte .gba, as checked by upstream's romdata.c
// (kUsaSha1) and by tmc_validate_rom below.
#define TMC_EXPECTED_SHA1 "b4bd50e4131b027c334547b4524e2dbbd4227130"
#define TMC_ROM_SIZE 16777216

// Input bitmask, in the launcher's shared layout (ZELDAPadInput.h:
// Up/Down/Left/Right bits 4-7, Select/Start bits 2-3, A/B/L/R bits
// 8/0/10/11). tmc_set_keys translates it to the GBA KEYINPUT order
// (port/include/port/hw.h: A 0x0001, B 0x0002, Select 0x0004,
// Start 0x0008, Right 0x0010, Left 0x0020, Up 0x0040, Down 0x0080,
// R 0x0100, L 0x0200) before handing it to the game thread.

// Validate a .gba file without starting the engine: it must exist,
// be exactly TMC_ROM_SIZE bytes, and SHA-1 to TMC_EXPECTED_SHA1.
// True when it checks out. errbuf (may be NULL) gets a short message
// naming the failure and the expected hash, for the import screen.
bool tmc_validate_rom(const char *path, char *errbuf, size_t errbuf_size);

// Extraction progress, called on the extracting thread: stage is a
// short name ("Verifying ROM", "Extracting graphics", ...) and
// fraction is overall progress, 0 to 1.
typedef void (*tmc_extract_progress)(void *context, const char *stage, double fraction);

// Extract the game data from a validated ROM into the cache file
// (Documents/tmc/gamedata.bin), then load it, so the engine can
// start. True on success. The ROM is SHA-1-checked again inside
// (RomDataExtract), so a file that changed since validation still
// fails here with the reason in errbuf.
bool tmc_extract(const char *rom_path, const char *cache_path,
                 tmc_extract_progress progress, void *progress_context,
                 char *errbuf, size_t errbuf_size);

// Load the extracted cache without re-extracting. True when the
// cache is present, current, and fills the game's data. Called by
// tmc_start; exposed so the import screen can check the cache it
// just wrote.
bool tmc_load_cache(const char *cache_path, char *errbuf, size_t errbuf_size);

// Start the engine. rom_path is the imported ROM (minishcap.gba),
// cache_path the extracted cache (gamedata.bin); the save goes to
// save_path (Documents/tmc.sav, the 8 KB EEPROM image).
// The audio session must already be set up and active (the launcher
// does that, as for ALTTP); the engine starts its own RemoteIO
// output unit. Returns 0 on success, non-zero with a short message
// in errbuf. Starts the game thread once per process; a second call
// is a no-op returning 0.
int tmc_start(const char *rom_path, const char *save_path, const char *cache_path,
              char *errbuf, size_t errbuf_size);

// Feed the held keys (shared-layout bitmask, translated inside) to
// the game thread. Atomic; safe to call from any thread, once per
// display-link tick. No-op before start.
void tmc_set_keys(uint32_t shared_mask);

// Copy the newest published frame (BGRA8, 240x160) into pixels if
// it is newer than *sequence, updating *sequence. *cut is set when a
// reset or state load came in between (the picture does not follow
// on from the previous frame). Returns whether a frame was copied.
// Safe to call from the main thread.
bool tmc_copy_frame(uint32_t *pixels, uint64_t *sequence, bool *cut);

// Pause/resume the game thread (at loop boundaries; a paused game
// can still save). True while paused.
void tmc_set_paused(bool paused);
bool tmc_is_paused(void);

// Wait (up to timeoutMs) until the game thread has stopped at its
// loop boundary after a pause, so it writes nothing more until
// resumed. True once it has, or if the game has not started.
bool tmc_wait_until_paused(int timeout_ms);

// Fast-forward: the game thread runs at up to 4x while on. Driven
// by the overlay's ⏩ button; off by default.
void tmc_set_fast_forward(bool on);

// Reset to the title screen through the game's own soft reset
// (A+B+Select+Start held for 4 frames), keeping the EEPROM save.
// The "back to title" path for a parked engine.
void tmc_request_reset(void);

// Display sync: feed the display link's tick (its targetTimestamp,
// seconds on the CACurrentMediaTime clock) so the game thread can aim
// each frame at its refresh. Converted to mach_absolute_time ticks
// the way awkitsune's ios/displaysync.m does it. Call once per
// display-link tick while the game runs. True while the display is
// being followed (usable + ticking).
void tmc_display_sync_tick(double target_timestamp);
bool tmc_display_sync_active(void);

// Start/stop the RemoteIO output unit (interruptions, background,
// parking). True while the unit is running.
bool tmc_audio_set_running(bool running);

// Save the EEPROM now. Currently a no-op: the port's eeprom.c writes
// the whole 8 KB image through to the save file on every block
// write, so there is nothing to flush. Kept so the launcher can
// call it on quit/backgrounding exactly as it does for ALTTP.
void tmc_save(void);

// Park the engine: pause the game thread and stop audio. The engine
// stays resident for the rest of the process; relaunch is
// tmc_set_paused(false) + tmc_audio_set_running(true). NEVER call
// FrontendStopGame on quit — it parks the game thread forever with
// no restart in-process; see the lifecycle note above.
void tmc_park(void);

// Resume a parked engine in place (no reset): unpause + restart
// audio + the caller restarts its display link.
void tmc_resume(void);

// Stop the game thread at its next frame boundary. ONE-WAY: the
// thread parks forever and cannot be restarted in-process. Only for
// process teardown, if at all. The launcher never calls this.
void tmc_stop(void);

// True once start() has succeeded.
bool tmc_is_running(void);

#ifdef __cplusplus
}
#endif
