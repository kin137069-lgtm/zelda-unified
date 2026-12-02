// Zelda Unified — picture icons for the action buttons, drawn in code.
//
// The user sent the Wind Waker reference twice (2026-12-01 ~14:29 and
// 2026-12-02 01:14): in it the action buttons carry PICTURES, not just
// letters — a sword drawn on the red bubble, item pictures (grappling
// hook, bomb, ...) on the teal item circles, a pink pause circle with
// II. The plain letter bubbles were the complaint; this file recreates
// that picture-icon look in the app's own drawing code. No artwork
// files are copied from the screenshot or anywhere else: every icon is
// a UIBezierPath in a 100x100 unit box, drawn white on the button's
// bubble colour, exactly like the bubble look itself.
//
// WHICH BUTTON GETS WHICH PICTURE — from the zelda3 engine code, not
// from memory (engines/alttp/zelda3/src/):
//   B = sword. player.c HandleSwordControls()/HandleSwordSfxAndBeam()
//     keys off kJoypadH_B: press B to swing, hold for the spin attack.
//   Y = use the selected item. player.c CheckYButtonPress() (87b073)
//     is THE item-use gate every LinkItem_* handler calls; it reads
//     kJoypadH_Y. (A is NOT the item button in this game.)
//   A = context action: Link_CheckNewAPress() (talk / lift / read /
//     open) and Link_HandleToss() (throw a lifted pot), plus holding A
//     keeps a Pegasus-Boots dash going. Like the reference's green A,
//     it keeps its letter.
//   X = nothing in the shipped game: its only reads (hud.c:599-601,
//     631; player.c:2005) are gated on kFeatures0_SwitchLR, and the
//     shipped zelda3.ini has ItemSwitchLR = 0. Same for L/R
//     (hud.c:1507-1514 Hud_HandleItemSwitchInputs returns early without
//     the feature). They keep their letters. See the report: if the
//     user wants X/L/R hidden for ALTTP, that is a set change, not an
//     icon change.
//   Start = pause: hud.c:617 opens the inventory/pause subscreen
//     (overworld_map_state = 5). It gets the reference's II glyph.
//   Select = save/quit dialogue (messaging.c DisplaySelectMenu, the
//     save-and-quit text box). It keeps its text label: the pill is
//     small and the function varies per game.
// The engine does NOT expose the selected item to the host (no accessor
// in zelda_rtl.h; hud_cur_item lives in engine RAM at g_ram+0x202), so
// the item button gets a GENERIC item icon — a bomb, the most iconic
// ALTTP item and one of the reference's own examples — rather than a
// per-item picture. A live selected-item icon would need a new host
// accessor plus one glyph per item; that is a follow-up, not this fix.
//
// Per-game table: only ALTTP is verified in code above. The other rows
// are each game's standard controls (B is the sword in every sword
// game; A is the item button in Zelda 1 and Link's Awakening) and are
// marked to be re-verified against the engine when that game's phase
// lands — today only ALTTP ever reaches the overlay. EarthBound gets
// no pictures: it has no sword, and its button roles are not the
// sword/item shape, so letters stay honest there.

#import "ZELDAButtonIcon.h"

ZELDAButtonIcon ZELDAButtonIconForGameButton(NSString *gameId, uint32_t mask) {
    if ([gameId isEqualToString:@"alttp"]) {
        if (mask == ZELDAInputB) return ZELDAButtonIconSword;
        if (mask == ZELDAInputY) return ZELDAButtonIconBomb;
        if (mask == ZELDAInputStart) return ZELDAButtonIconPause;
        return ZELDAButtonIconNone;
    }
    if ([gameId isEqualToString:@"zelda1"]) {
        // NES Zelda 1: B sword, A use item, Start pause.
        if (mask == ZELDAInputB) return ZELDAButtonIconSword;
        if (mask == ZELDAInputA) return ZELDAButtonIconBomb;
        if (mask == ZELDAInputStart) return ZELDAButtonIconPause;
        return ZELDAButtonIconNone;
    }
    if ([gameId isEqualToString:@"zelda2"]) {
        // Zelda II: B sword (attack), A jump, Start pause.
        if (mask == ZELDAInputB) return ZELDAButtonIconSword;
        if (mask == ZELDAInputStart) return ZELDAButtonIconPause;
        return ZELDAButtonIconNone;
    }
    if ([gameId isEqualToString:@"la"]) {
        // Link's Awakening: A/B are the two item slots; sword on B,
        // item on A in the usual setup. Start pause.
        if (mask == ZELDAInputB) return ZELDAButtonIconSword;
        if (mask == ZELDAInputA) return ZELDAButtonIconBomb;
        if (mask == ZELDAInputStart) return ZELDAButtonIconPause;
        return ZELDAButtonIconNone;
    }
    if ([gameId isEqualToString:@"tmc"]) {
        // Minish Cap: B sword, A context action, Start pause.
        if (mask == ZELDAInputB) return ZELDAButtonIconSword;
        if (mask == ZELDAInputStart) return ZELDAButtonIconPause;
        return ZELDAButtonIconNone;
    }
    // earthbound (and anything unknown): letters only. No sword in
    // EarthBound, and Start is not a plain pause there.
    return ZELDAButtonIconNone;
}

