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
//     the feature). v0.1.3 hides them for ALTTP (a button-set change,
//     not an icon change).
//   Start = pause: hud.c:617 opens the inventory/pause subscreen
//     (overworld_map_state = 5). It gets the reference's II glyph.
//   Select = save/quit dialogue (messaging.c DisplaySelectMenu, the
//     save-and-quit text box). It keeps its text label: the pill is
//     small and the function varies per game.
// LIVE ITEM PICTURE (v0.1.3): Y shows the item Link actually has
// equipped, not the generic bomb. The host exposes it through
// zelda_alttp_current_item() (current_item_y, g_ram+0x303 — the exact
// value Link_HandleYItem switches on in player.c; the shovel/flute
// slot, item 8, is split by link_item_flute, g_ram+0xF34C). The
// mapping is ZELDAButtonIconForALTTPItem below; the generic bomb stays
// the fallback for any id with no glyph yet (including 0, nothing
// equipped). Every item id 1-22 has a glyph.
//
// Per-game table: only ALTTP is verified in code above. The other rows
// are each game's standard controls (B is the sword in every sword
// game; A is the item button in Zelda 1 and Link's Awakening) and are
// marked to be re-verified against the engine when that game's phase
// lands — EarthBound now reaches the overlay too, with letters only
// (below). EarthBound gets no pictures: it has no sword, and its
// button roles are not the sword/item shape, so letters stay honest
// there.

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
        case ZELDAButtonIconBoomerang: return @"Boomerang";
        case ZELDAButtonIconBow: return @"Bow";
        case ZELDAButtonIconHammer: return @"Hammer";
        case ZELDAButtonIconFireRod: return @"Fire Rod";
        case ZELDAButtonIconIceRod: return @"Ice Rod";
        case ZELDAButtonIconNet: return @"Bug Net";
        case ZELDAButtonIconShovel: return @"Shovel";
        case ZELDAButtonIconFlute: return @"Flute";
        case ZELDAButtonIconLamp: return @"Lamp";
        case ZELDAButtonIconPowder: return @"Magic Powder";
        case ZELDAButtonIconBottle: return @"Bottle";
        case ZELDAButtonIconBook: return @"Book of Mudora";
        case ZELDAButtonIconCaneByrna: return @"Cane of Byrna";
        case ZELDAButtonIconHookshot: return @"Hookshot";
        case ZELDAButtonIconBombos: return @"Bombos Medallion";
        case ZELDAButtonIconEther: return @"Ether Medallion";
        case ZELDAButtonIconQuake: return @"Quake Medallion";
        case ZELDAButtonIconCaneSomaria: return @"Cane of Somaria";
        case ZELDAButtonIconCape: return @"Magic Cape";
        case ZELDAButtonIconMirror: return @"Magic Mirror";
        case ZELDAButtonIconNone: return @"";
    }
}

