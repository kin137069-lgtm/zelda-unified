// Zelda Unified — Colin McRae Rally 2.0 engine host (see cmr2_host.h).
//
// Thread-owned + host-stepped over the runtime's TCP debug seam:
// cmr2_start() spawns the run_game() server thread (StackedThread, 16 MiB
// — the server loop's own stack; the guest runs on the runtime's inner
// game thread, which the vendored framework sizes to the 256 MiB mobile
// reservation — see engines/gt/patches/README.md), then connects to its
// loopback TCP server. cmr2_step() sends one batched step (with the
// frame's KEYINPUT) + screenshot + audio_samples per display tick, all
// on the calling thread. Audio flows step -> mono ring -> the
// AVAudioEngine render callback.

#include "cmr2_host.h"

#include "ZELDAPadInput.h"
#include "sha1.h"  // gba::sha1 — src/gba is on the include path (gbarecomp_target_runtime)
#include "mobile_platform.h"
#include "runtime.h"

// The prefixed CMR2 program descriptor, defined by the generated
// cmr2_dispatch_table.cpp (private data repo, cmr2/). cmr2_start()
// hands it to run_game() via RunOptions::select_native_program
// (Patch 6) — the prefixed program never auto-registers.
extern "C" const RuntimeNativeProgram cmr2_kNativeProgram;

#include <arpa/inet.h>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <netinet/in.h>
#include <string>
#include <sys/socket.h>
#include <sys/types.h>
#include <thread>
#include <unistd.h>
#include <vector>

