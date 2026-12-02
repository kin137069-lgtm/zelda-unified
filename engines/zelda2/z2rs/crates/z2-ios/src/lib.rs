// Zelda Unified — Zelda II (z2rs) iOS host glue.
//
// This crate drives the z2rs core crates from the unified launcher
// (UIKit) through the small C API in engines/zelda2/host/zelda2_host.h.
// It mirrors the glue upstream's own frontends already implement:
//   * `crates/z2-web/src/lib.rs` — drives the game without winit, using
//     exactly these core crates (z2-core, z2-apu, z2-assets, z2-ppu).
//   * `crates/z2-native/src/app.rs` — `emu_from_trusted_body_with`
//     (trap wiring order), `drain_audio_frame`, `blit_indexed_to_rgba`,
//     `save_sram_named` / `load_sram_named`, and the `AudioPacer` /
//     `pace_steps` frame pacing.
//
// What is deliberately NOT carried over:
//   * z2-native itself (winit, pixels/wgpu, cpal, egui, gilrs — gilrs
//     has no iOS backend; all of it exists to run the desktop windowed
//     loop the iOS host never calls). The ~150 lines of glue it provides
//     are re-implemented here, the way z2-web already does.
//   * z2-net, z2-rando, z2-render (widescreen/HD), z2-verify (test/oracle
//     only), z2-enh-ui, z2-launcher, z2-web, co-op, enhancements, save
//     states, the egui overlay, Discord. All features off (vanilla).
//
// Framing model (host-driven, same as ALTTP): the launcher steps the
// engine on a CADisplayLink and presents the CPU framebuffer through one
// shared Metal view. There is no SDL and no winit in the iOS path at all.
//
// Lifecycle (mirrors ALTTP, see zelda_alttp_host.h): start() once per
// process. Quitting to the picker parks the engine (stop(): SRAM saved,
// audio paused) — it stays resident, because a full teardown + rebuild
// is unnecessary work. Relaunching a parked engine is reset() (back to
// the title screen, SRAM kept) + set_paused(false). A fresh process
// launch starts clean. RAM does not grow across park/relaunch cycles.
//
// Audio: the APU renders mono i16 PCM at 44,100 Hz (~735 samples per
// frame) into a shared FIFO; the launcher's AVAudioEngine source node
// drains it (mono duplicated to stereo), exactly like ALTTP's
// zelda_alttp_render_audio. The audio thread touches only the FIFO
// mutex, never the Game/Apu state. Audio failure never blocks launch.
//
// Frame pacing: the game runs at 60.0988 Hz, the display at 60 Hz.
// Unstepped, the audio FIFO grows ~72 samples/second. The pacer below
// ports upstream's AudioPacer + pace_steps verbatim in behaviour
// (wall-clock accumulation, 0..=5 steps per tick, FIFO-depth nudge
// rate-limited to once per second).
//
// Panic boundary: a Rust panic unwinding across the FFI boundary into
// ObjC is undefined behaviour, so EVERY extern "C" export wraps its
// body in catch_unwind and returns an error code / false / silence on
// panic, never propagates.
//
// Upstream: troyedwardsjr/z2rs, v0.6.0, commit 4c5e344 (2026-10-22),
// MIT. See engines/zelda2/README.md and docs/LICENSES.md.

use std::ffi::CStr;
use std::os::raw::{c_char, c_int};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};
use std::time::Instant;

use z2_apu::{Apu, PcmFifo, PrgSource};
use z2_assets::rom::{strip_ines_header, verify_body};
use z2_core::game::Game;
use z2_core::{
    bank7_traps, boot_traps, enemy_traps, palace_traps, player_traps, sideview_traps,
    title_traps, town_traps,
};
use z2_ppu::palette::indexed_to_rgba;

// ---------------------------------------------------------------- constants

