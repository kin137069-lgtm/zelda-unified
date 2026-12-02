// Zelda Unified — EarthBound engine host glue.
//
// The launcher (UIKit) owns the app, steps the engine one frame at a
// time on a CADisplayLink, and presents the engine's CPU framebuffer
// through one shared Metal view (host-driven framing, see
// docs/ARCHITECTURE.md). The engine is Phase Distorter v0.5
// (TheRunaway5, MIT): a static recompilation — the game code runs as
// compiled C++, the SNES hardware around it in C++ — exposed through
// eb::GameSession, which is explicitly SDL-free: it takes explicit
// controller input and has no host clock, SDL window, input polling,
// file access, or presentation-rate policy.
//
// What the glue does (mirrors the desktop's run_session +
// session_storage.cpp, minus the desktop shell):
//   * Import: eb::identify_rom (SHA-256 gate, USA only) +
//     eb::import_assets -> Documents/earthbound/earthbound.ebpak
//     (magic EBCDATA1, asset ranges only, atomic replace; the donor
//     ROM is never modified).
//   * Start: eb::load_game_assets (verifies the reconstructed image
//     SHA-256 before exposing it) -> GameSession(image, US,
//     enhanced_gameplay_timing=false) -> configure_presentation(256,
//     false, false) -> load SRAM into save_memory() before the first
//     step.
//   * Step: upstream eb::FramePacer (60.09881389744051 Hz, header-only)
//     decides 0/1/2 frames per tick; each step = advance_frame +
//     take_audio_samples into the FIFO; then blit native_pixels()
//     (0xAARRGGBB -> BGRA bytes, alpha forced to 0xFF) into the host
//     framebuffer. Do NOT "step 1 per tick and hope": the drift is
//     ~0.0988 frames/second, unbounded over a play session.
//   * Audio: the main thread drains take_audio_samples() after each
//     step into a mutex-protected FIFO; the AVAudioEngine source node
//     (real-time thread) drains the FIFO only and never touches the
//     session/DSP — the same split as the desktop.
//   * Saves: the 8,192-byte SRAM window is mirrored to disk atomically
//     on quit/background; the game manages its own three slots.
//   * Teardown: GameSession has a real destructor; stop() destroys
//     the session outright (unlike zelda3, which stays resident).
//
// What is deliberately NOT carried over:
//   * The SDL/OpenGL desktop frontend (eb_video, eb_desktop,
//     eb_imgui, frame_presenter.cpp) — the Metal blit replaces it.
//   * Widescreen (needs the native sprite runtime), CRT filter,
//     photosensitivity filter, direct rendering, native sprite
//     runtime, host sprite resources, NativeSession, save states
//     (.PDSNAP), the ImGui debug panel, MSU-1, Redux, achievements.
//   * The native engine (eb_native_engine is linked only because
//     eb_core depends on it; GameSession never uses it in the
//     compatibility runtime).
//
// Every extern "C" export wraps its body in try/catch: C++ exceptions
// must never cross into ObjC (same rule as the Rust catch_unwind in
// phase 2). An engine fault (STP / unknown code) throws out of
// advance_frame; the glue catches it, destroys the session, and
// reports the message — a fault ends the session, never corrupts a
// save.
//
// Upstream: TheRunaway5/Phase-Distorter, v0.5, commit d6b5802, MIT.
// See engines/earthbound/README.md and docs/LICENSES.md.

#include "earthbound_host.h"

#include <cstdio>
#include <cstring>
#include <deque>
#include <filesystem>
#include <fstream>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <vector>

#include "eb/asset_store.hpp"
#include "eb/frame_pacer.hpp"
#include "eb/game_session.hpp"
#include "generated/generated_assets.hpp"