// The equipped item's picture for the Y button, from the engine's
// item id (zelda_alttp_current_item). The ids are the ones
// Link_HandleYItem switches on in player.c; 22 is the flute, split
// off the shovel/flute slot (item 8) by the host accessor. Anything
// unknown — including 0, nothing equipped — falls back to the generic
// bomb, the most iconic ALTTP item.
ZELDAButtonIcon ZELDAButtonIconForALTTPItem(int item) {
    switch (item) {
        case 1: return ZELDAButtonIconBomb;
        case 2: return ZELDAButtonIconBoomerang;
        case 3: return ZELDAButtonIconBow;
        case 4: return ZELDAButtonIconHammer;
        case 5: return ZELDAButtonIconFireRod;
        case 6: return ZELDAButtonIconIceRod;
        case 7: return ZELDAButtonIconNet;
        case 8: return ZELDAButtonIconShovel;
        case 9: return ZELDAButtonIconLamp;
        case 10: return ZELDAButtonIconPowder;
        case 11: return ZELDAButtonIconBottle;
        case 12: return ZELDAButtonIconBook;
        case 13: return ZELDAButtonIconCaneByrna;
        case 14: return ZELDAButtonIconHookshot;
        case 15: return ZELDAButtonIconBombos;
        case 16: return ZELDAButtonIconEther;
        case 17: return ZELDAButtonIconQuake;
        case 18: return ZELDAButtonIconCaneSomaria;
        case 19: return ZELDAButtonIconCape;
        case 20: return ZELDAButtonIconMirror;
        case 21: return ZELDAButtonIconShovel;
        case 22: return ZELDAButtonIconFlute;
        default: return ZELDAButtonIconBomb;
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
        case ZELDAButtonIconBoomerang: [self drawBoomerang]; break;
        case ZELDAButtonIconBow: [self drawBow]; break;
        case ZELDAButtonIconHammer: [self drawHammer]; break;
        case ZELDAButtonIconFireRod: [self drawFireRod]; break;
        case ZELDAButtonIconIceRod: [self drawIceRod]; break;
        case ZELDAButtonIconNet: [self drawNet]; break;
        case ZELDAButtonIconShovel: [self drawShovel]; break;
        case ZELDAButtonIconFlute: [self drawFlute]; break;
        case ZELDAButtonIconLamp: [self drawLamp]; break;
        case ZELDAButtonIconPowder: [self drawPowder]; break;
        case ZELDAButtonIconBottle: [self drawBottle]; break;
        case ZELDAButtonIconBook: [self drawBook]; break;
        case ZELDAButtonIconCaneByrna: [self drawCaneByrna]; break;
        case ZELDAButtonIconHookshot: [self drawHookshot]; break;
        case ZELDAButtonIconBombos: [self drawMedallionFlame]; break;
        case ZELDAButtonIconEther: [self drawMedallionStar]; break;
        case ZELDAButtonIconQuake: [self drawMedallionWaves]; break;
        case ZELDAButtonIconCaneSomaria: [self drawCaneSomaria]; break;
        case ZELDAButtonIconCape: [self drawCape]; break;
        case ZELDAButtonIconMirror: [self drawMirror]; break;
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

// --- The ALTTP item glyphs (v0.1.3). Same rules as the sword and
// bomb: chunky white shapes in the 100x100 box, readable at button
// size — thick strokes, filled silhouettes, no fine detail. A small
// shared flame path serves the fire rod and the Bombos medallion.

// A curved V — the boomerang's two wings, one thick rounded stroke.
- (void)drawBoomerang {
    UIBezierPath *wings = [UIBezierPath bezierPath];
    [wings moveToPoint:CGPointMake(16, 26)];
    [wings addQuadCurveToPoint:CGPointMake(50, 74) controlPoint:CGPointMake(34, 52)];
    [wings addQuadCurveToPoint:CGPointMake(84, 26) controlPoint:CGPointMake(66, 52)];
    wings.lineWidth = 13;
    wings.lineCapStyle = kCGLineCapRound;
    wings.lineJoinStyle = kCGLineJoinRound;
    [wings stroke];
}

// A vertical bow (curved limb + straight string) with a horizontal
// arrow nocked across the middle.
- (void)drawBow {
    UIBezierPath *limb = [UIBezierPath bezierPath];
    [limb moveToPoint:CGPointMake(28, 12)];
    [limb addCurveToPoint:CGPointMake(28, 88)
            controlPoint1:CGPointMake(78, 28) controlPoint2:CGPointMake(78, 72)];
    limb.lineWidth = 7;
    limb.lineCapStyle = kCGLineCapRound;
    [limb stroke];

    UIBezierPath *string = [UIBezierPath bezierPath];
    [string moveToPoint:CGPointMake(28, 12)];
    [string addLineToPoint:CGPointMake(28, 88)];
    string.lineWidth = 4;
    [string stroke];

    UIBezierPath *arrow = [UIBezierPath bezierPath];
    [arrow moveToPoint:CGPointMake(20, 50)];
    [arrow addLineToPoint:CGPointMake(78, 50)];
    arrow.lineWidth = 5;
    arrow.lineCapStyle = kCGLineCapRound;
    [arrow stroke];

    UIBezierPath *head = [UIBezierPath bezierPath];
    [head moveToPoint:CGPointMake(84, 50)];
    [head addLineToPoint:CGPointMake(68, 42)];
    [head addLineToPoint:CGPointMake(68, 58)];
    [head closePath];
    [head fill];
}

// A mallet: wide rounded head, straight handle.
- (void)drawHammer {
    UIBezierPath *head = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(22, 16, 56, 26) cornerRadius:6];
    [head fill];

    UIBezierPath *handle = [UIBezierPath bezierPath];
    [handle moveToPoint:CGPointMake(50, 42)];
    [handle addLineToPoint:CGPointMake(50, 86)];
    handle.lineWidth = 9;
    handle.lineCapStyle = kCGLineCapRound;
    [handle stroke];
}

// A teardrop flame (filled), used by the fire rod and the Bombos
// medallion. Centred at (cx, cy), about w wide and h tall.
- (void)drawFlameAtX:(CGFloat)cx y:(CGFloat)cy width:(CGFloat)w height:(CGFloat)h {
    UIBezierPath *flame = [UIBezierPath bezierPath];
    [flame moveToPoint:CGPointMake(cx, cy - h * 0.5)];
    [flame addCurveToPoint:CGPointMake(cx + w * 0.28, cy + h * 0.30)
             controlPoint1:CGPointMake(cx + w * 0.30, cy - h * 0.15)
             controlPoint2:CGPointMake(cx + w * 0.32, cy + h * 0.15)];
    [flame addCurveToPoint:CGPointMake(cx, cy + h * 0.5)
             controlPoint1:CGPointMake(cx + w * 0.24, cy + h * 0.48)
             controlPoint2:CGPointMake(cx + w * 0.12, cy + h * 0.5)];
    [flame addCurveToPoint:CGPointMake(cx - w * 0.28, cy + h * 0.30)
             controlPoint1:CGPointMake(cx - w * 0.12, cy + h * 0.5)
             controlPoint2:CGPointMake(cx - w * 0.24, cy + h * 0.48)];
    [flame addCurveToPoint:CGPointMake(cx, cy - h * 0.5)
             controlPoint1:CGPointMake(cx - w * 0.32, cy + h * 0.15)
             controlPoint2:CGPointMake(cx - w * 0.30, cy - h * 0.15)];
    [flame fill];
}

// Fire rod: a straight rod with a flame on top.
- (void)drawFireRod {
    UIBezierPath *rod = [UIBezierPath bezierPath];
    [rod moveToPoint:CGPointMake(50, 40)];
    [rod addLineToPoint:CGPointMake(50, 88)];
    rod.lineWidth = 8;
    rod.lineCapStyle = kCGLineCapRound;
    [rod stroke];
    [self drawFlameAtX:50 y:24 width:26 height:30];
}

// Ice rod: the same rod with a crystal diamond on top.
- (void)drawIceRod {
    UIBezierPath *rod = [UIBezierPath bezierPath];
    [rod moveToPoint:CGPointMake(50, 44)];
    [rod addLineToPoint:CGPointMake(50, 88)];
    rod.lineWidth = 8;
    rod.lineCapStyle = kCGLineCapRound;
    [rod stroke];

    UIBezierPath *crystal = [UIBezierPath bezierPath];
    [crystal moveToPoint:CGPointMake(50, 8)];
    [crystal addLineToPoint:CGPointMake(66, 26)];
    [crystal addLineToPoint:CGPointMake(50, 44)];
    [crystal addLineToPoint:CGPointMake(34, 26)];
    [crystal closePath];
    [crystal fill];
}

// A round net: rim, dense crosshatch mesh, short handle. The mesh is
// the read: a sparse cross reads as a wheel, so it is a real grid.
- (void)drawNet {
    UIBezierPath *rim = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(24, 20, 52, 52)];
    rim.lineWidth = 7;
    [rim stroke];

    UIBezierPath *mesh = [UIBezierPath bezierPath];
    [mesh moveToPoint:CGPointMake(31, 31)];
    [mesh addLineToPoint:CGPointMake(69, 69)];
    [mesh moveToPoint:CGPointMake(69, 31)];
    [mesh addLineToPoint:CGPointMake(31, 69)];
    [mesh moveToPoint:CGPointMake(38, 30)];
    [mesh addLineToPoint:CGPointMake(38, 70)];
    [mesh moveToPoint:CGPointMake(62, 30)];
    [mesh addLineToPoint:CGPointMake(62, 70)];
    [mesh moveToPoint:CGPointMake(50, 24)];
    [mesh addLineToPoint:CGPointMake(50, 72)];
    [mesh moveToPoint:CGPointMake(30, 38)];
    [mesh addLineToPoint:CGPointMake(70, 38)];
    [mesh moveToPoint:CGPointMake(30, 62)];
    [mesh addLineToPoint:CGPointMake(70, 62)];
    [mesh moveToPoint:CGPointMake(24, 50)];
    [mesh addLineToPoint:CGPointMake(76, 50)];
    mesh.lineWidth = 3;
    [mesh stroke];

    UIBezierPath *handle = [UIBezierPath bezierPath];
    [handle moveToPoint:CGPointMake(50, 72)];
    [handle addLineToPoint:CGPointMake(50, 90)];
    handle.lineWidth = 6;
    handle.lineCapStyle = kCGLineCapRound;
    [handle stroke];
}