const SAMPLE_RATE: u32 = 44_100;
const FRAME_W: usize = 256;
const FRAME_H: usize = 240;
/// Nominal PCM samples per video frame at 44,100 Hz (44,100 / 60.0988).
/// Test-only: the pacer computes it from SAMPLE_RATE.
#[cfg(test)]
const NOMINAL_FRAME_SAMPLES: usize = 735;
/// The game clock (upstream `NTSC_HZ` in z2-native/src/app.rs).
const NTSC_HZ: f64 = 60.0988;
const FRAME_DT: f64 = 1.0 / NTSC_HZ;
/// Upstream `MAX_STEPS_PER_TICK` (AudioPacer cap).
const MAX_STEPS_PER_TICK: usize = 5;
/// Upstream `PACE_LOW_FRAMES` (~33 ms) / `PACE_HIGH_FRAMES` (~100 ms),
/// in nominal audio frames.
const PACE_LOW_FRAMES: usize = 2;
const PACE_HIGH_FRAMES: usize = 6;
/// Upstream `PACE_NUDGE_INTERVAL_SECS`: at most one FIFO-depth nudge
/// per second of wall time, so the audio ring can never set the game
/// speed (the old loop applied it every tick and ran 2-4x fast).
const PACE_NUDGE_INTERVAL_SECS: f64 = 1.0;
/// Safety cap on the audio FIFO (1 s). Only reachable when the audio
/// engine is not draining (failed start): without it the FIFO would
/// grow ~44,100 samples/second for as long as the game runs silent.
const FIFO_CAP_SAMPLES: usize = SAMPLE_RATE as usize;
/// Autosave cadence (~10 s of play), upstream `app.rs` behaviour.
const AUTOSAVE_FRAMES: u64 = 600;
const ROM_FILE: &str = "zelda2.nes";
const SRAM_FILE: &str = "sram.sav";
const SRAM_LEN: usize = 0x2000; // 8,192 bytes, raw WRAM copy

// ---------------------------------------------------------------- state

struct Emu {
    game: Game,
    apu: SendApu,
    paused: bool,
    frames: u64,
    data_dir: PathBuf,
    pace_acc: f64,
    pace_last: Instant,
    pace_cooldown: f64,
}

/// `Apu` with a soundness-justified `Send` impl. Upstream's `Apu`
/// holds `Box<dyn DmcSource>` without a `Send` bound, so it is not
/// `Send` — but the only source this crate ever installs is
/// `PrgSource` (a `Vec<u8>`, which is `Send`), the wrapper's
/// constructor is private to this crate so no other source can get
/// in, and every access is serialized by the `STATE` mutex and
/// confined to the main thread (the audio thread touches only the
/// FIFO). The wrapper exists only to satisfy the static's `Sync`
/// requirement; it changes no behaviour.
struct SendApu(Apu);

// SAFETY: see the comment on `SendApu` above.
unsafe impl Send for SendApu {}

impl std::ops::Deref for SendApu {
    type Target = Apu;
    fn deref(&self) -> &Apu {
        &self.0
    }
}

impl std::ops::DerefMut for SendApu {
    fn deref_mut(&mut self) -> &mut Apu {
        &mut self.0
    }
}

static STATE: OnceLock<Mutex<Option<Emu>>> = OnceLock::new();
static FIFO: OnceLock<Mutex<PcmFifo>> = OnceLock::new();

fn state() -> &'static Mutex<Option<Emu>> {
    STATE.get_or_init(|| Mutex::new(None))
}

fn fifo() -> &'static Mutex<PcmFifo> {
    FIFO.get_or_init(|| Mutex::new(PcmFifo::new()))
}

// ------------------------------------------------------------ pacing (port)
//
// Upstream `AudioPacer::advance` + `pace_steps` (z2-native/src/app.rs),
// ported verbatim in behaviour: wall-clock accumulation yields the base
// step count, then the FIFO-depth nudge adds or holds back one frame,
// rate-limited to once per second.