NSString *ZELDAButtonIconAccessibilityLabel(ZELDAButtonIcon icon) {
    switch (icon) {
        case ZELDAButtonIconSword: return @"Sword";
        case ZELDAButtonIconBomb: return @"Use item";
        case ZELDAButtonIconPause: return @"Pause";
        case ZELDAButtonIconNone: return @"";
    }
}

@implementation ZELDAButtonIconView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;  // never swallow the button's touch
        self.contentMode = UIViewContentModeRedraw;
        _icon = ZELDAButtonIconNone;
    }
    return self;
}

- (void)setIcon:(ZELDAButtonIcon)icon {
    if (_icon == icon)
        return;
    _icon = icon;
    [self setNeedsDisplay];
}

// All glyphs are drawn in a 100x100 unit box, scaled to the view's
// bounds. White, like the button titles — the bubble colour behind
// does the work, as in the reference.
- (void)drawRect:(CGRect)rect {
    (void)rect;
    if (_icon == ZELDAButtonIconNone)
        return;
    CGFloat side = MIN(self.bounds.size.width, self.bounds.size.height);
    if (side <= 0)
        return;
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSaveGState(ctx);
    // Centre the 100x100 box in the view.
    CGContextTranslateCTM(ctx, (self.bounds.size.width - side) * 0.5,
                          (self.bounds.size.height - side) * 0.5);
    CGContextScaleCTM(ctx, side / 100.0, side / 100.0);
    [[UIColor whiteColor] setFill];
    [[UIColor whiteColor] setStroke];
    switch (_icon) {
        case ZELDAButtonIconSword: [self drawSword]; break;
        case ZELDAButtonIconBomb: [self drawBomb]; break;
        case ZELDAButtonIconPause: [self drawPause]; break;
        case ZELDAButtonIconNone: break;
    }
    CGContextRestoreGState(ctx);
}

// A diagonal sword, tip top-right, hilt bottom-left — the reference's
// red-bubble sword. Blade is a triangle, guard and grip are thick
// round-capped strokes, pommel a small disc.
- (void)drawSword {
    UIBezierPath *blade = [UIBezierPath bezierPath];
    [blade moveToPoint:CGPointMake(85, 15)];   // tip
    [blade addLineToPoint:CGPointMake(45, 52)]; // base, one side
    [blade addLineToPoint:CGPointMake(56, 63)]; // base, other side
    [blade closePath];
    [blade fill];

    UIBezierPath *guard = [UIBezierPath bezierPath];
    [guard moveToPoint:CGPointMake(41, 48)];
    [guard addLineToPoint:CGPointMake(59, 66)];
    guard.lineWidth = 7;
    guard.lineCapStyle = kCGLineCapRound;
    [guard stroke];

    UIBezierPath *grip = [UIBezierPath bezierPath];
    [grip moveToPoint:CGPointMake(50, 57)];
    [grip addLineToPoint:CGPointMake(38, 70)];
    grip.lineWidth = 7;
    grip.lineCapStyle = kCGLineCapRound;
    [grip stroke];

    UIBezierPath *pommel = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(33, 66, 10, 10)];
    [pommel fill];
}

// A round bomb with a neck, a long curved fuse and a spark burst —
// the generic item picture for the item-use button. The fuse and the
// spark do the work: a plain circle reads as a ball, so the fuse is
// long and curved and the spark is big.
- (void)drawBomb {
    UIBezierPath *body = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(27, 39, 46, 46)];
    [body fill];

    UIBezierPath *neck = [UIBezierPath bezierPathWithRect:CGRectMake(44, 33, 12, 8)];
    [neck fill];

    UIBezierPath *fuse = [UIBezierPath bezierPath];
    [fuse moveToPoint:CGPointMake(50, 34)];
    [fuse addQuadCurveToPoint:CGPointMake(76, 10) controlPoint:CGPointMake(64, 18)];
    fuse.lineWidth = 6;
    fuse.lineCapStyle = kCGLineCapRound;
    [fuse stroke];

    // Four-point spark at the fuse tip.
    UIBezierPath *spark = [UIBezierPath bezierPath];
    CGFloat cx = 78, cy = 8, r = 8;
    for (int i = 0; i < 4; i++) {
        CGFloat a = M_PI_4 + i * M_PI_2;
        [spark moveToPoint:CGPointMake(cx, cy)];
        [spark addLineToPoint:CGPointMake(cx + r * cos(a), cy + r * sin(a))];
    }
    spark.lineWidth = 4;
    spark.lineCapStyle = kCGLineCapRound;
    [spark stroke];
}

// Two vertical bars — the reference's pink pause circle, without the
// circle (the pill is the button here).
- (void)drawPause {
    UIBezierPath *left = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(33, 24, 14, 52) cornerRadius:4];
    [left fill];
    UIBezierPath *right = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(53, 24, 14, 52) cornerRadius:4];
    [right fill];
}

@end