namespace {

// ---------------------------------------------------------------- state

std::unique_ptr<eb::GameSession> g_session;
eb::GameAssets g_assets;  // kept alive: reset() rebuilds from this image
std::string g_dataDir;
bool g_started = false;
bool g_paused = false;
std::string g_fault;  // last engine-fault message, if any

// Frame pacing: upstream's own clock (60.09881389744051 Hz), not 60 Hz.
std::optional<eb::FramePacer> g_pacer;

// Audio FIFO: filled on the main thread after each step, drained only
// by the real-time audio thread. Cap: 2 seconds of stereo at 32 kHz;
// overrun drops the oldest samples (steady state matches production,
// so the cap is a safety valve only).
std::mutex g_audioMutex;
std::deque<std::int16_t> g_audioFifo;
std::int16_t g_lastLeft = 0;
std::int16_t g_lastRight = 0;
constexpr std::size_t kAudioFifoCap = 32000 * 2 * 2;

std::string PackPath() { return g_dataDir + "/earthbound.ebpak"; }
std::string SramPath() { return g_dataDir + "/earthbound.srm"; }

void SetError(char *errbuf, std::size_t errbuf_size, const std::string &message) {
    if (errbuf != nullptr && errbuf_size > 0)
        std::snprintf(errbuf, errbuf_size, "%s", message.c_str());
}

// Shared overlay mask -> SNES JOY1 bits 15..4 (see the header).
// Shared: A 0x0100, B 0x0001, X 0x0200, Y 0x0002, L 0x0400, R 0x0800,
// Select 0x0004, Start 0x0008, Up 0x0010, Down 0x0020, Left 0x0040,
// Right 0x0080. JOY1: B=15, Y=14, Select=13, Start=12, Up=11,
// Down=10, Left=9, Right=8, A=7, X=6, L=5, R=4.
std::uint16_t TranslatePad(std::uint16_t shared) {
    std::uint16_t joy = 0;
    if (shared & 0x0001) joy |= (1u << 15);  // B
    if (shared & 0x0002) joy |= (1u << 14);  // Y
    if (shared & 0x0004) joy |= (1u << 13);  // Select
    if (shared & 0x0008) joy |= (1u << 12);  // Start
    if (shared & 0x0010) joy |= (1u << 11);  // Up
    if (shared & 0x0020) joy |= (1u << 10);  // Down
    if (shared & 0x0040) joy |= (1u << 9);   // Left
    if (shared & 0x0080) joy |= (1u << 8);   // Right
    if (shared & 0x0100) joy |= (1u << 7);   // A
    if (shared & 0x0200) joy |= (1u << 6);   // X
    if (shared & 0x0400) joy |= (1u << 5);   // L
    if (shared & 0x0800) joy |= (1u << 4);   // R
    return joy;
}

void DrainAudioIntoFifo() {
    std::vector<std::int16_t> samples = g_session->take_audio_samples();
    if (samples.empty())
        return;
    std::lock_guard<std::mutex> lock(g_audioMutex);
    for (std::int16_t s : samples)
        g_audioFifo.push_back(s);
    while (g_audioFifo.size() > kAudioFifoCap)
        g_audioFifo.pop_front();
    if (samples.size() >= 2) {
        g_lastLeft = samples[samples.size() - 2];
        g_lastRight = samples[samples.size() - 1];
    }
}

// One frame: step the engine, drain its audio, blit the newest
// framebuffer (0xAARRGGBB words -> BGRA bytes, alpha forced to 0xFF,
// as the desktop presenter does). Throws on engine fault.
void StepOneFrame(std::uint16_t joy, std::uint8_t *rgba, std::size_t pitch) {
    g_session->advance_frame(joy);
    DrainAudioIntoFifo();
    std::span<const std::uint32_t, 256 * 224> pixels = g_session->native_pixels();
    for (int y = 0; y < EARTHBOUND_FRAME_HEIGHT; y++) {
        std::uint32_t *row = reinterpret_cast<std::uint32_t *>(rgba + (std::size_t)y * pitch);
        const std::uint32_t *src = &pixels[(std::size_t)y * EARTHBOUND_FRAME_WIDTH];
        for (int x = 0; x < EARTHBOUND_FRAME_WIDTH; x++)
            row[x] = (src[x] & 0x00FFFFFFu) | 0xFF000000u;
    }
}

bool LoadSram(std::string &error) {
    std::ifstream in(SramPath(), std::ios::binary);
    if (!in)
        return true;  // missing file = first run, not an error
    std::vector<std::uint8_t> bytes((std::istreambuf_iterator<char>(in)),
                                    std::istreambuf_iterator<char>());
    if (bytes.size() != EARTHBOUND_SRAM_SIZE) {
        error = "earthbound.srm has the wrong size; delete it and import again.";
        return false;
    }
    std::span<std::uint8_t> save = g_session->save_memory();
    std::memcpy(save.data(), bytes.data(), EARTHBOUND_SRAM_SIZE);
    return true;
}

void WriteSramNow() {
    if (!g_session)
        return;
    std::span<const std::uint8_t> save = g_session->save_memory();
    std::string tmp = SramPath() + ".tmp";
    {
        std::ofstream out(tmp, std::ios::binary | std::ios::trunc);
        if (!out)
            return;
        out.write(reinterpret_cast<const char *>(save.data()),
                  static_cast<std::streamsize>(save.size()));
        out.flush();
        if (!out)
            return;
    }
    std::error_code ec;
    std::filesystem::rename(tmp, SramPath(), ec);
    if (ec)
        std::filesystem::remove(tmp, ec);
}

void BuildSession(std::string &error) {
    g_session = std::make_unique<eb::GameSession>(g_assets.image, eb::GameVersion::US,
                                                  /*enhanced_gameplay_timing=*/false);
    g_session->configure_presentation(256, /*identify_flashing_effects=*/false,
                                      /*direct_rendering=*/false);
    if (!LoadSram(error)) {
        g_session.reset();
        return;
    }
    g_pacer.emplace(eb::FramePacer::Clock::now());
}

}  // namespace