fn base_steps(emu: &mut Emu) -> usize {
    let now = Instant::now();
    let dt = now.duration_since(emu.pace_last).as_secs_f64().clamp(0.0, 0.1);
    emu.pace_last = now;
    emu.pace_cooldown = (emu.pace_cooldown - dt).max(0.0);
    emu.pace_acc += dt;
    let mut steps = 0usize;
    while emu.pace_acc >= FRAME_DT && steps < MAX_STEPS_PER_TICK {
        emu.pace_acc -= FRAME_DT;
        steps += 1;
    }
    if emu.pace_acc >= FRAME_DT {
        // Spiral-of-death guard: drop backlog beyond the cap.
        emu.pace_acc = 0.0;
    }
    steps
}

fn pace_steps(steps: usize, depth_samples: usize) -> usize {
    let frame = (SAMPLE_RATE as usize / 60).max(1);
    if depth_samples < PACE_LOW_FRAMES * frame {
        steps + 1
    } else if depth_samples > PACE_HIGH_FRAMES * frame {
        steps.saturating_sub(1)
    } else {
        steps
    }
}

fn paced_steps(emu: &mut Emu, depth_samples: usize) -> usize {
    let steps = base_steps(emu);
    if emu.pace_cooldown > 0.0 {
        return steps;
    }
    let nudged = pace_steps(steps, depth_samples);
    if nudged != steps {
        emu.pace_cooldown = PACE_NUDGE_INTERVAL_SECS;
    }
    nudged
}

// ---------------------------------------------------------------- helpers

fn err_into(errbuf: *mut c_char, errbuf_size: usize, msg: &str) {
    if errbuf.is_null() || errbuf_size == 0 {
        return;
    }
    let bytes = msg.as_bytes();
    let n = bytes.len().min(errbuf_size - 1);
    unsafe {
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), errbuf as *mut u8, n);
        *errbuf.add(n) = 0;
    }
}

fn cstr_to_string(ptr: *const c_char) -> Option<String> {
    if ptr.is_null() {
        return None;
    }
    unsafe { CStr::from_ptr(ptr).to_str().ok().map(|s| s.to_string()) }
}

/// Build the canonical iNES image for the verified 256 KiB body:
/// `NES\x1A`, 8x16 KiB PRG units, 16x8 KiB CHR units, mapper 1 (flags6
/// 0x10) + body. Built inline (upstream's `z2_rando::rom::ines_header`
/// is the same 3 lines — pulling in z2-rando for it would drag the
/// randomizer into the iOS build).
fn canonical_ines(body: &[u8]) -> Vec<u8> {
    let mut ines = Vec::with_capacity(16 + body.len());
    ines.extend_from_slice(b"NES\x1A");
    ines.extend_from_slice(&[8, 16, 0x10]);
    ines.resize(16, 0);
    ines.extend_from_slice(body);
    ines
}

fn save_sram_locked(emu: &Emu) {
    if emu.game.exec_errors != 0 {
        // Upstream app.rs guard: a faulted frame must not persist a
        // corrupt save.
        return;
    }
    let path = emu.data_dir.join(SRAM_FILE);
    if std::fs::create_dir_all(&emu.data_dir).is_err() {
        return;
    }
    let _ = std::fs::write(&path, emu.game.wram());
}

fn load_sram(game: &mut Game, data_dir: &Path) {
    let path = data_dir.join(SRAM_FILE);
    let Ok(bytes) = std::fs::read(&path) else {
        return; // Missing file = first run, not an error.
    };
    if bytes.len() != SRAM_LEN {
        // Deviation from upstream (which errors here): a truncated file
        // must never brick the game start — ignore it and start with
        // empty WRAM instead. The file is only ever written by us at
        // exactly 8,192 bytes, so this only fires on a half-written
        // save from a crash mid-write.
        eprintln!("z2-ios: ignoring {} ({} bytes, want {})", path.display(), bytes.len(), SRAM_LEN);
        return;
    }
    game.wram.copy_from_slice(&bytes);
}

