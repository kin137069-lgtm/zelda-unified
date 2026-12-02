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
#include <string.h>

#ifdef __cplusplus
extern "C" {
#endif

// Racing games (GT Advance 2 now; GT Advance 3 and Colin McRae Rally
// 2.0 inherit this layout when they land): a fixed 4-arrow pad at the
// bottom-left plus pedal-style buttons, instead of the floating
// compass stick and the bubble buttons. Keyed by game id so a new
// racing game gets the layout just by naming its id here — the
// overlay reads it, and the registry's future racing entries will
// too. The Zelda/EarthBound games keep the compass stick.
static inline int ZELDAIsRacingGame(const char *gameId) {
    return gameId != NULL && (strcmp(gameId, "gt2") == 0 ||
                              strcmp(gameId, "gt3") == 0 ||
                              strcmp(gameId, "cmr2") == 0);
}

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

// Which buttons a game actually uses. Every game has the D-pad +
// Start/Select + A/B; the sets differ only in X/Y and L/R. The
// overlay only creates the buttons in the game's set, so a game never
// shows a button it cannot use — and a later phase gets the right set
// just by naming it in the registry (see GameRegistry).
//   NES: A/B + Start/Select (Zelda 1, Zelda II, Link's Awakening GB)
//   GBA: A/B + L/R + Start/Select (The Minish Cap)
//   SNES: A/B/X/Y + L/R + Start/Select (EarthBound)
//   ALTTP: A/B/Y + Start/Select (A Link to the Past — X/L/R are dead
//     as shipped: their only reads are gated on ItemSwitchLR, and the
//     shipped zelda3.ini has ItemSwitchLR = 0, so they stay hidden)
typedef enum {
    ZELDAPadButtonSetNES = 0,
    ZELDAPadButtonSetGBA = 1,
    ZELDAPadButtonSetSNES = 2,
    ZELDAPadButtonSetALTTP = 3,
} ZELDAPadButtonSet;

static inline int ZELDAPadButtonSetHasButton(ZELDAPadButtonSet set, uint32_t mask) {
    switch (mask) {
        case ZELDAInputA:
        case ZELDAInputB:
        case ZELDAInputSelect:
        case ZELDAInputStart:
            return 1;
        case ZELDAInputL:
        case ZELDAInputR:
            return set == ZELDAPadButtonSetGBA || set == ZELDAPadButtonSetSNES;
        case ZELDAInputX:
            return set == ZELDAPadButtonSetSNES;
        case ZELDAInputY:
            return set == ZELDAPadButtonSetSNES || set == ZELDAPadButtonSetALTTP;
        default:
            return 0;
    }
}

#ifdef __cplusplus
}
#endif
