# Patches — A Link to the Past (zelda3 @ 45a149d8)

No upstream file is modified in place. Instead, upstream `src/main.c`
is **not compiled** and its responsibilities are re-implemented in
`zelda3/src/zelda_alttp_host.c` for the unified launcher:

| Upstream `main.c` piece | Host-glue treatment |
|---|---|
| `int main()` + `#undef main` (SDL renames `main` to `SDL_main` on iOS) | Dropped. The launcher's `main.m` (UIKit) is the app's only entry point; the engine is entered through `zelda_alttp_start()`. |
| SDL window + SDL renderer + `SDL_CreateTexture` streaming | Dropped. The host presents the PPU buffer directly through a Metal texture (256×224 ARGB8888 → BGRA8Unorm). |
| Blocking `while (running)` loop + `SDL_PollEvent` | Replaced by `zelda_alttp_step(input_bits, pixels, pitch)`, called once per frame by the launcher's CADisplayLink. `ZeldaRunFrame` / `ZeldaDrawPpuFrame` are SDL-free upstream functions. |
| Keyboard / gamepad input into `g_input1_state` | Dropped. The touch overlay writes the input bitmask directly (same bit layout, see `zelda_alttp_host.h`). |
| SDL audio callback + `SDL_Init(SDL_INIT_VIDEO \| SDL_INIT_AUDIO \| SDL_INIT_GAMECONTROLLER)` | Dropped (v0.1.2). The audio-only SDL path played silent on device: SDL's iOS driver opens its device paused and only upstream's main loop unpauses it, which this host does not have. The launcher drives `ZeldaRenderAudio` from an AVAudioEngine source node instead (`zelda_alttp_render_audio`); SDL never touches audio, video, or the app delegate. |
| `LoadAssets()` + `g_asset_ptrs` / `g_asset_sizes` + `FindInAssetArray()` + `Die()` + `ZeldaApuLock()` / `ZeldaApuUnlock()` | Copied into the host glue (same behaviour). The `.bps` fallback in `LoadAssets` is dropped — there is no ROM on the device. |
| `SwitchDirectory()` (walk up looking for `zelda3.ini`) | Dropped. The launcher `chdir`s to `Documents/alttp/` before start. |
| `LoadLinkGraphics()` (custom ZSPR sprites) | Dropped. The shipped `zelda3.ini` leaves `LinkGraphics` unset, so upstream would no-op. |
| Save states / replays / cheats / turbo / window scaling | Dropped (desktop-only features, no iOS UI). In-game saves (SRAM) work as upstream; the launcher also calls `zelda_alttp_save_sram()` on quit and on backgrounding. |
| `ZeldaReset(true)` on `Ctrl+R` | Kept as `zelda_alttp_reset()` — the relaunch path for a parked engine (see below). |

## Lifecycle (phase-0 spike 0e verdict)

Upstream has no teardown: `ZeldaInitialize()` allocates the DMA/PPU/
SPC state with no matching shutdown, and re-running it would leak.
So the engine is started **once per process** and **parked** on quit
to the picker (`zelda_alttp_stop()`: SRAM saved, audio paused). A
relaunch is `zelda_alttp_reset()` (back to the title screen, SRAM
kept) + unpausing. A fresh process launch starts clean. RAM does not
grow across park/relaunch cycles because nothing is re-allocated.