/// One stepped frame's audio tail (upstream `drain_audio_frame`): the
/// game's sound engine sank its $4000-$4017 writes into the null-APU
/// facade this frame; replay them into the synth, render one frame of
/// mono PCM, and push it into the shared FIFO.
fn audio_after_step(emu: &mut Emu) {
    for (addr, val) in emu.game.apu.drain_log() {
        emu.apu.write_reg(addr, val);
    }
    // Apu::audio appends, never clears — fresh buffer every frame.
    let mut out = Vec::new();
    emu.apu.audio(&mut out);
    if out.is_empty() {
        return;
    }
    let mut f = fifo().lock().unwrap_or_else(|e| e.into_inner());
    f.push_frame(&out);
    // Safety cap (see FIFO_CAP_SAMPLES): drop the oldest samples
    // rather than letting the FIFO grow unbounded when nothing drains.
    if f.depth() > FIFO_CAP_SAMPLES {
        let drop = f.depth() - FIFO_CAP_SAMPLES;
        let mut scratch = Vec::new();
        f.consume(drop, &mut scratch);
    }
}

/// Blit the indexed framebuffer to RGBA. `indexed_to_rgba` returns
/// [R, G, B, A]; the host's Metal texture is BGRA8Unorm, so R and B
/// are swapped here (same byte order ALTTP's ARGB8888 framebuffer has
/// on little-endian arm64).
fn blit_frame(emu: &Emu, rgba: *mut u8, pitch: usize) {
    if rgba.is_null() || pitch < FRAME_W * 4 {
        return;
    }
    let indexed = emu.game.frame_indexed();
    unsafe {
        for y in 0..FRAME_H {
            let row = rgba.add(y * pitch);
            for x in 0..FRAME_W {
                let [r, g, b, a] = indexed_to_rgba(indexed[y * FRAME_W + x]);
                let px = row.add(x * 4);
                *px = b;
                *px.add(1) = g;
                *px.add(2) = r;
                *px.add(3) = a;
            }
        }
    }
}

// ------------------------------------------------------------- C API (FFI)
//
// Every export wraps its body in catch_unwind: a panic crossing into
// ObjC is undefined behaviour. On panic the export returns its error
// value (false / non-zero / silence) and the engine stays as it was.

#[no_mangle]
pub extern "C" fn zelda2_validate_rom(path: *const c_char) -> bool {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(path) = cstr_to_string(path) else {
            return false;
        };
        let Ok(bytes) = std::fs::read(&path) else {
            return false;
        };
        verify_body(strip_ines_header(&bytes)).is_ok()
    }))
    .unwrap_or(false)
}

#[no_mangle]
pub extern "C" fn zelda2_start(
    data_dir: *const c_char,
    errbuf: *mut c_char,
    errbuf_size: usize,
) -> c_int {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(dir) = cstr_to_string(data_dir) else {
            err_into(errbuf, errbuf_size, "No game folder given.");
            return 1;
        };
        let data_dir = PathBuf::from(dir);
        {
            let guard = state().lock().unwrap_or_else(|e| e.into_inner());
            if guard.is_some() {
                err_into(errbuf, errbuf_size, "Zelda II is already running.");
                return 1;
            }
        }
        let rom_path = data_dir.join(ROM_FILE);
        let bytes = match std::fs::read(&rom_path) {
            Ok(b) => b,
            Err(_) => {
                err_into(
                    errbuf,
                    errbuf_size,
                    "Zelda II (USA) ROM not found. Import your .nes file from the library first.",
                );
                return 1;
            }
        };
        let body = strip_ines_header(&bytes);
        if let Err(e) = verify_body(body) {
            err_into(
                errbuf,
                errbuf_size,
                &format!("That file is not the Zelda II (USA) ROM: {e}"),
            );
            return 1;
        }
        let ines = canonical_ines(body);
        let mut game = match Game::from_ines(&ines) {
            Ok(g) => g,
            Err(e) => {
                err_into(errbuf, errbuf_size, &format!("Could not load the ROM: {e}"));
                return 1;
            }
        };
        // Trap wiring BEFORE reset (native order: every CPU entry point,
        // including the first boot frame, sees the ported routines).
        bank7_traps::register_bank7_traps(&mut game);
        sideview_traps::register_sideview_traps(&mut game);
        sideview_traps::register_overworld_traps(&mut game);
        player_traps::register_player_traps(&mut game);
        enemy_traps::register_enemy_traps(&mut game);
        town_traps::register_town_traps(&mut game);
        palace_traps::register_palace_traps(&mut game);
        title_traps::register_title_traps(&mut game);
        boot_traps::register_boot_traps(&mut game);
        game.reset();
        let mut apu = Apu::new(SAMPLE_RATE);
        // DMC sample bytes come from the cartridge PRG just parsed.
        apu.install_dmc_source(Box::new(PrgSource::new(game.prg.clone())));
        load_sram(&mut game, &data_dir);
        fifo().lock().unwrap_or_else(|e| e.into_inner()).clear();
        let emu = Emu {
            game,
            apu: SendApu(apu),
            paused: false,
            frames: 0,
            data_dir,
            pace_acc: 0.0,
            pace_last: Instant::now(),
            pace_cooldown: 0.0,
        };
        *state().lock().unwrap_or_else(|e| e.into_inner()) = Some(emu);
        0
    }))
    .unwrap_or(1)
}

