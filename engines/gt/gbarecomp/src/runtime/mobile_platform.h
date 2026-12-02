// mobile_platform.h — process setup shared by gbarecomp mobile (Android) games.
//
// The Android shell (platform/android) installs the game's payload into the
// app's private files directory and starts SDL's native main with no
// arguments. mobile_prepare_process() turns that into the same relative
// layout the desktop runtime uses, so games need no Android path plumbing:
//
//   * chdir() to the internal storage root,
//   * redirect stdout/stderr to android-runtime.log there (logcat does not
//     reliably carry native stdio),
//   * append the staged per-game TOML and --no-launcher to the arguments,
//   * default GBARECOMP_SELFHEAL_RECOMPILE=0: a device has no toolchain, so
//     dispatch misses are bridged by the interpreter LOUDLY, logged to the
//     miss list/coverage report in the files directory, and fed back offline.
//     The statically recompiled code remains the execution path.
//
// On every other platform it does nothing and returns false.

#pragma once

#include <cstddef>
#include <functional>
#include <string>
#include <thread>
#include <vector>

#if defined(__APPLE__)
#include <pthread.h>
#endif

namespace gbarecomp {

struct MobileProcessOptions {
    const char* game_config = nullptr;   // e.g. "variants/emerald/game.toml"
    const char* program_name = nullptr;  // argv[0] stand-in, e.g. "./EmeraldRecomp"
    const char* log_file = "android-runtime.log";
};

bool mobile_prepare_process(std::vector<std::string>& args,
                            const MobileProcessOptions& options);

// Run `entry(argc, argv)` on a thread with a `stack_bytes` stack and return
// its result. Recompiled guest code maps guest calls (and some tail-call
// loops) onto the host call stack, so game executables reserve a large stack
// (desktop links 256 MiB). SDL's Android main thread is a default Java thread
// (~1 MiB) — far too small — so mobile entry points run the game on a native
// thread sized like the desktop reservation. Elsewhere this calls directly.
constexpr std::size_t kMobileGameStackBytes = 256u * 1024u * 1024u;
int mobile_run_with_stack(int (*entry)(int, char**), int argc, char** argv,
                          std::size_t stack_bytes = kMobileGameStackBytes);

// A thread with an explicit stack size, for threads that run recompiled
// guest code. Apple platforms give secondary threads a 512 KiB default
// stack — far below what guest call nesting needs (the desktop reserves
// 256 MiB; the TCP game thread is the thread the guest runs on) — so on
// Apple the thread is created with pthread_attr_setstacksize. Elsewhere
// this is a plain std::thread (the platform default stack is already
// large there). Same contract as std::thread: joinable until joined,
// and destroying it while joinable terminates.
class StackedThread {
public:
    StackedThread() = default;
    StackedThread(std::function<void()> fn, std::size_t stack_bytes);
    ~StackedThread();
    StackedThread(const StackedThread&) = delete;
    StackedThread& operator=(const StackedThread&) = delete;
    StackedThread(StackedThread&& other) noexcept;
    StackedThread& operator=(StackedThread&& other) noexcept;
    bool joinable() const;
    void join();
    // Release ownership without waiting, as std::thread::detach: for
    // the bounded-join in a host stop path, where a wedged game thread
    // must never hang the UI. After detach the thread is no longer
    // joinable and the destructor does not terminate.
    void detach();
private:
#if defined(__APPLE__)
    pthread_t thread_{};
    bool started_ = false;
    bool joined_ = false;
    bool detached_ = false;
#else
    std::thread thread_;
#endif
};

// Host-stack budget guard for a finite stack: the mobile game thread or the
// desktop TCP game thread. Recompiled guest branches (and some loop back-edges)
// map onto host C calls; a spin that outlives its expected wake — e.g. a
// busy-wait split across two generated functions — can nest host frames
// without bound. The runtime probes this at instruction boundaries and unwinds
// through the standard yield path before the thread stack is exhausted. False
// when no budget is armed (threads with generous stacks, or the desktop main
// path) or the probe is still above the limit.
bool mobile_stack_over_budget(const void* probe);

// Critical tier of the same guard: true when the probe is within the last
// ~0.5 MiB of the stack, where even a live IRQ handler cannot complete; the
// runtime may unwind in that state despite g_irq_nest_depth > 0.
bool host_stack_critically_low(const void* probe);

// Arm the guard for the calling thread from its real pthread stack bounds
// (Linux). No-op on unsupported platforms.
void host_stack_guard_arm_current(std::size_t reserve_bytes);

// Keep unsupported hosts' instruction-boundary path a compile-time no-op.
// Their arming operation cannot establish bounds; an out-of-line probe would
// still pay the thread-local lookup (emulated TLS on MinGW) on every branch.
constexpr bool host_stack_guard_supported() {
#if defined(__linux__) || defined(__APPLE__)
    return true;
#else
    return false;
#endif
}

// True when built for a mobile platform (compile-time).
constexpr bool mobile_platform() {
#if defined(__ANDROID__)
    return true;
#else
    return false;
#endif
}

}  // namespace gbarecomp
