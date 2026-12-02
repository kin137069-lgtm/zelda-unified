// Zelda Unified — A Link to the Past engine host glue.
//
// This file replaces upstream zelda3's src/main.c (which is NOT compiled
// into the app). Upstream main() owns the SDL window, the SDL renderer,
// the SDL event loop and the app entry point — none of which the unified
// launcher wants. The launcher owns the app (UIKit), steps the engine one
// frame at a time on a CADisplayLink, and presents the engine's CPU
// framebuffer through one shared Metal view (host-driven framing, see
// docs/ARCHITECTURE.md).
//
// What is kept from main.c, verbatim in behaviour:
//   * LoadAssets() — reads zelda3_assets.dat from the current directory.
//   * ZeldaApuLock()/ZeldaApuUnlock() — the audio mutex, also used by
//     zelda_rtl.c (ZeldaReset / save-state paths).
//   * FindInAssetArray() — used all over the engine via the k* macros.
//   * Die() — upstream's fatal-error path (unreachable for asset problems:
//     the launcher validates the file first, see zelda_alttp_validate_assets).
//   * The init sequence and the config clamping from main().
// Audio is NOT from SDL any more: SDL's iOS driver opens its device
// paused and only upstream's main loop unpauses it, which this host
// does not have — v0.1.1 played silent on device for exactly that
// reason. The launcher drives ZeldaRenderAudio from AVAudioEngine
// (zelda_alttp_render_audio below); SDL is never initialised for audio
// and never touches the app delegate or a window.
//
// What is deliberately NOT carried over:
//   * The SDL window/renderer/event loop, keyboard/gamepad input (the
//     launcher injects the input bitmask directly into ZeldaRunFrame),
//   * LoadLinkGraphics() (custom ZSPR sprites; the shipped zelda3.ini
//     leaves LinkGraphics unset), the OpenGL renderer, save states,
//     replays, cheats, window scaling, turbo.
//   * SwitchDirectory() — the launcher chdirs to the per-game folder
//     before calling zelda_alttp_start().
//
// Upstream: snesrev/zelda3, master 45a149d8 (2026-10-02), MIT.
// See engines/alttp/README.md and docs/LICENSES.md.

#include "../host/zelda_alttp_host.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <stdbool.h>
#include <SDL.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#include "snes/ppu.h"

#include "types.h"
#include "variables.h"

#include "zelda_rtl.h"
#include "zelda_cpu_infra.h"

#include "config.h"
#include "assets.h"
#include "load_gfx.h"
#include "util.h"
#include "audio.h"

enum {
  kDefaultFreq = 44100,
  kDefaultChannels = 2,
  kDefaultSamples = 2048,
};

// ---------------------------------------------------------------- globals
// (g_asset_ptrs / g_asset_sizes are declared extern in assets.h and were
// defined in upstream main.c; they live here now.)

const uint8 *g_asset_ptrs[kNumberOfAssets];
uint32 g_asset_sizes[kNumberOfAssets];

static SDL_mutex *g_audio_mutex;
static int g_ppu_render_flags = 0;
static bool g_started = false;
static bool g_paused = false;

void NORETURN Die(const char *error) {
  fprintf(stderr, "Error: %s\n", error);
  exit(1);
}

void ZeldaApuLock() {
  SDL_LockMutex(g_audio_mutex);
}

void ZeldaApuUnlock() {
  SDL_UnlockMutex(g_audio_mutex);
}

MemBlk FindInAssetArray(int asset, int idx) {
  return FindIndexInMemblk((MemBlk) { g_asset_ptrs[asset], g_asset_sizes[asset] }, idx);
}

// ---------------------------------------------------------------- assets

static const uint8 kAssetsSigBytes[] = { kAssets_Sig };

// Shared header check used by both the launcher-side validator and
// LoadAssets(): signature (48 bytes) + asset count (165) + the full
// per-asset offset walk, so a truncated or corrupt file is rejected
// before the engine ever sees it.
static bool CheckAssetsHeader(const uint8 *data, size_t length) {
  if (length < 16 + 32 + 32 + 8 + kNumberOfAssets * 4 ||
      memcmp(data, kAssetsSigBytes, 48) != 0 ||
      *(uint32 *)(data + 80) != kNumberOfAssets)
    return false;
  uint32 offset = 88 + kNumberOfAssets * 4 + *(uint32 *)(data + 84);
  for (size_t i = 0; i < kNumberOfAssets; i++) {
    uint32 size = *(uint32 *)(data + 88 + i * 4);
    offset = (offset + 3) & ~3;
    if ((uint64)offset + size > length)
      return false;
    offset += size;
  }
  return true;
}