#[no_mangle]
pub extern "C" fn zelda2_step(pad_byte: u8, rgba: *mut u8, pitch: usize) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        let mut guard = state().lock().unwrap_or_else(|e| e.into_inner());
        let Some(emu) = guard.as_mut() else {
            return;
        };
        if emu.paused {
            // Frozen: present the last frame, step nothing.
            blit_frame(emu, rgba, pitch);
            return;
        }
        let depth = fifo().lock().unwrap_or_else(|e| e.into_inner()).depth();
        let steps = paced_steps(emu, depth).min(MAX_STEPS_PER_TICK);
        for _ in 0..steps {
            emu.game.step(pad_byte);
            emu.frames += 1;
            audio_after_step(emu);
            if emu.frames % AUTOSAVE_FRAMES == 0 {
                save_sram_locked(emu);
            }
        }
        blit_frame(emu, rgba, pitch);
    }));
}

#[no_mangle]
pub extern "C" fn zelda2_render_audio(buffer: *mut i16, frames: c_int, channels: c_int) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if buffer.is_null() || frames <= 0 || channels <= 0 {
            return;
        }
        let frames = frames as usize;
        let channels = channels as usize;
        let running = {
            let guard = state().lock().unwrap_or_else(|e| e.into_inner());
            matches!(guard.as_ref(), Some(emu) if !emu.paused)
        };
        unsafe {
            if !running {
                // Not started or paused: silence, without consuming
                // (so audio resumes cleanly on unpause).
                for i in 0..frames * channels {
                    *buffer.add(i) = 0;
                }
                return;
            }
            let mut mono = Vec::with_capacity(frames);
            fifo()
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .consume(frames, &mut mono);
            // Mono duplicated to every channel (upstream's
            // `effective_channels` behaviour); PcmFifo pads with the
            // last sample on underrun, never zeros — zero-padding
            // clicks.
            for f in 0..frames {
                let s = mono[f];
                for c in 0..channels {
                    *buffer.add(f * channels + c) = s;
                }
            }
        }
    }));
}

#[no_mangle]
pub extern "C" fn zelda2_set_paused(paused: bool) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        let mut guard = state().lock().unwrap_or_else(|e| e.into_inner());
        if let Some(emu) = guard.as_mut() {
            emu.paused = paused;
            if !paused {
                // Discard the wall-clock debt accrued while paused, or
                // the pacer would burst-step to catch up.
                emu.pace_acc = 0.0;
                emu.pace_last = Instant::now();
                emu.pace_cooldown = 0.0;
            }
        }
    }));
}

#[no_mangle]
pub extern "C" fn zelda2_save_sram() {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        let guard = state().lock().unwrap_or_else(|e| e.into_inner());
        if let Some(emu) = guard.as_ref() {
            save_sram_locked(emu);
        }
    }));
}

