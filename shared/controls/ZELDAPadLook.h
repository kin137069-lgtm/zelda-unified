// Zelda Unified — shared controls look.
//
// The bubble-button look adapted from the kwshd touch layer (cheemu21/
// kid-with-sister-hd-ios-port, MPL-2.0) via our BlueWake fork
// (kin137069-lgtm/bluewake, branch drag-look, BWGameOverlay.mm):
// a coloured disc, a white shine top-left, a navy rim in play, and a
// white wash while pressed. No artwork files are copied — the look is
// recreated here in code. X/Y item slots add a dashed white ring.
// Colours: A GREEN 3CB043, B RED D9362B, X/Y SKY 2F8FD8,
// L/R VIOLET 7E4FC9, NAVY rim 1B2A4A. The move control is the Wind
// Waker compass rose: a TEAL 22A6A0 base with a lighter TEAL 4DB8AB
// thumb and white N/E/S/W arrows; it still drives 8-way digital
// D-pad input (2D games have no analogue stick).
// See docs/LICENSES.md for the MPL-2.0 attribution.

#import <UIKit/UIKit.h>
#import "ZELDAButtonIcon.h"

NS_ASSUME_NONNULL_BEGIN

@interface ZELDALook : NSObject
+ (UIColor *)colorGreen;   // A
+ (UIColor *)colorRed;     // B
+ (UIColor *)colorSky;     // X / Y
+ (UIColor *)colorViolet;  // L / R
+ (UIColor *)colorAmber;   // (kept for compatibility; the compass arrows are white)
+ (UIColor *)colorNavy;    // play-time rim
+ (UIColor *)colorTeal;    // compass-rose move stick base (#22A6A0)
+ (UIColor *)colorTealLight; // compass-rose move stick thumb (#4DB8AB)
+ (UIColor *)colorGrey;    // Start / Select
+ (UIColor *)fillColorForInputMask:(uint32_t)mask;
+ (UIColor *)titleColorForInputMask:(uint32_t)mask;
@end

// A bubble button: coloured disc + white shine top-left + white pressed
// wash. Set dashedOutline (X/Y) to add the dashed white ring. Set a
// button icon (ZELDAButtonIcon) to replace the letter title with a
// code-drawn picture — sword, bomb, pause — as in the Wind Waker
// reference; the icon is a subview, so it moves, resizes and fades
// with the button, including in the layout editor.
//
// Racing games (see ZELDAIsRacingGame in ZELDAPadInput.h) use the
// pedal/paddle shapes instead of the bubble: set pedalStyle for the
// gas/brake pedals (A/B — tall vertical rounded rectangles with grip
// ridges, like real car pedals) or paddleStyle for the L/R shift
// paddles (wide flat pills with a grip bar). Both are drawn in code,
// no artwork. The letter stays so the mapping is readable, and the
// touch area is the whole frame — never smaller than the bubble it
// replaces.
@interface ZELDABubbleButton : UIButton
@property(nonatomic, strong, nullable) CAShapeLayer *dashedOutline;
@property(nonatomic, strong, nullable) ZELDAButtonIconView *iconView;
@property(nonatomic) BOOL pedalStyle;
@property(nonatomic) BOOL paddleStyle;
- (void)setButtonIcon:(ZELDAButtonIcon)icon;
@end

// The layout editor's grid background: a subtle white grid over the
// whole screen, only while editing. Purely visual (touches pass through).
@interface ZELDAGridView : UIView
@end

NS_ASSUME_NONNULL_END