namespace {

// ---------------------------------------------------------------- constants

constexpr uint16_t kCmr2TcpPort = 19844;
constexpr uint32_t kCmr2KeyinputNone = 0x03FF;  // active-low: nothing pressed
constexpr size_t kAudioRingSamples = 65536;   // 1 s of mono at 65,536 Hz
constexpr int kSocketTimeoutSec = 5;          // a wedged game thread must not hang the UI
constexpr int kConnectRetries = 100;          // 100 x 100 ms = 10 s max
constexpr int kStopJoinTimeoutMs = 5000;

// ---------------------------------------------------------------- hex + json

inline int hex_val(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

// Decode `hex` (exactly 2*out_len chars) into out. False on bad input.
bool hex_decode(const char* hex, size_t hex_len, uint8_t* out, size_t out_len) {
    if (hex_len != out_len * 2) return false;
    for (size_t i = 0; i < out_len; ++i) {
        const int hi = hex_val(hex[2 * i]);
        const int lo = hex_val(hex[2 * i + 1]);
        if (hi < 0 || lo < 0) return false;
        out[i] = static_cast<uint8_t>((hi << 4) | lo);
    }
    return true;
}

// `"key":true` in a one-line JSON reply.
bool json_ok(const std::string& reply) {
    return reply.find("\"ok\":true") != std::string::npos;
}

// `"key":<unsigned>` in a one-line JSON reply. False when absent/unparsable.
bool json_u64(const std::string& reply, const char* key, uint64_t* out) {
    std::string pat = std::string("\"") + key + "\":";
    const size_t at = reply.find(pat);
    if (at == std::string::npos) return false;
    const char* p = reply.c_str() + at + pat.size();
    char* end = nullptr;
    const unsigned long long v = std::strtoull(p, &end, 10);
    if (end == p) return false;
    *out = static_cast<uint64_t>(v);
    return true;
}

// Span of the `"data":"<hex>"` value: pointer + hex length. False when absent.
bool json_data_span(const std::string& reply, const char** data, size_t* len) {
    static const char kPat[] = "\"data\":\"";
    const size_t at = reply.find(kPat);
    if (at == std::string::npos) return false;
    const size_t begin = at + sizeof(kPat) - 1;
    const size_t end = reply.find('"', begin);
    if (end == std::string::npos) return false;
    *data = reply.c_str() + begin;
    *len = end - begin;
    return true;
}

// Shared overlay mask -> GBA KEYINPUT (active-low). Every held button
// clears its bit at once, so any chord the game defines falls out of
// the mask; CMR2's L/R are change view / handbrake (no gear shifting
// — the shared driving layout's L/R shift paddles do not apply here),
// Select pauses, Start starts the race.
uint16_t shared_to_keyinput(uint32_t mask) {
    uint16_t k = static_cast<uint16_t>(kCmr2KeyinputNone);
    if (mask & ZELDAInputA)      k &= ~uint16_t(0x0001);
    if (mask & ZELDAInputB)      k &= ~uint16_t(0x0002);
    if (mask & ZELDAInputSelect) k &= ~uint16_t(0x0004);
    if (mask & ZELDAInputStart)  k &= ~uint16_t(0x0008);
    if (mask & ZELDAInputRight)  k &= ~uint16_t(0x0010);
    if (mask & ZELDAInputLeft)   k &= ~uint16_t(0x0020);
    if (mask & ZELDAInputUp)     k &= ~uint16_t(0x0040);
    if (mask & ZELDAInputDown)   k &= ~uint16_t(0x0080);
    if (mask & ZELDAInputR)      k &= ~uint16_t(0x0100);
    if (mask & ZELDAInputL)      k &= ~uint16_t(0x0200);
    return k;
}

// ---------------------------------------------------------------- session

struct Cmr2Session {
    std::atomic<bool> running{false};
    std::atomic<bool> paused{false};
    std::atomic<bool> server_done{false};
    std::atomic<int> server_rc{1};

    // Owned by the session; argv + RunOptions point into these, so they
    // must outlive the server thread (they do — they live until cmr2_stop
    // joins it).
    std::string rom_path;
    std::string save_path;
    std::string config_dir_storage;
    std::vector<std::string> args_storage;
    std::vector<char*> argv;
    gbarecomp::RunOptions opts{};
    gbarecomp::StackedThread server_thread;

    int sock = -1;
    std::string rx_buf;  // leftover bytes from the socket
    uint64_t frames_stepped = 0;
    uint64_t last_server_frame = 0;

    // Mono audio ring: cmr2_step() pushes, cmr2_render_audio() pops.
    std::mutex audio_mu;
    std::vector<int16_t> audio_ring = std::vector<int16_t>(kAudioRingSamples, 0);
    size_t audio_head = 0;  // write index
    size_t audio_tail = 0;  // read index
    size_t audio_count = 0;
    int16_t audio_last = 0;
    bool audio_rate_seen = false;
    uint32_t audio_rate = 0;
};

Cmr2Session g_cmr2_session;

// ---------------------------------------------------------------- TCP client

bool socket_send_all(int sock, const std::string& data) {
    size_t sent = 0;
    while (sent < data.size()) {
        const ssize_t n = ::send(sock, data.data() + sent, data.size() - sent, 0);
        if (n < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        if (n == 0) return false;
        sent += static_cast<size_t>(n);
    }
    return true;
}

// Read one '\n'-terminated line (replies are single JSON lines; the
// screenshot line is ~231 KB). False on EOF / error / timeout.
bool socket_read_line(Cmr2Session& s, std::string* line) {
    line->clear();
    for (;;) {
        const size_t nl = s.rx_buf.find('\n');
        if (nl != std::string::npos) {
            line->assign(s.rx_buf, 0, nl);
            s.rx_buf.erase(0, nl + 1);
            return true;
        }
        char chunk[65536];
        const ssize_t n = ::recv(s.sock, chunk, sizeof(chunk), 0);
        if (n < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        if (n == 0) return false;  // server closed
        s.rx_buf.append(chunk, static_cast<size_t>(n));
    }
}

// Send one JSON command, read its one-line reply. False on transport error.
bool tcp_cmd(Cmr2Session& s, const std::string& json, std::string* reply) {
    if (s.sock < 0) return false;
    if (!socket_send_all(s.sock, json + "\n")) return false;
    return socket_read_line(s, reply);
}

void close_socket(Cmr2Session& s) {
    if (s.sock >= 0) {
        ::close(s.sock);
        s.sock = -1;
    }
    s.rx_buf.clear();
}

// ---------------------------------------------------------------- audio ring

void audio_push(Cmr2Session& s, const int16_t* samples, size_t count) {
    std::lock_guard<std::mutex> lk(s.audio_mu);
    for (size_t i = 0; i < count; ++i) {
        if (s.audio_count == s.audio_ring.size()) {
            // Overrun (the render callback is behind): drop the oldest.
            s.audio_tail = (s.audio_tail + 1) % s.audio_ring.size();
            --s.audio_count;
        }
        s.audio_ring[s.audio_head] = samples[i];
        s.audio_head = (s.audio_head + 1) % s.audio_ring.size();
        ++s.audio_count;
        s.audio_last = samples[i];
    }
}

}  // namespace

// ---------------------------------------------------------------- validation

bool cmr2_validate_rom(const char* path, char* errbuf, size_t errbuf_size) {
    auto fail = [&](const char* msg) -> bool {
        if (errbuf && errbuf_size > 0)
            std::snprintf(errbuf, errbuf_size, "%s", msg);
        return false;
    };
    if (!path || !*path) return fail("No game file path given.");
    std::ifstream in(path, std::ios::binary);
    if (!in) return fail("Could not open the game file.");
    in.seekg(0, std::ios::end);
    const std::streamoff size = in.tellg();
    in.seekg(0, std::ios::beg);
    if (size != CMR2_ROM_SIZE) {
        char msg[256];
        std::snprintf(msg, sizeof(msg),
                      "Wrong file size: got %lld bytes, expected %d for "
                      "Colin McRae Rally 2.0 (USA).",
                      static_cast<long long>(size), CMR2_ROM_SIZE);
        return fail(msg);
    }
    // Stream the SHA-1 (the ROM is 4 MB; do not slurp it whole).
    // gba::sha1 hashes a buffer, so accumulate in 1 MiB chunks through
    // the incremental SHA-1 below — implemented here with the framework's
    // one-shot call per chunk would re-hash; instead hash the whole file
    // in one read: 4 MB is small enough to hold once for validation.
    std::vector<uint8_t> bytes(static_cast<size_t>(size));
    if (!in.read(reinterpret_cast<char*>(bytes.data()), size))
        return fail("Could not read the game file.");
    const gba::Sha1Digest digest = gba::sha1(bytes.data(), bytes.size());
    const std::string hex = digest.hex();
    if (hex != CMR2_EXPECTED_SHA1) {
        char msg[256];
        std::snprintf(msg, sizeof(msg),
                      "Wrong game file: SHA-1 %s, expected %s (Colin McRae Rally 2.0 "
                      "(USA)).",
                      hex.c_str(), CMR2_EXPECTED_SHA1);
        return fail(msg);
    }
    return true;
}

// ---------------------------------------------------------------- lifecycle

int cmr2_start(const char* rom_path, const char* save_path,
             const char* config_dir,
             char* errbuf, size_t errbuf_size) {
    auto fail = [&](const char* msg) -> int {
        if (errbuf && errbuf_size > 0)
            std::snprintf(errbuf, errbuf_size, "%s", msg);
        return 1;
    };
    Cmr2Session& s = g_cmr2_session;
    if (s.running.load()) return 0;  // second call is a no-op
    if (!rom_path || !*rom_path) return fail("No ROM path given.");
    if (!save_path || !*save_path) return fail("No save path given.");
    if (!config_dir || !*config_dir) return fail("No config dir given.");
    if (!cmr2_validate_rom(rom_path, errbuf, errbuf_size)) return 1;

    std::error_code ec;
    std::filesystem::create_directories(config_dir, ec);
    if (ec) return fail("Could not create the game data directory.");

    // Strict-static is the iOS gate: no interpreter, no JIT self-heal.
    // The self-heal recompiler cannot run on a device (no toolchain),
    // so pin it off too — a dispatch miss must abort loudly, never
    // silently bridge.
    ::setenv("GBARECOMP_STRICT_STATIC", "1", 1);
    ::setenv("GBARECOMP_SELFHEAL_RECOMPILE", "0", 1);

    s.rom_path = rom_path;
    s.save_path = save_path;
    s.config_dir_storage = config_dir;
    s.server_done.store(false);
    s.server_rc.store(1);
    s.frames_stepped = 0;
    s.last_server_frame = 0;
    s.audio_rate_seen = false;
    s.audio_rate = 0;
    {
        std::lock_guard<std::mutex> lk(s.audio_mu);
        s.audio_head = s.audio_tail = s.audio_count = 0;
        s.audio_last = 0;
    }

    // Built-in identity: the runtime falls back to these when no TOML
    // is found, and hash-verifies the ROM against them at boot.
    s.opts = gbarecomp::RunOptions{};
    s.opts.builtin_game_name = "Colin McRae Rally 2.0";
    s.opts.builtin_rom_sha1 = CMR2_EXPECTED_SHA1;
    s.opts.builtin_rom_crc32 = CMR2_ROM_CRC32;
    // Third program in the executable: select CMR2's prefixed native
    // program (Patch 6). run_game() installs this after ROM
    // verification and resets to the stock (GT Advance 2) program on
    // return; a missing/empty dispatch table fails the run loudly.
    s.opts.select_native_program = &cmr2_kNativeProgram;
    s.opts.config_dir = s.config_dir_storage.c_str();

    s.args_storage = {"cmr2", "--no-window", "--tcp",
                      std::to_string(kCmr2TcpPort), "--rom", s.rom_path,
                      "--save", s.save_path};
    s.argv.clear();
    for (auto& a : s.args_storage) s.argv.push_back(a.data());
    s.argv.push_back(nullptr);

    // The server thread runs run_game() (TCP server on this thread, game
    // core on the runtime's inner game thread). 16 MiB is ample for the
    // server loop; the guest's nesting lives on the inner thread, which
    // the framework sizes to the 256 MiB mobile reservation.
    const int argc = static_cast<int>(s.args_storage.size());
    s.server_thread = gbarecomp::StackedThread(
        [&]() {
            const int rc = gbarecomp::run_game(argc, s.argv.data(), s.opts);
            s.server_rc.store(rc);
            s.server_done.store(true);
        },
        16u * 1024u * 1024u);

    // The server binds during startup (after ROM load); poll for it, but
    // bail at once if the server thread already exited (bad ROM, bind
    // failure) instead of burning the whole retry budget.
    int sock = -1;
    for (int i = 0; i < kConnectRetries; ++i) {
        if (s.server_done.load()) break;
        sock = ::socket(AF_INET, SOCK_STREAM, 0);
        if (sock < 0) break;
        timeval tv{};
        tv.tv_sec = kSocketTimeoutSec;
        ::setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        ::setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
        sockaddr_in addr{};
        addr.sin_family = AF_INET;
        addr.sin_port = htons(kCmr2TcpPort);
        addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        if (::connect(sock, reinterpret_cast<sockaddr*>(&addr),
                      sizeof(addr)) == 0)
            break;
        ::close(sock);
        sock = -1;
        std::this_thread::sleep_for(std::chrono::milliseconds(100));
    }
    if (sock < 0) {
        if (s.server_thread.joinable()) s.server_thread.join();
        char msg[256];
        std::snprintf(msg, sizeof(msg),
                      "The game thread did not start (server exit code %d).",
                      s.server_rc.load());
        return fail(msg);
    }
    s.sock = sock;
    std::string reply;
    if (!tcp_cmd(s, "{\"cmd\":\"ping\"}", &reply) || !json_ok(reply)) {
        close_socket(s);
        if (s.server_thread.joinable()) s.server_thread.join();
        return fail("The game thread did not answer.");
    }
    s.running.store(true);
    s.paused.store(false);
    return 0;
}

int cmr2_step(uint32_t shared_mask, uint8_t* bgra, size_t pitch,
            char* errbuf, size_t errbuf_size) {
    Cmr2Session& s = g_cmr2_session;
    if (!s.running.load()) return 0;
    if (s.paused.load()) return 0;
    if (!bgra) return 0;
    auto fail = [&](const char* msg) -> int {
        std::fprintf(stderr, "cmr2_step: %s\n", msg);
        if (errbuf && errbuf_size > 0)
            std::snprintf(errbuf, errbuf_size, "%s", msg);
        s.running.store(false);
        return -1;
    };

    // One frame, with this tick's keys. NOTE: this must be
    // "run_frames", NOT "step": the TCP server's "step" handler
    // (tcp_debug_server.cpp) calls ctx.step() once and NEVER reads
    // the "keyinput" field, so keys sent with "step" are silently
    // dropped and the game reads KEYINPUT=0x03FF (nothing pressed)
    // forever — the game sits in attract mode and no menu navigation
    // ever happens (found 2026-12-02: the GT3 host test's save check
    // failed because the garage SAVE menu was never reached). The
    // "run_frames" handler writes KEYINPUT via set_keyinput first,
    // then steps N frames; with n=1 it is exactly one frame with
    // this tick's keys. Same reply shape (ok + frame).
    const uint16_t keyinput = shared_to_keyinput(shared_mask);
    std::string reply;
    {
        char cmd[96];
        std::snprintf(cmd, sizeof(cmd),
                      "{\"cmd\":\"run_frames\",\"n\":1,\"keyinput\":%u}",
                      static_cast<unsigned>(keyinput));
        if (!tcp_cmd(s, cmd, &reply) || !json_ok(reply)) {
            // DIAGNOSTIC (v0.1.10): the server stays alive after a failed
            // step ("Don't auto-quit"), so ask it what just happened
            // before giving up. Either query may itself fail if the
            // socket is truly dead -- that outcome is informative too.
            std::string status = "unreachable";
            std::string misses = "unreachable";
            std::string diag;
            if (tcp_cmd(s, "{\"cmd\":\"run_status\"}", &diag) && json_ok(diag))
                status = diag;
            if (tcp_cmd(s, "{\"cmd\":\"misses\"}", &diag) && json_ok(diag))
                misses = diag;
            if (status.size() > 300) status.resize(300);
            if (misses.size() > 400) misses.resize(400);
            char diag_msg[1100];
            std::snprintf(diag_msg, sizeof(diag_msg),
                          "Lost connection to the game thread (run_frames). "
                          "frames=%llu server_done=%d server_rc=%d "
                          "status=%s misses=%s",
                          (unsigned long long)s.frames_stepped,
                          s.server_done.load() ? 1 : 0,
                          s.server_rc.load(),
                          status.c_str(), misses.c_str());
            return fail(diag_msg);
        }
    }
    uint64_t server_frame = 0;
    if (json_u64(reply, "frame", &server_frame)) {
        if (server_frame < s.last_server_frame)
            std::fprintf(stderr, "cmr2_step: server frame went backwards (%llu < %llu)\n",
                         static_cast<unsigned long long>(server_frame),
                         static_cast<unsigned long long>(s.last_server_frame));
        s.last_server_frame = server_frame;
    }
    ++s.frames_stepped;

    // Framebuffer: RGB24 hex, top-down, 240x160.
    if (!tcp_cmd(s, "{\"cmd\":\"screenshot\"}", &reply) || !json_ok(reply))
        return fail("Lost connection to the game thread (screenshot).");
    uint64_t w = 0, h = 0;
    const char* data = nullptr;
    size_t data_len = 0;
    if (!json_u64(reply, "w", &w) || !json_u64(reply, "h", &h) ||
        !json_data_span(reply, &data, &data_len) || w != CMR2_FRAME_WIDTH ||
        h != CMR2_FRAME_HEIGHT)
        return fail("Bad screenshot reply from the game thread.");
    std::vector<uint8_t> rgb(CMR2_FRAME_WIDTH * CMR2_FRAME_HEIGHT * 3);
    if (!hex_decode(data, data_len, rgb.data(), rgb.size()))
        return fail("Bad screenshot pixels from the game thread.");
    for (int y = 0; y < CMR2_FRAME_HEIGHT; ++y) {
        uint8_t* row = bgra + static_cast<size_t>(y) * pitch;
        const uint8_t* src = rgb.data() + static_cast<size_t>(y) * CMR2_FRAME_WIDTH * 3;
        for (int x = 0; x < CMR2_FRAME_WIDTH; ++x) {
            row[x * 4 + 0] = src[x * 3 + 2];  // B
            row[x * 4 + 1] = src[x * 3 + 1];  // G
            row[x * 4 + 2] = src[x * 3 + 0];  // R
            row[x * 4 + 3] = 0xFF;            // A
        }
    }

    // Audio: mono int16 at the guest mixer rate. Pull every frame so
    // the mixer's ring never overruns (a pull covers ~1,098 samples at
    // 65,536 Hz; max=8192 leaves headroom for a stalled tick).
    if (!tcp_cmd(s, "{\"cmd\":\"audio_samples\",\"max\":8192}", &reply) ||
        !json_ok(reply))
        return fail("Lost connection to the game thread (audio).");
    uint64_t rate = 0, count = 0;
    if (!json_u64(reply, "rate", &rate) || !json_u64(reply, "count", &count) ||
        !json_data_span(reply, &data, &data_len))
        return fail("Bad audio reply from the game thread.");
    if (!s.audio_rate_seen) {
        s.audio_rate_seen = true;
        s.audio_rate = static_cast<uint32_t>(rate);
        std::fprintf(stderr, "cmr2: audio rate %llu Hz\n",
                     static_cast<unsigned long long>(rate));
    } else if (rate != s.audio_rate) {
        std::fprintf(stderr,
                     "cmr2: audio rate changed %u -> %llu Hz (rendering stays "
                     "at %d Hz; the ring's last-sample hold absorbs the "
                     "difference)\n",
                     s.audio_rate, static_cast<unsigned long long>(rate),
                     CMR2_AUDIO_SAMPLE_RATE);
        s.audio_rate = static_cast<uint32_t>(rate);
    }
    std::vector<uint8_t> pcm(static_cast<size_t>(count) * 2);
    if (count > 0 && !hex_decode(data, data_len, pcm.data(), pcm.size()))
        return fail("Bad audio samples from the game thread.");
    if (count > 0) {
        std::vector<int16_t> samples(static_cast<size_t>(count));
        for (size_t i = 0; i < static_cast<size_t>(count); ++i) {
            uint16_t u = static_cast<uint16_t>(pcm[2 * i] |
                                               (pcm[2 * i + 1] << 8));
            samples[i] = static_cast<int16_t>(u);
        }
        audio_push(s, samples.data(), samples.size());
    }
    return 1;
}

void cmr2_render_audio(int16_t* buffer, int frames, int channels) {
    Cmr2Session& s = g_cmr2_session;
    if (!buffer || frames <= 0 || channels <= 0) return;
    const size_t total = static_cast<size_t>(frames) * static_cast<size_t>(channels);
    if (!s.running.load() || s.paused.load()) {
        std::memset(buffer, 0, total * sizeof(int16_t));
        return;
    }
    std::lock_guard<std::mutex> lk(s.audio_mu);
    for (size_t i = 0; i < static_cast<size_t>(frames); ++i) {
        int16_t sample = s.audio_last;
        if (s.audio_count > 0) {
            sample = s.audio_ring[s.audio_tail];
            s.audio_tail = (s.audio_tail + 1) % s.audio_ring.size();
            --s.audio_count;
            s.audio_last = sample;
        }
        // Mono in, duplicated to every channel out.
        for (int c = 0; c < channels; ++c)
            buffer[i * static_cast<size_t>(channels) + static_cast<size_t>(c)] = sample;
    }
}

void cmr2_set_paused(bool paused) {
    g_cmr2_session.paused.store(paused);
}

void cmr2_save(void) {
    Cmr2Session& s = g_cmr2_session;
    if (!s.running.load()) return;
    // The TCP path flushes the battery save only on exit; this command
    // (vendored-framework addition) flushes it mid-session so
    // backgrounding is a real save point. Best-effort: cmr2_stop()
    // flushes again on the way out.
    std::string reply;
    if (!tcp_cmd(s, "{\"cmd\":\"flush_save\"}", &reply) || !json_ok(reply))
        std::fprintf(stderr, "cmr2_save: flush_save failed (%s)\n",
                     reply.empty() ? "no reply" : reply.c_str());
}

void cmr2_stop(void) {
    Cmr2Session& s = g_cmr2_session;
    if (!s.running.load() && !s.server_thread.joinable()) return;
    s.running.store(false);
    s.paused.store(false);
    // Quit flushes the battery save and ends run_game(); the server
    // answers, then closes. If the connection is already dead, closing
    // the socket ends the server the same way.
    std::string reply;
    if (s.sock >= 0)
        tcp_cmd(s, "{\"cmd\":\"quit\"}", &reply);
    close_socket(s);
    // Bounded join: a clean quit while parked always returns, but a
    // wedged game thread must never hang the UI — detach and leak it
    // (loudly) instead of blocking forever.
    const auto deadline =
        std::chrono::steady_clock::now() + std::chrono::milliseconds(kStopJoinTimeoutMs);
    while (!s.server_done.load() &&
           std::chrono::steady_clock::now() < deadline)
        std::this_thread::sleep_for(std::chrono::milliseconds(50));
    if (s.server_thread.joinable()) {
        if (s.server_done.load())
            s.server_thread.join();
        else {
            std::fprintf(stderr,
                         "cmr2_stop: game thread did not exit in %d ms; detaching\n",
                         kStopJoinTimeoutMs);
            s.server_thread.detach();
        }
    }
    {
        std::lock_guard<std::mutex> lk(s.audio_mu);
        s.audio_head = s.audio_tail = s.audio_count = 0;
        s.audio_last = 0;
    }
    s.frames_stepped = 0;
}

bool cmr2_is_running(void) {
    return g_cmr2_session.running.load();
}
