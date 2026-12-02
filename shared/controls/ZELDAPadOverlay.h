// Zelda Unified — shared 2D touch overlay.
//
// A floating 8-way compass-rose move control (default) + bubble
// buttons, with the look and the layout editor adapted from the kwshd
// touch layer (cheemu21/kid-with-sister-hd-ios-port, MPL-2.0) via our
// BlueWake fork (kin137069-lgtm/bluewake, branch drag-look,
// BWGameOverlay.mm). The move control LOOKS like the Wind Waker
// compass stick — a teal base (#22A6A0) with a lighter thumb (#4DB8AB)
// and white N/E/S/W arrows — but it still drives 8-way digital D-pad
// input: 2D games have no analogue stick, so the thumb's displacement
// is converted to direction bits. What does NOT transfer from BlueWake
// is the swipe camera — these are 2D games with no camera.
//
// D-pad: by default it FLOATS — it appears where the left thumb lands,
// because the whole controls model is floating-first and it keeps the
// screen clean when idle. A "Fixed D-pad" toggle in the editor pins it
// at its saved/default spot. Diagonal input is 8-way; the D-pad writes
// the engine's direction bits directly.
//
// RACING games (ZELDAIsRacingGame in ZELDAPadInput.h — GT Advance 2
// now, GT3 + Colin McRae when they land) replace both: a FIXED
// 4-arrow D-pad at the bottom-left (left/right steer, up/down also
// drive the pedals — up = Up + A accelerate, down = Down + B brake,
// OR'd with the pedals) and pedal/paddle buttons (tall green gas and
// red brake pedals on the right, L/R shift paddles at the top), no
// compass thumb, no fast-forward button. The Zelda/EarthBound games
// keep the compass stick and the bubbles.
//
// The host reads inputMask once per frame (CADisplayLink) and hands it
// to the running engine. The overlay never talks to an engine itself.
//
// Editor (from the ⋯ menu): drag to move, snap-to-grid 0.025, pinch to
// resize 0.6–1.75×, remove/restore, grid background. The editor bar
// itself drags by its top handle and collapses to a small floating pill
// (also draggable), so no button is ever trapped underneath it, and it
// never covers the ⋯ menu. Layouts, opacity and size are saved per
// game (ZELDAPadSettings).

#import <UIKit/UIKit.h>
#import "ZELDAPadInput.h"
#import "ZELDAButtonIcon.h"  // the setItemIcon: parameter type

NS_ASSUME_NONNULL_BEGIN

@interface ZELDAPadOverlay : UIView

// The game's button set (ZELDAPadInput.h): only the buttons in the set
// are created, so a game never shows a button it cannot use.
- (instancetype)initWithGameId:(NSString *)gameId buttonSet:(ZELDAPadButtonSet)buttonSet;

// Current input bitmask, read by the host once per frame.
@property(nonatomic, readonly) uint32_t inputMask;

// Whether the ⏩ fast-forward button is held (GBA set only —
// Minish Cap). The host reads it once per frame alongside
// inputMask; it is not part of the mask itself.
@property(nonatomic, readonly) BOOL fastForwardHeld;

// The ⋯ menu button (top-right, fades after 5 s idle). The host wires
// its action (an action sheet: Edit Controls / Quit to Library).
@property(nonatomic, strong, readonly) UIButton *menuButton;

// Editing state. While editing, controls send no input.
@property(nonatomic) BOOL editing;

// Tell the overlay a menu is open, so the ⋯ button does not fade while
// it is. Call with NO + noteTouchActivity when the menu closes.
- (void)setMenuOpen:(BOOL)open;

// Restart the 5 s idle timer (call on any overlay touch; the overlay
// also calls it for its own touches).
- (void)noteTouchActivity;

// Clear all held input (call when the game pauses or quits).
- (void)clearTouchInput;

// Swap the item-use button's picture (the Y button in ALTTP): the host
// calls this when the equipped item changes. No-op when the game has
// no item-use button. The label follows the picture.
- (void)setItemIcon:(ZELDAButtonIcon)icon;

@end

NS_ASSUME_NONNULL_END