// A spade: pointed blade, straight handle, cross grip.
- (void)drawShovel {
    UIBezierPath *blade = [UIBezierPath bezierPath];
    [blade moveToPoint:CGPointMake(50, 90)];
    [blade addLineToPoint:CGPointMake(30, 60)];
    [blade addQuadCurveToPoint:CGPointMake(70, 60) controlPoint:CGPointMake(50, 44)];
    [blade closePath];
    [blade fill];

    UIBezierPath *handle = [UIBezierPath bezierPath];
    [handle moveToPoint:CGPointMake(50, 58)];
    [handle addLineToPoint:CGPointMake(50, 16)];
    handle.lineWidth = 8;
    handle.lineCapStyle = kCGLineCapRound;
    [handle stroke];

    UIBezierPath *grip = [UIBezierPath bezierPath];
    [grip moveToPoint:CGPointMake(38, 16)];
    [grip addLineToPoint:CGPointMake(62, 16)];
    grip.lineWidth = 7;
    grip.lineCapStyle = kCGLineCapRound;
    [grip stroke];
}

// A flute, held diagonally: a tube in four segments — the gaps read
// as the finger holes — with a flared bell at the lower end and a
// mouthpiece tick at the upper end. Horizontal segments read as a
// dashed line, so it is diagonal.
- (void)drawFlute {
    UIBezierPath *tube = [UIBezierPath bezierPath];
    const CGFloat segments[4][4] = {{25, 75, 35, 65}, {39, 61, 49, 51}, {52, 48, 62, 38}, {66, 34, 74, 26}};
    for (int i = 0; i < 4; i++) {
        [tube moveToPoint:CGPointMake(segments[i][0], segments[i][1])];
        [tube addLineToPoint:CGPointMake(segments[i][2], segments[i][3])];
    }
    tube.lineWidth = 10;
    tube.lineCapStyle = kCGLineCapRound;
    [tube stroke];

    UIBezierPath *bell = [UIBezierPath bezierPath];
    [bell moveToPoint:CGPointMake(25, 75)];
    [bell addLineToPoint:CGPointMake(13, 85)];
    [bell addLineToPoint:CGPointMake(29, 87)];
    [bell closePath];
    [bell fill];

    UIBezierPath *mouth = [UIBezierPath bezierPath];
    [mouth moveToPoint:CGPointMake(71, 23)];
    [mouth addLineToPoint:CGPointMake(77, 29)];
    mouth.lineWidth = 5;
    mouth.lineCapStyle = kCGLineCapRound;
    [mouth stroke];
}

