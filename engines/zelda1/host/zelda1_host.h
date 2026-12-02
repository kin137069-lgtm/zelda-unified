/* zelda1_host.h — host glue for The Legend of Zelda (NES, 1986) in the
 * unified Zelda app.
 *
 * Engine: jorimwalter/LegendOfZeldaNESRecomp v1.12.4 @ 33855145, on the
 * mstan/nesrecomp cycle backend @ 41a3354 (cycle-accurate 6502 recomp,
 * no JIT, no SDL). The engine is host-driven: the launcher steps one
 * frame at a time on its CADisplayLink, exactly like A Link to the
 * Past and Zelda II.
 *
 * Frame: 256x240 ARGB8888 (cyc_frame_argb), NTSC 60.0988 Hz (the glue
 * owns a pacer — the display runs at 60 Hz). Audio: mono int16 at
 * 44,100 Hz, drained on the main thread after each stepped frame
 * into a glue FIFO; the audio thread only ever touches the FIFO.
 * Input: one NES pad byte, MSB-first (A=bit7, B=bit6, Select=bit5,
 * Start=bit4, Up=bit3, Down=bit2, Left=bit1, Right=bit0) — note this
 * is the OPPOSITE bit order from Zelda II's LSB-first byte.
 *
 * ROM gate: the USA PRG0 dump only (PRG CRC32 3fe272fb, PRG SHA-1
 * a12d74c73a0481599a5d832361d168f4737bbcf6). PRG1 / Rev A is rejected.
 * Saves: cartridge battery SRAM, Documents/zelda1/zelda1.sav.
 */
#ifndef ZELDA1_HOST_H
#define ZELDA1_HOST_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* The zelda1 target builds with -fvisibility=hidden (symbol-collision
 * hygiene — see phase4-notes.md §6). The launcher calls these entry
 * points, so they need default visibility, exactly like
 * ZELDA_ALTTP_EXPORT in the ALTTP host: without it the symbols are
 * local, the build still succeeds, but CI's `nm -gU` entry-point
 * check cannot see them (run 46822190652 failed on exactly that). */
#if defined(__GNUC__)
#define ZELDA1_EXPORT __attribute__((visibility("default")))
#else
#define ZELDA1_EXPORT
#endif

#define ZELDA1_FRAME_WIDTH 256
#define ZELDA1_FRAME_HEIGHT 240
#define ZELDA1_AUDIO_RATE 44100
#define ZELDA1_PRG_SIZE 131072
#define ZELDA1_PRG_CRC32 0x3fe272fbu

/* NES pad byte bits, MSB-first (cyc_set_controller order: A=bit7 …
 * Right=bit0). NOTE: this is the opposite bit order from Zelda II's
 * LSB-first byte. */
#define ZELDA1_INPUT_A 0x80
#define ZELDA1_INPUT_B 0x40
#define ZELDA1_INPUT_SELECT 0x20
#define ZELDA1_INPUT_START 0x10
#define ZELDA1_INPUT_UP 0x08
#define ZELDA1_INPUT_DOWN 0x04
#define ZELDA1_INPUT_LEFT 0x02
#define ZELDA1_INPUT_RIGHT 0x01

/* PRG SHA-1 (128 KiB body, after the 16-byte iNES header). */
extern const char *const ZELDA1_PRG_SHA1_HEX;

/* Validate a candidate ROM file. Accepts the headered 131,088-byte
 * iNES file or the bare 131,072-byte body. False for anything else
 * (wrong size, wrong header, wrong PRG CRC, wrong PRG SHA-1). */
ZELDA1_EXPORT bool zelda1_validate_rom(const char *path);

/* Start the engine from a validated ROM file. save_path is where the
 * battery SRAM lives (created on first save); pass NULL for no saves.
 * The ROM bytes are copied in at start; the file need not stay open. */
ZELDA1_EXPORT bool zelda1_start(const char *rom_path, const char *save_path);

/* Step the paced number of frames for one display tick (0, 1 or 2),
 * with the given pad byte held for every stepped frame, and present
 * the latest frame into pixels (ARGB8888, pitch bytes per row). The
 * audio produced by the stepped frames is drained into the glue
 * FIFO. No-op (black frame) when not running; when paused, presents
 * the frozen frame without stepping. */
ZELDA1_EXPORT void zelda1_step(uint8_t pad_byte, uint8_t *pixels, size_t pitch);

/* Pull `frames` stereo (interleaved L/R, duplicated mono) samples
 * from the glue FIFO. Pads with the last sample on underrun, silence
 * when not running or nothing has played yet. */
ZELDA1_EXPORT void zelda1_render_audio(int16_t *out, size_t frames);

ZELDA1_EXPORT void zelda1_set_paused(bool paused);

/* Write the battery SRAM atomically (temp file + rename). True when
 * there is nothing to save or the write succeeded. */
ZELDA1_EXPORT bool zelda1_save_sram(void);

/* Back to the title screen, keeping SRAM (cyc_power_on preserves the
 * committed NVRAM). */
ZELDA1_EXPORT void zelda1_reset(void);

/* Save SRAM and park the engine. A later start re-loads the ROM. */
ZELDA1_EXPORT void zelda1_stop(void);

ZELDA1_EXPORT bool zelda1_is_running(void);

#ifdef __cplusplus
}
#endif

#endif /* ZELDA1_HOST_H */
