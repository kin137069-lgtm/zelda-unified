// Zelda Unified — The Minish Cap engine host glue (see tmc_host.h).
//
// Thin wrappers over awkitsune's Frontend*/RomData*/Audio* API. The
// only file in the app that talks to the engine directly, besides the
// launcher's EngineHostViewController. Compiled into the app target
// (not into tmc_port): the engine libraries stay pure upstream +
// CMake flags, and this file is where the unified app's decisions
// live (save path, cache path, pacing, input translation).

#import "tmc_host.h"

#include <CommonCrypto/CommonCrypto.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <string.h>

#include <AVFoundation/AVFoundation.h>

#include "audio.h"
#include "displaysync.h"
#include "displaysynccore.h"
#include "frontend.h"
#include "port/hw.h"
#include "port/romdata.h"

static bool sRunning = false;
static mach_timebase_info_data_t sTimebase;
static bool sTimebaseReady = false;

// audio.c (RemoteIO) asks for the session's rate through this
// function, which upstream's iOS shell (ios/audiosession.m) provides.
// The unified launcher owns the session, so the host provides it:
// the current output sample rate, 0 when there is none.
double AudioSessionSampleRate(void) {
    return [AVAudioSession sharedInstance].sampleRate;
}

// ---------------------------------------------------------------- ROM gate