// A lantern: cap, handle arc, an OUTLINED body (so the flame inside
// stays visible — a filled body would hide it), small flame inside.
- (void)drawLamp {
    UIBezierPath *handle = [UIBezierPath bezierPath];
    [handle moveToPoint:CGPointMake(38, 38)];
    [handle addQuadCurveToPoint:CGPointMake(62, 38) controlPoint:CGPointMake(50, 18)];
    handle.lineWidth = 5;
    handle.lineCapStyle = kCGLineCapRound;
    [handle stroke];

    UIBezierPath *cap = [UIBezierPath bezierPathWithRect:CGRectMake(44, 34, 12, 8)];
    [cap fill];

    UIBezierPath *body = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(36, 42, 28, 44) cornerRadius:6];
    body.lineWidth = 6;
    [body stroke];

    [self drawFlameAtX:50 y:62 width:12 height:16];
}

// A tied pouch with sparkles around it.
- (void)drawPowder {
    UIBezierPath *knot = [UIBezierPath bezierPathWithRect:CGRectMake(44, 28, 12, 10)];
    [knot fill];

    UIBezierPath *bag = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(32, 38, 36, 46)];
    [bag fill];

    // Three small four-point sparkles.
    UIBezierPath *sparks = [UIBezierPath bezierPath];
    const CGFloat centres[3][2] = {{76, 28}, {22, 34}, {78, 64}};
    for (int i = 0; i < 3; i++) {
        CGFloat cx = centres[i][0], cy = centres[i][1], r = 6;
        for (int k = 0; k < 4; k++) {
            CGFloat a = M_PI_4 + k * M_PI_2;
            [sparks moveToPoint:CGPointMake(cx, cy)];
            [sparks addLineToPoint:CGPointMake(cx + r * cos(a), cy + r * sin(a))];
        }
    }
    sparks.lineWidth = 3;
    sparks.lineCapStyle = kCGLineCapRound;
    [sparks stroke];
}