bool zelda_alttp_validate_assets(const char *path) {
  size_t length = 0;
  uint8 *data = ReadWholeFile(path, &length);
  if (!data)
    return false;
  bool ok = CheckAssetsHeader(data, length);
  free(data);
  return ok;
}

static void LoadAssets() {
  size_t length = 0;
  uint8 *data = ReadWholeFile("zelda3_assets.dat", &length);
  if (!data)
    Die("Failed to read zelda3_assets.dat. Please see the README for information about how you get this file.");

  if (!CheckAssetsHeader(data, length))
    Die("Invalid assets file");

  uint32 offset = 88 + kNumberOfAssets * 4 + *(uint32 *)(data + 84);

  for (size_t i = 0; i < kNumberOfAssets; i++) {
    uint32 size = *(uint32 *)(data + 88 + i * 4);
    offset = (offset + 3) & ~3;
    g_asset_sizes[i] = size;
    g_asset_ptrs[i] = data + offset;
    offset += size;
  }

  if (g_config.features0 & kFeatures0_DimFlashes) { // patch dungeon floor palettes
    kPalette_DungBgMain[0x484] = 0x70;
    kPalette_DungBgMain[0x485] = 0x95;
    kPalette_DungBgMain[0x486] = 0x57;
  }
}

// ---------------------------------------------------------------- audio
// The launcher drives the engine's SPC audio from AVAudioEngine (see
// zelda_alttp_render_audio above). There is no SDL audio callback any
// more — see the StartAudio note.

static int StartAudio() {
  // The mutex is created first, unconditionally, so it is always valid:
  // the frame step and the APU lock use it whether audio is enabled,
  // opened, or silent.
  //
  // No SDL audio here on purpose. SDL's iOS driver opens its device
  // PAUSED, and only upstream main.c's loop unpauses it
  // (audiopaused starts true; the loop calls SDL_PauseAudioDevice
  // when g_paused changes). This host has no such loop, nothing ever
  // unpaused the device, and v0.1.1 played silent on device even
  // though the session was active and the open succeeded. The launcher
  // drives ZeldaRenderAudio from AVAudioEngine instead (see
  // zelda_alttp_render_audio below), so SDL never touches audio.
  g_audio_mutex = SDL_CreateMutex();
  if (!g_audio_mutex) {
    fprintf(stderr, "Failed to create audio mutex\n");
    return 1;
  }
  return 0;
}

// Render audio for the launcher's AVAudioEngine source node. See the
// header: silence when not started or paused, never a launch blocker.
void zelda_alttp_render_audio(int16_t *buffer, int frames, int channels) {
  if (buffer == NULL || frames <= 0)
    return;
  if (!g_started || g_paused || g_audio_mutex == NULL) {
    memset(buffer, 0, (size_t)frames * (size_t)channels * sizeof(int16_t));
    return;
  }
  // ZeldaRenderAudio takes the APU mutex itself; the frame step takes
  // the same mutex around ZeldaRunFrame, so the render thread and the
  // frame step can never run the SPC state at once.
  ZeldaRenderAudio(buffer, frames, channels);
  ZeldaDiscardUnusedAudioFrames();
}

// ---------------------------------------------------------------- lifecycle