bool tmc_validate_rom(const char *path, char *errbuf, size_t errbuf_size) {
    FILE *f = fopen(path, "rb");
    if (f == NULL) {
        if (errbuf != NULL)
            snprintf(errbuf, errbuf_size, "Could not read the file.");
        return false;
    }
    // The GBA header's game code lives at 0xAC ("BZME" for this game);
    // read the header first so a wrong file gets a specific message.
    uint8_t header[0xC0];
    size_t header_len = fread(header, 1, sizeof(header), f);
    fseek(f, 0, SEEK_END);
    long size = ftell(f);
    fseek(f, 0, SEEK_SET);
    if (size != TMC_ROM_SIZE) {
        fclose(f);
        if (errbuf != NULL)
            snprintf(errbuf, errbuf_size,
                     "That file is %ld bytes; The Minish Cap (USA) is %d bytes.",
                     size, TMC_ROM_SIZE);
        return false;
    }
    // SHA-1 is what ROM checksums use (upstream's romdata.c does the
    // same, with the same suppression).
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    CC_SHA1_CTX sha;
    CC_SHA1_Init(&sha);
    uint8_t buf[65536];
    size_t n;
    while ((n = fread(buf, 1, sizeof(buf), f)) > 0)
        CC_SHA1_Update(&sha, buf, (CC_LONG)n);
    fclose(f);
    uint8_t digest[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1_Final(digest, &sha);
#pragma clang diagnostic pop
    char hex[2 * CC_SHA1_DIGEST_LENGTH + 1];
    for (int i = 0; i < CC_SHA1_DIGEST_LENGTH; i++)
        snprintf(hex + 2 * i, 3, "%02x", digest[i]);
    if (strcmp(hex, TMC_EXPECTED_SHA1) == 0)
        return true;
    if (errbuf != NULL) {
        // Same split as upstream's RomDataExtract: the USA header with
        // different contents is a patched/modified dump; anything else
        // is not this game at all.
        if (header_len >= 0xB0 && memcmp(header + 0xAC, "BZME", 4) == 0)
            snprintf(errbuf, errbuf_size,
                     "That file has the USA game's header but different contents "
                     "(SHA-1 %s, expected %s). A patched ROM or a bad dump will not work.",
                     hex, TMC_EXPECTED_SHA1);
        else
            snprintf(errbuf, errbuf_size,
                     "That is not The Minish Cap (USA) (SHA-1 %s, expected %s).",
                     hex, TMC_EXPECTED_SHA1);
    }
    return false;
}

// ---------------------------------------------------------------- extraction

typedef struct {
    tmc_extract_progress fn;
    void *context;
} TMCProgressBridge;

static void TMCOnProgress(void *context, RomDataStage stage, double fraction) {
    TMCProgressBridge *bridge = context;
    if (bridge->fn != NULL)
        bridge->fn(bridge->context, RomDataStageName(stage), fraction);
}

bool tmc_extract(const char *rom_path, const char *cache_path,
                 tmc_extract_progress progress, void *progress_context,
                 char *errbuf, size_t errbuf_size) {
    char message[1024] = "";
    TMCProgressBridge bridge = { progress, progress_context };
    RomDataResult result = RomDataExtract(rom_path, cache_path,
                                          progress != NULL ? TMCOnProgress : NULL,
                                          progress != NULL ? &bridge : NULL,
                                          message, sizeof(message));
    if (result != ROMDATA_OK) {
        if (errbuf != NULL)
            snprintf(errbuf, errbuf_size, "%s", message);
        return false;
    }
    // Load the cache just written, so a bad write is caught here and
    // not at the first Play.
    return tmc_load_cache(cache_path, errbuf, errbuf_size);
}

bool tmc_load_cache(const char *cache_path, char *errbuf, size_t errbuf_size) {
    char message[1024] = "";
    RomDataResult result = RomDataLoad(cache_path, message, sizeof(message));
    if (result != ROMDATA_OK) {
        if (errbuf != NULL)
            snprintf(errbuf, errbuf_size, "%s", message);
        return false;
    }
    return true;
}

// ---------------------------------------------------------------- lifecycle

int tmc_start(const char *rom_path, const char *save_path, const char *cache_path,
              char *errbuf, size_t errbuf_size) {
    if (sRunning)
        return 0;
    char message[1024] = "";

    FrontendSetSavePath(save_path);

    // The cache is written by the import screen; if it is missing or
    // stale (deleted via Files, or an older build), re-extract from
    // the stored ROM instead of failing — this path is rare and
    // synchronous, a few seconds at most.
    if (!tmc_load_cache(cache_path, message, sizeof(message))) {
        NSLog(@"ZeldaUnified: TMC cache unusable (%s); re-extracting from the stored ROM", message);
        if (!tmc_extract(rom_path, cache_path, NULL, NULL, message, sizeof(message))) {
            if (errbuf != NULL)
                snprintf(errbuf, errbuf_size, "%s", message);
            return 1;
        }
    }

    if (!sTimebaseReady) {
        mach_timebase_info(&sTimebase);
        sTimebaseReady = true;
    }
    DisplaySyncCoreInit();
    // Audio failure never blocks launch: the game runs silent, as for
    // ALTTP. The launcher has already set the session category and
    // activated it.
    if (!AudioStart())
        NSLog(@"ZeldaUnified: TMC audio could not start — running silent");
    FrontendSetPacing(FRONTEND_PACING_DISPLAY_SYNC);
    FrontendStartGame();
    sRunning = true;
    return 0;
}

void tmc_set_keys(uint32_t shared_mask) {
    // Shared layout (ZELDAPadInput.h) -> GBA KEYINPUT order (hw.h).
    // Directions are rotated (Up 0x0010 -> 0x0040, Down 0x0020 ->
    // 0x0080, Left 0x0040 -> 0x0020, Right 0x0080 -> 0x0010); A/B and
    // L/R swap nibbles (A 0x0100 -> 0x0001, B 0x0001 -> 0x0002,
    // L 0x0400 -> 0x0200, R 0x0800 -> 0x0100). Select/Start are
    // already in place (0x0004 / 0x0008).
    uint16_t keys = 0;
    if (shared_mask & 0x0010) keys |= HW_KEY_UP;     // shared Up
    if (shared_mask & 0x0020) keys |= HW_KEY_DOWN;   // shared Down
    if (shared_mask & 0x0040) keys |= HW_KEY_LEFT;   // shared Left
    if (shared_mask & 0x0080) keys |= HW_KEY_RIGHT;  // shared Right
    if (shared_mask & 0x0004) keys |= HW_KEY_SELECT;
    if (shared_mask & 0x0008) keys |= HW_KEY_START;
    if (shared_mask & 0x0100) keys |= HW_KEY_A;      // shared A
    if (shared_mask & 0x0001) keys |= HW_KEY_B;      // shared B
    if (shared_mask & 0x0400) keys |= HW_KEY_L;      // shared L
    if (shared_mask & 0x0800) keys |= HW_KEY_R;      // shared R
    FrontendSetKeys(keys);
}

bool tmc_copy_frame(uint32_t *pixels, uint64_t *sequence, bool *cut) {
    int width = 0, height = 0;
    bool gpuAvailable = false, cpuAvailable = false;
    bool fresh = FrontendCopyFrame(pixels, &width, &height, sequence, cut,
                                   NULL, &gpuAvailable, &cpuAvailable);
    // The game only ever publishes 240x160 CPU frames (no GPU PPU in
    // phase 5); a fresh frame without CPU data is not one to draw.
    return fresh && cpuAvailable;
}

void tmc_set_paused(bool paused) {
    FrontendSetPaused(paused);
}

bool tmc_is_paused(void) {
    return FrontendIsPaused();
}

bool tmc_wait_until_paused(int timeout_ms) {
    return FrontendWaitUntilPaused(timeout_ms);
}

void tmc_set_fast_forward(bool on) {
    FrontendSetFastForward(on);
}

void tmc_request_reset(void) {
    FrontendRequestReset();
}

void tmc_display_sync_tick(double target_timestamp) {
    if (!sTimebaseReady) {
        mach_timebase_info(&sTimebase);
        sTimebaseReady = true;
    }
    // targetTimestamp is seconds on the CACurrentMediaTime clock;
    // mach ticks are what DisplaySyncTick takes (awkitsune's
    // ios/displaysync.m converts the same way).
    uint64_t ticks = (uint64_t)(target_timestamp * 1e9 * sTimebase.denom / sTimebase.numer);
    DisplaySyncTick(ticks);
}

bool tmc_display_sync_active(void) {
    return DisplaySyncActive();
}

bool tmc_audio_set_running(bool running) {
    return AudioSetRunning(running);
}

void tmc_save(void) {
    // No-op by design: the port's eeprom.c writes the whole 8 KB
    // EEPROM image through to the save file on every block write, so
    // there is nothing to flush on quit or backgrounding.
}

void tmc_park(void) {
    if (!sRunning)
        return;
    FrontendSetPaused(true);
    FrontendWaitUntilPaused(200);
    AudioSetRunning(false);
}

void tmc_resume(void) {
    if (!sRunning)
        return;
    FrontendSetPaused(false);
    AudioSetRunning(true);
}

void tmc_stop(void) {
    FrontendStopGame();
}

bool tmc_is_running(void) {
    return sRunning;
}