// ---------------------------------------------------------------- exports

extern "C" {

bool earthbound_validate_rom(const char *path) {
    if (path == nullptr)
        return false;
    try {
        const eb::AssetProfile &profile =
            eb::identify_rom(std::filesystem::path(path), eb::asset_profiles());
        return profile.version == eb::GameVersion::US;
    } catch (const std::exception &) {
        return false;
    }
}

bool earthbound_validate_pack(const char *path) {
    if (path == nullptr)
        return false;
    try {
        eb::GameAssets assets =
            eb::load_game_assets(std::filesystem::path(path), eb::asset_profiles());
        return assets.version == eb::GameVersion::US && !assets.image.empty();
    } catch (const std::exception &) {
        return false;
    }
}

int earthbound_import_rom(const char *rom_path, const char *pack_path,
                          char *errbuf, size_t errbuf_size) {
    if (rom_path == nullptr || pack_path == nullptr) {
        SetError(errbuf, errbuf_size, "Missing file path.");
        return 1;
    }
    try {
        const eb::AssetProfile &profile = eb::identify_rom(
            std::filesystem::path(rom_path), eb::asset_profiles());
        if (profile.version != eb::GameVersion::US) {
            SetError(errbuf, errbuf_size,
                     "That ROM is not the EarthBound (USA) dump this game needs.");
            return 1;
        }
        eb::import_assets(std::filesystem::path(rom_path),
                          std::filesystem::path(pack_path), profile.layout);
        return 0;
    } catch (const std::exception &e) {
        SetError(errbuf, errbuf_size, e.what());
        return 1;
    }
}

int earthbound_start(const char *data_dir, char *errbuf, size_t errbuf_size) {
    if (g_started)
        return 0;
    if (data_dir == nullptr) {
        SetError(errbuf, errbuf_size, "Cannot open the game folder.");
        return 1;
    }
    g_dataDir = data_dir;
    try {
        g_assets = eb::load_game_assets(PackPath(), eb::asset_profiles());
        if (g_assets.version != eb::GameVersion::US || g_assets.image.empty()) {
            SetError(errbuf, errbuf_size,
                     "earthbound.ebpak is not an EarthBound (USA) pack. Import your ROM again.");
            return 1;
        }
        std::string error;
        BuildSession(error);
        if (!g_session) {
            SetError(errbuf, errbuf_size, error.empty() ? "Could not start the game." : error);
            return 1;
        }
    } catch (const std::exception &e) {
        g_session.reset();
        SetError(errbuf, errbuf_size, e.what());
        return 1;
    }
    g_started = true;
    g_paused = false;
    g_fault.clear();
    return 0;
}

int earthbound_step(uint16_t pad_bits, uint8_t *rgba, size_t pitch,
                    char *errbuf, size_t errbuf_size) {
    if (!g_started || g_paused || !g_session || rgba == nullptr)
        return 0;
    if (pitch < (std::size_t)EARTHBOUND_FRAME_WIDTH * EARTHBOUND_FRAME_BYTES_PER_PIXEL)
        return 0;
    try {
        const std::uint16_t joy = TranslatePad(pad_bits);
        const auto now = eb::FramePacer::Clock::now();
        int stepped = 0;
        while (stepped < 2) {
            if (g_pacer->deadline() > now)
                break;  // no frame due yet on this tick
            StepOneFrame(joy, rgba, pitch);
            stepped++;
            g_pacer->advance(now, 1);  // moves the deadline one period; clamps after suspension
        }
        return stepped;
    } catch (const std::exception &e) {
        // Engine fault (STP / unknown code): end the session, never
        // corrupt a save. The host parks the game and shows the error.
        g_fault = e.what();
        g_session.reset();
        g_started = false;
        SetError(errbuf, errbuf_size, g_fault);
        return -1;
    }
}

void earthbound_render_audio(int16_t *buffer, int frames, int channels) {
    if (buffer == nullptr || frames <= 0)
        return;
    if (!g_started || g_paused) {
        std::memset(buffer, 0, (std::size_t)frames * (std::size_t)channels * sizeof(int16_t));
        return;
    }
    std::lock_guard<std::mutex> lock(g_audioMutex);
    for (int i = 0; i < frames; i++) {
        std::int16_t left = g_lastLeft;
        std::int16_t right = g_lastRight;
        if (g_audioFifo.size() >= 2) {
            left = g_audioFifo.front();
            g_audioFifo.pop_front();
            right = g_audioFifo.front();
            g_audioFifo.pop_front();
            g_lastLeft = left;
            g_lastRight = right;
        }
        // Underrun pads with the last sample (upstream's PcmFifo
        // behaviour), never zeros — zero-padding clicks.
        if (channels >= 2) {
            buffer[i * channels] = left;
            buffer[i * channels + 1] = right;
        } else {
            buffer[i * channels] = static_cast<std::int16_t>((static_cast<int>(left) +
                                                              static_cast<int>(right)) / 2);
        }
        for (int c = 2; c < channels; c++)
            buffer[i * channels + c] = 0;
    }
}

void earthbound_set_paused(bool paused) {
    g_paused = paused;
}

void earthbound_save_sram(void) {
    if (!g_started || !g_session)
        return;
    WriteSramNow();
}

void earthbound_reset(void) {
    if (!g_started)
        return;
    try {
        std::string error;
        g_session.reset();
        BuildSession(error);
        if (!g_session) {
            g_started = false;
            g_fault = error.empty() ? "Could not restart the game." : error;
        }
    } catch (const std::exception &e) {
        g_session.reset();
        g_started = false;
        g_fault = e.what();
    }
}

void earthbound_stop(void) {
    if (!g_started)
        return;
    // Save SRAM first, then destroy the session outright. Unlike
    // zelda3 there is a real destructor, so nothing stays resident.
    WriteSramNow();
    g_session.reset();
    g_assets.image.clear();
    g_assets.image.shrink_to_fit();
    g_pacer.reset();
    {
        std::lock_guard<std::mutex> lock(g_audioMutex);
        g_audioFifo.clear();
    }
    g_started = false;
    g_paused = true;
}

bool earthbound_is_running(void) {
    return g_started && g_session != nullptr;
}

}  // extern "C"