int zelda_alttp_start(const char *data_dir, char *errbuf, size_t errbuf_size) {
  if (g_started)
    return 0;
  if (chdir(data_dir) != 0) {
    snprintf(errbuf, errbuf_size, "Cannot open the game folder.");
    return 1;
  }
  mkdir("saves", 0755);

  // The launcher validates the file first; this is the backstop.
  size_t dat_len = 0;
  uint8 *dat_probe = ReadWholeFile("zelda3_assets.dat", &dat_len);
  if (!dat_probe || !CheckAssetsHeader(dat_probe, dat_len)) {
    free(dat_probe);
    snprintf(errbuf, errbuf_size, "zelda3_assets.dat is missing or invalid.");
    return 1;
  }
  free(dat_probe);

  ParseConfigFile(NULL);

  // Same clamping as upstream main() after parsing, for the fields the
  // host-driven path uses. The shipped zelda3.ini already sets them all;
  // this only guards against a partial file.
  if (g_config.audio_freq < 11025 || g_config.audio_freq > 48000)
    g_config.audio_freq = kDefaultFreq;
  if (g_config.audio_channels < 1 || g_config.audio_channels > 2)
    g_config.audio_channels = kDefaultChannels;
  if (g_config.audio_samples <= 0 || ((g_config.audio_samples & (g_config.audio_samples - 1)) != 0))
    g_config.audio_samples = kDefaultSamples;

  LoadAssets();

  ZeldaInitialize();
  // 4:3 defaults: no extended aspect ratio, 224 lines.
  g_zenv.ppu->extraLeftRight = 0;

  g_wanted_zelda_features = g_config.features0;

  g_ppu_render_flags = g_config.new_renderer * kPpuRenderFlags_NewRenderer |
                       g_config.enhanced_mode7 * kPpuRenderFlags_4x4Mode7 |
                       g_config.extend_y * kPpuRenderFlags_Height240 |
                       g_config.no_sprite_limits * kPpuRenderFlags_NoSpriteLimits;
  ZeldaEnableMsu(g_config.enable_msu);
  ZeldaSetLanguage(g_config.language);

  // Audio is never a launch blocker: the AVAudioEngine path is set up
  // by the launcher after start() succeeds, and a silent start is
  // always better than a failed one.
  if (StartAudio() != 0)
    fprintf(stderr, "ZeldaUnified: audio unavailable, starting silent\n");

  ZeldaReadSram();
  g_started = true;
  g_paused = false;
  return 0;
}

void zelda_alttp_step(int input_bits, uint8_t *pixels, size_t pitch) {
  if (!g_started || g_paused)
    return;
  // Same lock as upstream main()'s loop: the audio callback renders from
  // the same SPC state on its own thread.
  SDL_LockMutex(g_audio_mutex);
  ZeldaRunFrame(input_bits);
  SDL_UnlockMutex(g_audio_mutex);
  ZeldaDrawPpuFrame(pixels, pitch, g_ppu_render_flags);
}

void zelda_alttp_set_paused(bool paused) {
  g_paused = paused;
  // The AVAudioEngine render block reads g_paused through
  // zelda_alttp_render_audio and outputs silence while paused; the
  // launcher also pauses the audio engine itself. There is no SDL
  // device to pause any more.
}

void zelda_alttp_save_sram(void) {
  if (!g_started)
    return;
  SDL_LockMutex(g_audio_mutex);
  ZeldaWriteSram();
  SDL_UnlockMutex(g_audio_mutex);
}

void zelda_alttp_reset(void) {
  if (!g_started)
    return;
  SDL_LockMutex(g_audio_mutex);
  ZeldaReset(true);  // back to the title screen, SRAM kept
  SDL_UnlockMutex(g_audio_mutex);
}

void zelda_alttp_stop(void) {
  if (!g_started)
    return;
  // Park the engine: save SRAM and silence audio. There is no upstream
  // teardown (ZeldaInitialize has no matching shutdown and re-running it
  // would leak the dma/ppu/sram allocations), so the engine stays resident
  // for the rest of the process; relaunching uses zelda_alttp_reset().
  zelda_alttp_save_sram();
  zelda_alttp_set_paused(true);
}

bool zelda_alttp_is_running(void) {
  return g_started;
}

int zelda_alttp_current_item(void) {
  if (!g_started)
    return 0;
  // current_item_y (g_ram+0x303): the item Y fires — see
  // Link_HandleYItem in player.c. Read on the main thread between
  // steps; the engine only writes this byte while stepping, also on
  // the main thread, so no lock is needed. The audio thread never
  // touches WRAM item state.
  uint8_t item = current_item_y;
  if (item == 8) {
    // The shovel/flute slot: the shovel is replaced by the flute.
    // link_item_flute == 1 means shovel, anything else non-zero
    // means flute (LinkItem_ShovelAndFlute in player.c).
    return (link_item_flute == 1) ? 8 : 22;
  }
  if (item > 21)
    return 0;
  return item;
}
