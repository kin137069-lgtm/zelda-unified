// Zelda Unified — picture icons for the action buttons, drawn in code
// (see ZELDAButtonIcon.m for the mapping and the pictures).

#import <UIKit/UIKit.h>
#import "ZELDAPadInput.h"

NS_ASSUME_NONNULL_BEGIN

// The overlay is Objective-C++ (.mm), the icon file is Objective-C
// (.m): these C functions need C linkage on both sides, or the
// linker cannot find them.
#ifdef __cplusplus
extern "C" {
#endif

typedef NS_ENUM(NSInteger, ZELDAButtonIcon) {
    ZELDAButtonIconNone = 0,  // no picture: the letter title shows
    ZELDAButtonIconSword,     // the sword button (B in the sword games)
    ZELDAButtonIconBomb,      // the item-use button (generic item)
    ZELDAButtonIconPause,     // II pause glyph (unused since v0.1.5:
                               // Start shows its text "Start" now)
    // The ALTTP item-use pictures (Y shows the equipped item, live):
    ZELDAButtonIconBoomerang,
    ZELDAButtonIconBow,
    ZELDAButtonIconHammer,
    ZELDAButtonIconFireRod,
    ZELDAButtonIconIceRod,
    ZELDAButtonIconNet,
    ZELDAButtonIconShovel,
    ZELDAButtonIconFlute,
    ZELDAButtonIconLamp,
    ZELDAButtonIconPowder,
    ZELDAButtonIconBottle,
    ZELDAButtonIconBook,
    ZELDAButtonIconCaneByrna,
    ZELDAButtonIconHookshot,
    ZELDAButtonIconBombos,
    ZELDAButtonIconEther,
    ZELDAButtonIconQuake,
    ZELDAButtonIconCaneSomaria,
    ZELDAButtonIconCape,
    ZELDAButtonIconMirror,
};

// Which picture a button gets for a game, by the game's id ("alttp",
// "zelda1", "zelda2", "la", "tmc", "earthbound"). Only ALTTP is
// verified against engine code; the other rows are each game's
// standard controls, to be re-verified when that game's phase lands.
ZELDAButtonIcon ZELDAButtonIconForGameButton(NSString *gameId, uint32_t mask);

// Which picture the Y button shows for an ALTTP item id (see
// zelda_alttp_current_item in the engine host API): the equipped
// item's glyph, or the generic bomb when the id has no glyph yet
// (0 = nothing equipped, so the bomb is the fallback there too).
ZELDAButtonIcon ZELDAButtonIconForALTTPItem(int item);

// VoiceOver / editor label for an icon button ("Sword", "Use item",
// "Pause", or the item's name for the live item pictures). Empty
// string for ZELDAButtonIconNone.
NSString *ZELDAButtonIconAccessibilityLabel(ZELDAButtonIcon icon);

#ifdef __cplusplus
}
#endif

// A view that draws one icon in white, scaled to its bounds. Purely
// visual: it never takes touches.
@interface ZELDAButtonIconView : UIView
@property(nonatomic) ZELDAButtonIcon icon;
@end

NS_ASSUME_NONNULL_END