// A bottle: lip, neck, rounded body.
- (void)drawBottle {
    UIBezierPath *lip = [UIBezierPath bezierPathWithRect:CGRectMake(42, 12, 16, 6)];
    [lip fill];
    UIBezierPath *neck = [UIBezierPath bezierPathWithRect:CGRectMake(44, 18, 12, 16)];
    [neck fill];
    UIBezierPath *body = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(32, 34, 36, 54) cornerRadius:10];
    [body fill];
}

// An open book: two curved pages meeting at the spine.
- (void)drawBook {
    UIBezierPath *left = [UIBezierPath bezierPath];
    [left moveToPoint:CGPointMake(50, 30)];
    [left addQuadCurveToPoint:CGPointMake(18, 28) controlPoint:CGPointMake(34, 22)];
    [left addLineToPoint:CGPointMake(18, 72)];
    [left addQuadCurveToPoint:CGPointMake(50, 74) controlPoint:CGPointMake(34, 66)];
    [left closePath];
    [left fill];

    UIBezierPath *right = [UIBezierPath bezierPath];
    [right moveToPoint:CGPointMake(50, 30)];
    [right addQuadCurveToPoint:CGPointMake(82, 28) controlPoint:CGPointMake(66, 22)];
    [right addLineToPoint:CGPointMake(82, 72)];
    [right addQuadCurveToPoint:CGPointMake(50, 74) controlPoint:CGPointMake(66, 66)];
    [right closePath];
    [right fill];

    UIBezierPath *spine = [UIBezierPath bezierPath];
    [spine moveToPoint:CGPointMake(50, 30)];
    [spine addLineToPoint:CGPointMake(50, 74)];
    spine.lineWidth = 3;
    [spine stroke];
}

// A five-point star, centred at (cx, cy), outer radius r.
- (void)drawStarAtX:(CGFloat)cx y:(CGFloat)cy radius:(CGFloat)r {
    UIBezierPath *star = [UIBezierPath bezierPath];
    for (int i = 0; i < 10; i++) {
        CGFloat a = -M_PI_2 + i * M_PI / 5.0;
        CGFloat rr = (i % 2 == 0) ? r : r * 0.45;
        CGPoint p = CGPointMake(cx + rr * cos(a), cy + rr * sin(a));
        if (i == 0)
            [star moveToPoint:p];
        else
            [star addLineToPoint:p];
    }
    [star closePath];
    [star fill];
}

// Cane of Byrna: a staff topped with a star.
- (void)drawCaneByrna {
    UIBezierPath *staff = [UIBezierPath bezierPath];
    [staff moveToPoint:CGPointMake(50, 32)];
    [staff addLineToPoint:CGPointMake(50, 88)];
    staff.lineWidth = 8;
    staff.lineCapStyle = kCGLineCapRound;
    [staff stroke];
    [self drawStarAtX:50 y:18 radius:13];
}

// A hookshot: short shaft, a big J-hook curling up on the right, and
// a small barb. The hook is the read — a small curl reads as a cane.
- (void)drawHookshot {
    UIBezierPath *shaft = [UIBezierPath bezierPath];
    [shaft moveToPoint:CGPointMake(50, 12)];
    [shaft addLineToPoint:CGPointMake(50, 44)];
    shaft.lineWidth = 7;
    shaft.lineCapStyle = kCGLineCapRound;
    [shaft stroke];

    UIBezierPath *hook = [UIBezierPath bezierPath];
    [hook moveToPoint:CGPointMake(50, 44)];
    [hook addCurveToPoint:CGPointMake(74, 52)
            controlPoint1:CGPointMake(50, 74) controlPoint2:CGPointMake(74, 74)];
    hook.lineWidth = 7;
    hook.lineCapStyle = kCGLineCapRound;
    [hook stroke];

    UIBezierPath *barb = [UIBezierPath bezierPath];
    [barb moveToPoint:CGPointMake(74, 52)];
    [barb addLineToPoint:CGPointMake(62, 44)];
    barb.lineWidth = 5;
    barb.lineCapStyle = kCGLineCapRound;
    [barb stroke];
}

