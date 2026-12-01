// Zelda Unified — shared 2D input model.
//
// Every game in the app is D-pad + buttons, and every engine takes its
// input as a direction/button bitmask. The touch overlay maintains one
// mask per frame; the host reads it on its CADisplayLink tick and hands
// it to the running engine. Per-engine bit layouts live with the engine
// host (e.g. zelda_alttp_host.h); this header is the shared 2D model
// the overlay writes.
//
// Bit layout (matches the SNES layout the ALTTP engine expects, and the
// NES/GB/GBA layouts are subsets of it):
//   Up/Down/Left/Right  bits 4-7, Select/Start bits 2-3,
//   A/B/X/Y/L/R          bits 8/0/9/1/10/11.

#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

static const uint32_t ZELDAInputUp     = 0x0010;
static const uint32_t ZELDAInputDown   = 0x0020;
static const uint32_t ZELDAInputLeft   = 0x0040;
static const uint32_t ZELDAInputRight  = 0x0080;
static const uint32_t ZELDAInputSelect = 0x0004;
static const uint32_t ZELDAInputStart  = 0x0008;
static const uint32_t ZELDAInputA      = 0x0100;
static const uint32_t ZELDAInputB      = 0x0001;
static const uint32_t ZELDAInputX      = 0x0200;
static const uint32_t ZELDAInputY      = 0x0002;
static const uint32_t ZELDAInputL      = 0x0400;
static const uint32_t ZELDAInputR      = 0x0800;

static const uint32_t ZELDAInputDirections = 0x00F0;
static const uint32_t ZELDAInputButtons    = 0x0F0F;

#ifdef __cplusplus
}
#endif