#[no_mangle]
pub extern "C" fn zelda2_reset() {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        let mut guard = state().lock().unwrap_or_else(|e| e.into_inner());
        if let Some(emu) = guard.as_mut() {
            emu.game.reset();
            emu.frames = 0;
            emu.pace_acc = 0.0;
            emu.pace_last = Instant::now();
            emu.pace_cooldown = 0.0;
            fifo().lock().unwrap_or_else(|e| e.into_inner()).clear();
        }
    }));
}

#[no_mangle]
pub extern "C" fn zelda2_stop() {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        let mut guard = state().lock().unwrap_or_else(|e| e.into_inner());
        if let Some(emu) = guard.as_mut() {
            save_sram_locked(emu);
            emu.paused = true;
        }
    }));
}

#[no_mangle]
pub extern "C" fn zelda2_is_running() -> bool {
    catch_unwind(AssertUnwindSafe(|| {
        state()
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .is_some()
    }))
    .unwrap_or(false)
}

// ---------------------------------------------------------------- tests
//
// The pacer is pure logic — ported from upstream with its tests
// (upstream `pace_steps_nudges_toward_the_water_marks`, app.rs:5761).

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pacer_adds_a_frame_when_the_fifo_runs_dry() {
        assert_eq!(pace_steps(1, 0), 2);
        assert_eq!(pace_steps(1, PACE_LOW_FRAMES * NOMINAL_FRAME_SAMPLES - 1), 2);
    }

    #[test]
    fn pacer_holds_a_frame_back_when_the_fifo_runs_deep() {
        assert_eq!(pace_steps(1, PACE_HIGH_FRAMES * NOMINAL_FRAME_SAMPLES + 1), 0);
        assert_eq!(pace_steps(2, 10_000), 1);
    }

    #[test]
    fn pacer_leaves_the_count_alone_between_the_marks() {
        let mid = (PACE_LOW_FRAMES + PACE_HIGH_FRAMES) / 2 * NOMINAL_FRAME_SAMPLES;
        assert_eq!(pace_steps(1, mid), 1);
    }

    #[test]
    fn pacer_never_goes_negative() {
        assert_eq!(pace_steps(0, 10_000), 0);
    }

    #[test]
    fn validate_rejects_garbage() {
        // A file that is not a ROM at all.
        let dir = std::env::temp_dir().join("z2_ios_test_garbage");
        let _ = std::fs::create_dir_all(&dir);
        let path = dir.join("zelda2.nes");
        std::fs::write(&path, b"this is not a ROM").unwrap();
        assert!(!zelda2_validate_rom(
            std::ffi::CString::new(path.to_string_lossy().as_bytes())
                .unwrap()
                .as_ptr()
        ));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn validate_rejects_wrong_length() {
        // Right magic, wrong body: a 262,144-byte zero body has the
        // wrong CRC/SHA1, so the gate must refuse it.
        let dir = std::env::temp_dir().join("z2_ios_test_zeros");
        let _ = std::fs::create_dir_all(&dir);
        let path = dir.join("zelda2.nes");
        std::fs::write(&path, vec![0u8; 262_144]).unwrap();
        assert!(!zelda2_validate_rom(
            std::ffi::CString::new(path.to_string_lossy().as_bytes())
                .unwrap()
                .as_ptr()
        ));
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// The full step/audio/blit path with a synthetic no-cartridge
    /// `Game::new()` — no ROM exists on this machine and none may be
    /// fetched, so this is the host test the plan calls for. It proves
    /// the glue steps frames, drains audio into the FIFO and blits a
    /// frame without panicking or hanging; it proves nothing about the
    /// game itself (zeroed PRG: the CPU faults on BRK, the frame stays
    /// black). The real playthrough test needs his USA ROM on device.
    #[test]
    fn synthetic_game_steps_audio_and_blits() {
        let game = Game::new();
        let apu = Apu::new(SAMPLE_RATE);
        let mut emu = Emu {
            game,
            apu: SendApu(apu),
            paused: false,
            frames: 0,
            data_dir: PathBuf::from("/tmp"),
            pace_acc: 0.0,
            pace_last: Instant::now(),
            pace_cooldown: 0.0,
        };
        // Direct path (bypasses the wall-clock pacer, which is unit
        // tested above): 120 frames, input 0.
        let mut rgba = vec![0u8; FRAME_W * FRAME_H * 4];
        for _ in 0..120 {
            emu.game.step(0);
            emu.frames += 1;
            audio_after_step(&mut emu);
        }
        blit_frame(&emu, rgba.as_mut_ptr(), FRAME_W * 4);
        assert_eq!(emu.frames, 120);
        assert_eq!(rgba.len(), FRAME_W * FRAME_H * 4);
        // Audio flowed: 120 frames x ~735 samples = ~88,200 pushed,
        // trimmed by the 1 s safety cap to exactly FIFO_CAP_SAMPLES
        // (the cap exists for when nothing drains the FIFO).
        let depth = fifo().lock().unwrap_or_else(|e| e.into_inner()).depth();
        assert_eq!(depth, FIFO_CAP_SAMPLES, "FIFO depth after 120 frames: {depth}");
        // The FIFO drains through the C audio entry point: exactly one
        // frame of samples leaves it per render call (the APU renders
        // silence for a zeroed game, so the samples are zeros — the
        // assertion is about flow, not content).
        let before = fifo().lock().unwrap_or_else(|e| e.into_inner()).depth();
        let mut buf = vec![0i16; NOMINAL_FRAME_SAMPLES * 2];
        {
            // Install the emu so render_audio sees a running engine.
            *state().lock().unwrap_or_else(|e| e.into_inner()) = Some(emu);
        }
        zelda2_render_audio(buf.as_mut_ptr(), NOMINAL_FRAME_SAMPLES as c_int, 2);
        let after = fifo().lock().unwrap_or_else(|e| e.into_inner()).depth();
        assert_eq!(before - after, NOMINAL_FRAME_SAMPLES);
        assert!(buf.iter().all(|&s| s == 0), "zeroed game renders silence");
        *state().lock().unwrap_or_else(|e| e.into_inner()) = None;
        fifo().lock().unwrap_or_else(|e| e.into_inner()).clear();
    }

    /// The C API's start failure paths: missing folder and invalid ROM
    /// both fail cleanly with a message, and the engine stays stopped.
    #[test]
    fn start_fails_cleanly_without_a_rom() {
        let mut errbuf = [0 as c_char; 256];
        let dir = std::env::temp_dir().join("z2_ios_test_norom");
        let _ = std::fs::create_dir_all(&dir);
        let cdir = std::ffi::CString::new(dir.to_string_lossy().as_bytes()).unwrap();
        assert_ne!(zelda2_start(cdir.as_ptr(), errbuf.as_mut_ptr(), errbuf.len()), 0);
        assert!(!zelda2_is_running());
        // Invalid ROM file present: same clean failure.
        std::fs::write(dir.join("zelda2.nes"), b"not a rom").unwrap();
        assert_ne!(zelda2_start(cdir.as_ptr(), errbuf.as_mut_ptr(), errbuf.len()), 0);
        assert!(!zelda2_is_running());
        let msg = unsafe { CStr::from_ptr(errbuf.as_ptr()) }
            .to_str()
            .unwrap()
            .to_string();
        assert!(msg.contains("Zelda II (USA)"), "errbuf: {msg}");
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// Audio is silence (not garbage) when the engine is not started.
    #[test]
    fn render_audio_is_silence_when_stopped() {
        assert!(!zelda2_is_running());
        let mut buf = vec![1234i16; 735 * 2];
        zelda2_render_audio(buf.as_mut_ptr(), 735, 2);
        assert!(buf.iter().all(|&s| s == 0));
    }
}