// The three medallions: a ring with a different mark inside — flame
// for Bombos, four-point star for Ether, waves for Quake.
- (void)drawMedallionRing {
    UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(20, 20, 60, 60)];
    ring.lineWidth = 7;
    [ring stroke];
}

- (void)drawMedallionFlame {
    [self drawMedallionRing];
    [self drawFlameAtX:50 y:50 width:24 height:30];
}

- (void)drawMedallionStar {
    [self drawMedallionRing];
    [self drawStarAtX:50 y:50 radius:15];
}

- (void)drawMedallionWaves {
    [self drawMedallionRing];
    UIBezierPath *waves = [UIBezierPath bezierPath];
    const CGFloat ys[3] = {38, 50, 62};
    for (int i = 0; i < 3; i++) {
        CGFloat y = ys[i];
        [waves moveToPoint:CGPointMake(34, y)];
        [waves addQuadCurveToPoint:CGPointMake(50, y) controlPoint:CGPointMake(42, y - 6)];
        [waves addQuadCurveToPoint:CGPointMake(66, y) controlPoint:CGPointMake(58, y + 6)];
    }
    waves.lineWidth = 4;
    waves.lineCapStyle = kCGLineCapRound;
    [waves stroke];
}

// Cane of Somaria: a staff topped with a block (it makes blocks).
- (void)drawCaneSomaria {
    UIBezierPath *staff = [UIBezierPath bezierPath];
    [staff moveToPoint:CGPointMake(50, 36)];
    [staff addLineToPoint:CGPointMake(50, 88)];
    staff.lineWidth = 8;
    staff.lineCapStyle = kCGLineCapRound;
    [staff stroke];

    UIBezierPath *block = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(38, 10, 24, 24) cornerRadius:4];
    [block fill];
}

// A cloak: a bell silhouette with a pointed hood and a scalloped
// hem — the hem is the read, a straight hem reads as a bullet.
- (void)drawCape {
    UIBezierPath *cloak = [UIBezierPath bezierPath];
    [cloak moveToPoint:CGPointMake(50, 10)];
    [cloak addCurveToPoint:CGPointMake(24, 86)
             controlPoint1:CGPointMake(30, 30) controlPoint2:CGPointMake(26, 56)];
    [cloak addQuadCurveToPoint:CGPointMake(38, 74) controlPoint:CGPointMake(31, 70)];
    [cloak addQuadCurveToPoint:CGPointMake(50, 86) controlPoint:CGPointMake(44, 70)];
    [cloak addQuadCurveToPoint:CGPointMake(62, 74) controlPoint:CGPointMake(56, 70)];
    [cloak addQuadCurveToPoint:CGPointMake(76, 86) controlPoint:CGPointMake(69, 70)];
    [cloak addCurveToPoint:CGPointMake(50, 10)
             controlPoint1:CGPointMake(74, 56) controlPoint2:CGPointMake(70, 30)];
    [cloak closePath];
    [cloak fill];
}

// A hand mirror: ring, shine diagonal across the face, handle.
- (void)drawMirror {
    UIBezierPath *rim = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(28, 12, 44, 44)];
    rim.lineWidth = 7;
    [rim stroke];

    // Shine: a white diagonal inside the face (the face itself is
    // the button colour showing through).
    UIBezierPath *shine = [UIBezierPath bezierPath];
    [shine moveToPoint:CGPointMake(38, 26)];
    [shine addLineToPoint:CGPointMake(58, 46)];
    shine.lineWidth = 4;
    shine.lineCapStyle = kCGLineCapRound;
    [shine stroke];

    UIBezierPath *handle = [UIBezierPath bezierPath];
    [handle moveToPoint:CGPointMake(50, 56)];
    [handle addLineToPoint:CGPointMake(50, 88)];
    handle.lineWidth = 8;
    handle.lineCapStyle = kCGLineCapRound;
    [handle stroke];
}

@end
