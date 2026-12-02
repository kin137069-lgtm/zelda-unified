// Zelda Unified — shared 2D touch overlay (see ZELDAPadOverlay.h).
// Look + editor adapted from BlueWake's BWGameOverlay.mm (kwshd
// adaptation, MPL-2.0 — see docs/LICENSES.md). No artwork copied.
//
// Move control, two shapes. The Zelda/EarthBound games use the
// floating 8-way compass rose (teal base with a lighter thumb that
// follows the finger). The RACING games (ZELDAIsRacingGame in
// ZELDAPadInput.h — GT Advance 2 now, GT3 + Colin McRae when they
// land) use a FIXED 4-arrow D-pad at the bottom-left instead: four
// arrow keys on a dark base, no thumb, always in place. Left/right
// steer; up/down drive the pedals too (up = Up + A accelerate, down
// = Down + B brake — OR'd into the same mask as the A/B pedals, so
// up+B and down+A both read as A+B, which is nitro in GT2). The
// racing buttons are pedal/paddle shapes, not bubbles (see
// ZELDAPadLook.h).

#import "ZELDAPadOverlay.h"
#import "ZELDAPadLook.h"
#import "ZELDAPadSettings.h"

#import <algorithm>

static const CGFloat kDPadDeadZone = 10.0;  // points from centre before a direction registers
static const CGFloat kSnapStep = 0.025;     // normalised grid snap on drag end
static const CGFloat kMinScale = 0.6;
static const CGFloat kMaxScale = 1.75;
static const NSTimeInterval kMenuFadeDelay = 5.0;
static const CGFloat kMenuFadedAlpha = 0.15;

static CGRect FrameAtNormalizedCenter(CGRect safe, CGFloat nx, CGFloat ny, CGFloat w, CGFloat h) {
    return CGRectMake(CGRectGetMinX(safe) + nx * safe.size.width - w * 0.5,
                      CGRectGetMinY(safe) + ny * safe.size.height - h * 0.5, w, h);
}

@interface ZELDAPadOverlay ()
@property(nonatomic, strong) ZELDAPadSettings *settings;
@property(nonatomic) ZELDAPadButtonSet buttonSet;
@end

@implementation ZELDAPadOverlay {
    NSMutableArray<ZELDABubbleButton *> *_buttons;
    NSString *_gameId;  // which game is playing: the picture icons are per game
    // Move control: the floating compass rose (teal base with a lighter
    // thumb that follows the finger). The four arrow buttons are the
    // N/E/S/W indicators on the base; the thumb is purely visual — the
    // direction bits still come from the touch displacement.
    UIView *_dpadGroup;
    UIView *_dpadThumb;
    CAShapeLayer *_dpadThumbSpiral;
    ZELDABubbleButton *_dpadUp, *_dpadDown, *_dpadLeft, *_dpadRight;
    ZELDAGridView *_gridView;
    UIView *_editorBar;
    UILabel *_editorHint;
    UISlider *_sizeSlider;
    UISlider *_opacitySlider;
    UISwitch *_fixedDPadSwitch;
    // The bar's drag handle (top strip) and collapse button, plus the
    // small floating pill shown while the bar is collapsed. The bar is
    // draggable by its handle and collapsible so no button is ever
    // trapped underneath it; its position is saved per game with the
    // other layout (identifier "EditorBar").
    UIView *_editorBarHandle;
    UIButton *_editorBarCollapseButton;
    UIButton *_editorBarCollapsedButton;
    BOOL _editorBarCollapsed;
    BOOL _editorBarPositioned;           // the bar has a dragged/saved position
    CGPoint _editorBarCenterNormalized;  // normalised centre in the safe area
    UIButton *_menuButton;
    NSTimer *_menuFadeTimer;
    BOOL _menuOpen;
    BOOL _editing;
    uint32_t _inputMask;
    // Fast-forward (GBA set only): a small ⏩ button above the face
    // cluster. Held, not toggled — the game runs up to 4x while a
    // finger is on it. Not part of inputMask; the host reads
    // fastForwardHeld separately.
    ZELDABubbleButton *_ffButton;
    BOOL _fastForwardHeld;
    UITouch *_dpadTouch;
    CGPoint _dpadCenter;  // current D-pad centre (floating: where the thumb landed)
    UIView *_selected;
    CGFloat _pinchStartScale;
    // Racing games (GT2 now; GT3 + Colin McRae inherit): fixed arrow
    // pad + pedals, never the floating compass. _arrowPedalBits are
    // the A/B bits the up/down arrows contribute to the mask — kept
    // separate from the pedals' own bits so releasing one never
    // clears the other's hold (see setDPadDirections: / buttonUp:).
    BOOL _racingControls;
    uint32_t _arrowPedalBits;
}

- (instancetype)initWithGameId:(NSString *)gameId buttonSet:(ZELDAPadButtonSet)buttonSet {
    if ((self = [super initWithFrame:CGRectZero])) {
        _settings = [[ZELDAPadSettings alloc] initWithGameId:gameId];
        _gameId = [gameId copy];
        _buttonSet = buttonSet;
        _racingControls = ZELDAIsRacingGame(gameId.UTF8String);
        _arrowPedalBits = 0;
        _buttons = [NSMutableArray array];
        self.backgroundColor = UIColor.clearColor;
        [self buildControls];
    }
    return self;
}

- (void)dealloc {
    [_menuFadeTimer invalidate];
}

- (uint32_t)inputMask {
    return _inputMask;
}

- (BOOL)fastForwardHeld {
    return _fastForwardHeld;
}

- (UIButton *)menuButton {
    return _menuButton;
}

// The live item picture: the host calls this when the equipped item
// changes (ALTTP's Y button). setButtonIcon swaps the picture in
// place — the icon view is a subview, so it moves, resizes and fades
// with the button — and the label follows the picture.
- (void)setItemIcon:(ZELDAButtonIcon)icon {
    ZELDABubbleButton *button = [self buttonWithMask:ZELDAInputY];
    if (button == nil)
        return;
    [button setButtonIcon:icon];
    button.accessibilityLabel = ZELDAButtonIconAccessibilityLabel(icon);
}

- (BOOL)editing {
    return _editing;
}

// ---------------------------------------------------------------- build

- (ZELDABubbleButton *)addButton:(NSString *)label mask:(uint32_t)mask identifier:(NSString *)identifier {
    ZELDABubbleButton *button = [ZELDABubbleButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:label forState:UIControlStateNormal];
    [button setTitleColor:[ZELDALook titleColorForInputMask:mask] forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:18.0 weight:UIFontWeightBold];
    button.backgroundColor = [ZELDALook fillColorForInputMask:mask];
    button.layer.borderWidth = 2.0;
    button.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.36].CGColor;
    // X/Y are item slots: a dashed white ring, as in the reference.
    if (mask == ZELDAInputX || mask == ZELDAInputY) {
        CAShapeLayer *dashed = [CAShapeLayer layer];
        dashed.strokeColor = [UIColor whiteColor].CGColor;
        dashed.fillColor = UIColor.clearColor.CGColor;
        dashed.lineWidth = 2.0;
        dashed.lineDashPattern = @[@6, @4];
        dashed.zPosition = 10;
        [button.layer addSublayer:dashed];
        button.dashedOutline = dashed;
    }
    button.accessibilityLabel = label;
    button.accessibilityIdentifier = identifier;
    // Racing games: pedals and paddles, not bubbles — A is the tall
    // green gas pedal, B the tall red brake pedal, L/R the shift
    // paddles (see ZELDAPadLook.h). Start/Select stay text pills.
    // The touch area is the whole frame either way.
    if (_racingControls) {
        if (mask == ZELDAInputA || mask == ZELDAInputB)
            button.pedalStyle = YES;
        else if (mask == ZELDAInputL || mask == ZELDAInputR)
            button.paddleStyle = YES;
    }
    // Picture icons on the action buttons (see ZELDAButtonIcon.m for
    // the mapping): the sword on B, the item picture on the item-use
    // button. Start and Select keep their text labels (v0.1.5: the
    // user asked for the word "Start", not the II glyph). The picture
    // replaces the letter; other buttons keep their letters. The icon
    // is a subview, so it moves, resizes and fades with the button in
    // the editor too. Racing games keep letters on every button: a
    // sword on the brake pedal would be nonsense, and the pedals'
    // letters are the mapping.
    ZELDAButtonIcon icon = _racingControls ? ZELDAButtonIconNone
                                           : ZELDAButtonIconForGameButton(_gameId, mask);
    if (icon != ZELDAButtonIconNone) {
        [button setButtonIcon:icon];
        button.accessibilityLabel = ZELDAButtonIconAccessibilityLabel(icon);
    }
    [button addTarget:self action:@selector(buttonDown:) forControlEvents:UIControlEventTouchDown];
    [button addTarget:self action:@selector(buttonUp:)
     forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [_buttons addObject:button];
    [self addSubview:button];
    [self addEditGestures:button];
    return button;
}

- (void)buildControls {
    // Face buttons — only the ones in this game's button set. A game
    // never shows a button it cannot use: NES/GB games get A/B +
    // Start/Select, GBA adds L/R, SNES adds X/Y as well. Buttons not
    // in the set are never created, so they take no space, take no
    // touches, and never appear in the editor. The D-pad is always
    // built (every game steers with it). Its four directions are visual
    // buttons inside the D-pad group — the overlay tracks the D-pad touch
    // itself, so a finger can slide between directions.
    if (ZELDAPadButtonSetHasButton(_buttonSet, ZELDAInputA))
        [self addButton:@"A" mask:ZELDAInputA identifier:@"A"];
    if (ZELDAPadButtonSetHasButton(_buttonSet, ZELDAInputB))
        [self addButton:@"B" mask:ZELDAInputB identifier:@"B"];
    if (ZELDAPadButtonSetHasButton(_buttonSet, ZELDAInputX))
        [self addButton:@"X" mask:ZELDAInputX identifier:@"X"];
    if (ZELDAPadButtonSetHasButton(_buttonSet, ZELDAInputY))
        [self addButton:@"Y" mask:ZELDAInputY identifier:@"Y"];
    if (ZELDAPadButtonSetHasButton(_buttonSet, ZELDAInputStart))
        [self addButton:@"Start" mask:ZELDAInputStart identifier:@"Start"];
    if (ZELDAPadButtonSetHasButton(_buttonSet, ZELDAInputSelect))
        [self addButton:@"Select" mask:ZELDAInputSelect identifier:@"Select"];
    if (ZELDAPadButtonSetHasButton(_buttonSet, ZELDAInputL))
        [self addButton:@"L" mask:ZELDAInputL identifier:@"L"];
    if (ZELDAPadButtonSetHasButton(_buttonSet, ZELDAInputR))
        [self addButton:@"R" mask:ZELDAInputR identifier:@"R"];
    // Fast-forward: GBA only (Minish Cap). A plain button, not an
    // input-mask button — it sets fastForwardHeld while held, and
    // the host drives FrontendSetFastForward from it. Racing games
    // share the GBA set but have no fast-forward (the host never
    // reads it for them), so they do not get the button.
    if (_buttonSet == ZELDAPadButtonSetGBA && !_racingControls)
        [self addFastForwardButton];

    _dpadGroup = [UIView new];
    _dpadGroup.accessibilityLabel = @"D-pad";
    _dpadGroup.accessibilityIdentifier = @"DPad";
    // Racing: a dark fixed base for the four arrows, always in place
    // at the bottom-left — no compass, no thumb. The other games keep
    // the teal compass rose (floating by default).
    _dpadGroup.backgroundColor = _racingControls ? [UIColor colorWithWhite:0.16 alpha:0.92]
                                                  : [ZELDALook colorTeal];
    _dpadGroup.layer.cornerRadius = 14.0;
    _dpadGroup.hidden = !_racingControls;  // floating: hidden until the thumb lands
    _dpadGroup.userInteractionEnabled = NO;
    [self addSubview:_dpadGroup];
    [self addEditGestures:_dpadGroup];

    _dpadUp = [self dpadVisualButton:@"▲" mask:ZELDAInputUp identifier:@"D_U"];
    _dpadDown = [self dpadVisualButton:@"▼" mask:ZELDAInputDown identifier:@"D_D"];
    _dpadLeft = [self dpadVisualButton:@"◀" mask:ZELDAInputLeft identifier:@"D_L"];
    _dpadRight = [self dpadVisualButton:@"▶" mask:ZELDAInputRight identifier:@"D_R"];

    if (_racingControls) {
        // No thumb on the racing pad: the arrows ARE the control, and
        // a finger presses them directly (see touchesBegan:). The
        // thumb stays nil; every _dpadThumb message below is nil-safe.
        _dpadThumb = nil;
        _dpadThumbSpiral = nil;
    } else {
    // The compass thumb: a lighter teal disc with a white spiral,
    // centred on the base; it follows the steering finger (purely
    // visual — the direction bits still come from the displacement).
    _dpadThumb = [[UIView alloc] initWithFrame:CGRectZero];
    _dpadThumb.backgroundColor = [ZELDALook colorTealLight];
    _dpadThumb.userInteractionEnabled = NO;
    [_dpadGroup addSubview:_dpadThumb];
    _dpadThumbSpiral = [CAShapeLayer layer];
    _dpadThumbSpiral.fillColor = UIColor.clearColor.CGColor;
    _dpadThumbSpiral.strokeColor = UIColor.whiteColor.CGColor;
    _dpadThumbSpiral.lineWidth = 2.0;
    _dpadThumbSpiral.lineCap = kCALineCapRound;
    [_dpadThumb.layer addSublayer:_dpadThumbSpiral];
    }

    _gridView = [[ZELDAGridView alloc] initWithFrame:CGRectZero];
    _gridView.hidden = YES;
    [self addSubview:_gridView];

    _menuButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_menuButton setTitle:@"⋯" forState:UIControlStateNormal];
    _menuButton.titleLabel.font = [UIFont systemFontOfSize:26.0 weight:UIFontWeightBold];
    [_menuButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    _menuButton.backgroundColor = [UIColor colorWithWhite:0.15 alpha:0.6];
    _menuButton.layer.cornerRadius = 20.0;
    _menuButton.accessibilityLabel = @"Menu";
    [_menuButton addTarget:self action:@selector(noteTouchActivity) forControlEvents:UIControlEventTouchDown];
    [self addSubview:_menuButton];

    [self buildEditorBar];
    [self noteTouchActivity];
}

- (ZELDABubbleButton *)dpadVisualButton:(NSString *)label mask:(uint32_t)mask identifier:(NSString *)identifier {
    ZELDABubbleButton *button = [ZELDABubbleButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:label forState:UIControlStateNormal];
    // Compass-rose arrows: plain white triangles on the teal base, no
    // fill and no rim of their own (the base is the disc).
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:22.0 weight:UIFontWeightBold];
    button.backgroundColor = UIColor.clearColor;
    button.layer.borderWidth = 0.0;
    button.accessibilityLabel = label;
    button.accessibilityIdentifier = identifier;
    button.userInteractionEnabled = NO;  // visual only; the overlay tracks the D-pad
    [_dpadGroup addSubview:button];
    return button;
}

- (ZELDABubbleButton *)addFastForwardButton {
    _ffButton = [ZELDABubbleButton buttonWithType:UIButtonTypeSystem];
    [_ffButton setTitle:@"⏩" forState:UIControlStateNormal];
    [_ffButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    _ffButton.titleLabel.font = [UIFont systemFontOfSize:18.0 weight:UIFontWeightBold];
    _ffButton.backgroundColor = [ZELDALook colorGrey];
    _ffButton.layer.borderWidth = 2.0;
    _ffButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.36].CGColor;
    _ffButton.accessibilityLabel = @"Fast-forward";
    _ffButton.accessibilityIdentifier = @"FF";
    [_ffButton addTarget:self action:@selector(ffDown:) forControlEvents:UIControlEventTouchDown];
    [_ffButton addTarget:self action:@selector(ffUp:)
        forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [self addSubview:_ffButton];
    [self addEditGestures:_ffButton];
    return _ffButton;
}

- (ZELDABubbleButton *)buttonWithMask:(uint32_t)mask {
    for (ZELDABubbleButton *button in _buttons)
        if ([button.accessibilityIdentifier isEqualToString:[self identifierForMask:mask]])
            return button;
    return nil;
}

- (NSString *)identifierForMask:(uint32_t)mask {
    if (mask == ZELDAInputA) return @"A";
    if (mask == ZELDAInputB) return @"B";
    if (mask == ZELDAInputX) return @"X";
    if (mask == ZELDAInputY) return @"Y";
    if (mask == ZELDAInputStart) return @"Start";
    if (mask == ZELDAInputSelect) return @"Select";
    if (mask == ZELDAInputL) return @"L";
    if (mask == ZELDAInputR) return @"R";
    return @"";
}

// ---------------------------------------------------------------- editor bar

- (UIButton *)editorBarButton:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.backgroundColor = [UIColor colorWithWhite:0.25 alpha:0.9];
    button.layer.cornerRadius = 8.0;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [_editorBar addSubview:button];
    return button;
}

- (void)buildEditorBar {
    _editorBar = [[UIView alloc] initWithFrame:CGRectZero];
    _editorBar.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.92];
    _editorBar.layer.cornerRadius = 12.0;
    _editorBar.hidden = YES;
    [self addSubview:_editorBar];

    // Drag handle: the top strip of the bar. Dragging it moves the
    // whole bar, so a button trapped underneath it can always be
    // reached. The "Hide" button collapses the bar to a small floating
    // pill (also draggable) instead.
    _editorBarHandle = [[UIView alloc] initWithFrame:CGRectZero];
    _editorBarHandle.backgroundColor = [UIColor colorWithWhite:0.22 alpha:1.0];
    _editorBarHandle.layer.cornerRadius = 8.0;
    [_editorBar addSubview:_editorBarHandle];
    UILabel *grip = [[UILabel alloc] initWithFrame:CGRectZero];
    grip.text = @"≡  Drag to move the bar";
    grip.textColor = [UIColor colorWithWhite:0.85 alpha:1.0];
    grip.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    grip.textAlignment = NSTextAlignmentCenter;
    [_editorBarHandle addSubview:grip];
    UIPanGestureRecognizer *barDrag = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                              action:@selector(editorBarDragged:)];
    [_editorBarHandle addGestureRecognizer:barDrag];
    _editorBarCollapseButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_editorBarCollapseButton setTitle:@"⌄ Hide" forState:UIControlStateNormal];
    _editorBarCollapseButton.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    [_editorBarCollapseButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    [_editorBarCollapseButton addTarget:self action:@selector(toggleEditorBarCollapsed)
                       forControlEvents:UIControlEventTouchUpInside];
    [_editorBarHandle addSubview:_editorBarCollapseButton];

    // The pill shown while the bar is collapsed: tapping it brings the
    // bar back; dragging it moves it out of the way like the bar.
    _editorBarCollapsedButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_editorBarCollapsedButton setTitle:@"☰ Edit bar" forState:UIControlStateNormal];
    _editorBarCollapsedButton.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    [_editorBarCollapsedButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    _editorBarCollapsedButton.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.92];
    _editorBarCollapsedButton.layer.cornerRadius = 16.0;
    _editorBarCollapsedButton.hidden = YES;
    [_editorBarCollapsedButton addTarget:self action:@selector(toggleEditorBarCollapsed)
                        forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *pillDrag = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                               action:@selector(editorBarPillDragged:)];
    [_editorBarCollapsedButton addGestureRecognizer:pillDrag];
    [self addSubview:_editorBarCollapsedButton];

    _editorHint = [[UILabel alloc] initWithFrame:CGRectZero];
    _editorHint.text = @"Drag to move · pinch to resize · trash removes · + restores";
    _editorHint.textColor = UIColor.whiteColor;
    _editorHint.font = [UIFont systemFontOfSize:13.0];
    _editorHint.textAlignment = NSTextAlignmentCenter;
    [_editorBar addSubview:_editorHint];

    _sizeSlider = [[UISlider alloc] initWithFrame:CGRectZero];
    _sizeSlider.minimumValue = (float)kMinScale;
    _sizeSlider.maximumValue = (float)kMaxScale;
    _sizeSlider.value = 1.0f;
    _sizeSlider.enabled = NO;
    [_sizeSlider addTarget:self action:@selector(selectedSizeChanged:) forControlEvents:UIControlEventValueChanged];
    [_editorBar addSubview:_sizeSlider];

    _opacitySlider = [[UISlider alloc] initWithFrame:CGRectZero];
    _opacitySlider.minimumValue = 0.15f;
    _opacitySlider.maximumValue = 1.0f;
    _opacitySlider.value = (float)self.settings.opacity;
    [_opacitySlider addTarget:self action:@selector(opacityChanged:) forControlEvents:UIControlEventValueChanged];
    [_editorBar addSubview:_opacitySlider];

    _fixedDPadSwitch = [[UISwitch alloc] initWithFrame:CGRectZero];
    _fixedDPadSwitch.on = self.settings.fixedDPad;
    if (_racingControls) {
        // The racing pad is fixed by definition (bottom-left, always
        // in place) — the switch has nothing to switch, so it stays
        // on and disabled. dpadIsFixed answers YES for racing
        // regardless of the saved setting.
        _fixedDPadSwitch.on = YES;
        _fixedDPadSwitch.enabled = NO;
    }
    [_fixedDPadSwitch addTarget:self action:@selector(fixedDPadChanged:) forControlEvents:UIControlEventValueChanged];
    [_editorBar addSubview:_fixedDPadSwitch];

    UILabel *sizeLabel = [self editorBarLabel:@"Size"];
    UILabel *opacityLabel = [self editorBarLabel:@"Opacity"];
    UILabel *fixedLabel = [self editorBarLabel:@"Fixed D-pad"];
    [self layoutEditorBarLabels:sizeLabel opacityLabel:opacityLabel fixedLabel:fixedLabel];

    [self editorBarButton:@"Done" action:@selector(editorDone)];
    [self editorBarButton:@"🗑 Remove" action:@selector(removeSelectedControl)];
    [self editorBarButton:@"+ Restore" action:@selector(restoreRemovedControls)];
    [self editorBarButton:@"Grid" action:@selector(toggleEditorGrid)];
    [self editorBarButton:@"↺ Reset" action:@selector(resetLayout)];
}

- (UILabel *)editorBarLabel:(NSString *)text {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.text = text;
    label.textColor = UIColor.whiteColor;
    label.font = [UIFont systemFontOfSize:13.0];
    [_editorBar addSubview:label];
    return label;
}

- (void)layoutEditorBarLabels:(UILabel *)sizeLabel opacityLabel:(UILabel *)opacityLabel fixedLabel:(UILabel *)fixedLabel {
    // Laid out in layoutSubviews via tags; kept simple: the bar arranges
    // its subviews by type there.
    sizeLabel.tag = 101;
    opacityLabel.tag = 102;
    fixedLabel.tag = 103;
}

// ---------------------------------------------------------------- input

// The racing pad is fixed by definition; the other games honour the
// editor's Fixed D-pad switch.
- (BOOL)dpadIsFixed {
    return _racingControls || self.settings.fixedDPad;
}

- (void)buttonDown:(ZELDABubbleButton *)button {
    if (_editing)
        return;
    [self noteTouchActivity];
    uint32_t mask = [self maskForIdentifier:button.accessibilityIdentifier];
    _inputMask |= mask;
    button.transform = CGAffineTransformMakeScale(0.92, 0.92);
}

- (void)buttonUp:(ZELDABubbleButton *)button {
    if (_editing)
        return;
    uint32_t mask = [self maskForIdentifier:button.accessibilityIdentifier];
    _inputMask &= ~mask;
    // The up/down arrows hold their pedal bits independently of the
    // pedals (racing): releasing a pedal must not clear an arrow's
    // hold on the same bit, so the arrow bits go back in.
    _inputMask |= _arrowPedalBits;
    button.transform = CGAffineTransformIdentity;
}

// Fast-forward: held, not toggled. While a finger is on ⏩ the
// game runs up to 4x; lifting it returns to normal speed.
- (void)ffDown:(ZELDABubbleButton *)button {
    if (_editing)
        return;
    [self noteTouchActivity];
    _fastForwardHeld = YES;
    button.transform = CGAffineTransformMakeScale(0.92, 0.92);
}

- (void)ffUp:(ZELDABubbleButton *)button {
    if (_editing)
        return;
    _fastForwardHeld = NO;
    button.transform = CGAffineTransformIdentity;
}

- (uint32_t)maskForIdentifier:(NSString *)identifier {
    if ([identifier isEqualToString:@"A"]) return ZELDAInputA;
    if ([identifier isEqualToString:@"B"]) return ZELDAInputB;
    if ([identifier isEqualToString:@"X"]) return ZELDAInputX;
    if ([identifier isEqualToString:@"Y"]) return ZELDAInputY;
    if ([identifier isEqualToString:@"Start"]) return ZELDAInputStart;
    if ([identifier isEqualToString:@"Select"]) return ZELDAInputSelect;
    if ([identifier isEqualToString:@"L"]) return ZELDAInputL;
    if ([identifier isEqualToString:@"R"]) return ZELDAInputR;
    return 0;
}

- (void)clearTouchInput {
    _inputMask = 0;
    _arrowPedalBits = 0;
    _dpadTouch = nil;
    [self setDPadDirections:0];
    // The thumb springs back to the centre of the base (nil on the
    // racing pad — no thumb there, and the message is nil-safe).
    _dpadThumb.center = CGPointMake(_dpadGroup.bounds.size.width * 0.5, _dpadGroup.bounds.size.height * 0.5);
    for (ZELDABubbleButton *button in _buttons)
        button.transform = CGAffineTransformIdentity;
    _fastForwardHeld = NO;
    _ffButton.transform = CGAffineTransformIdentity;
    if (![self dpadIsFixed] && !_editing)
        _dpadGroup.hidden = YES;
}

- (void)setDPadDirections:(uint32_t)directions {
    // Racing: the up/down arrows drive the pedals too — up adds A
    // (accelerate), down adds B (brake) — OR'd into the same mask the
    // pedals write, so holding up and the B pedal reads as A+B (nitro
    // in GT2), and up+A is just A. The arrow bits are tracked apart
    // from the pedals' own bits so releasing an arrow never clears a
    // pedal the finger is still holding, and vice versa (buttonUp:).
    uint32_t arrowPedals = 0;
    if (_racingControls) {
        if (directions & ZELDAInputUp) arrowPedals |= ZELDAInputA;
        if (directions & ZELDAInputDown) arrowPedals |= ZELDAInputB;
    }
    _inputMask = (_inputMask & ~ZELDAInputDirections & ~_arrowPedalBits)
               | directions | arrowPedals;
    _arrowPedalBits = arrowPedals;
    _dpadUp.highlighted = (directions & ZELDAInputUp) != 0;
    _dpadDown.highlighted = (directions & ZELDAInputDown) != 0;
    _dpadLeft.highlighted = (directions & ZELDAInputLeft) != 0;
    _dpadRight.highlighted = (directions & ZELDAInputRight) != 0;
}

// 8-way sector from a displacement off the D-pad centre. UIKit y is
// down, so up is -dy; sectors are 45° wide, rotated 22.5°.
- (uint32_t)directionsForVector:(CGPoint)v {
    if (hypot(v.x, v.y) < kDPadDeadZone)
        return 0;
    double angle = atan2(-v.y, v.x) * 180.0 / M_PI;  // 0 = right, 90 = up
    int sector = (int)lround(angle / 45.0);
    sector = ((sector % 8) + 8) % 8;
    switch (sector) {
        case 0: return ZELDAInputRight;
        case 1: return ZELDAInputUp | ZELDAInputRight;
        case 2: return ZELDAInputUp;
        case 3: return ZELDAInputUp | ZELDAInputLeft;
        case 4: return ZELDAInputLeft;
        case 5: return ZELDAInputDown | ZELDAInputLeft;
        case 6: return ZELDAInputDown;
        case 7: return ZELDAInputDown | ZELDAInputRight;
    }
    return 0;
}

// Racing arrow pad: the touch point picks one of the four arrow
// cells in the 3x3 grid (up top-centre, down bottom-centre, left
// middle-left, right middle-right). The centre cell and the corners
// are neutral — the pad is 4-way only, no diagonals — and sliding
// the finger across cells steers live. Called for every move while
// the arrow touch is down.
- (void)updateRacingDPadForTouch:(UITouch *)touch {
    CGPoint p = [touch locationInView:_dpadGroup];
    CGFloat w = _dpadGroup.bounds.size.width;
    CGFloat h = _dpadGroup.bounds.size.height;
    if (w <= 0 || h <= 0) {
        [self setDPadDirections:0];
        return;
    }
    NSInteger col = (NSInteger)(p.x / (w / 3.0));
    NSInteger row = (NSInteger)(p.y / (h / 3.0));
    uint32_t directions = 0;
    if (col == 1 && row == 0) directions = ZELDAInputUp;
    else if (col == 1 && row == 2) directions = ZELDAInputDown;
    else if (col == 0 && row == 1) directions = ZELDAInputLeft;
    else if (col == 2 && row == 1) directions = ZELDAInputRight;
    [self setDPadDirections:directions];
}

- (void)updateDPadForTouch:(UITouch *)touch {
    CGPoint p = [touch locationInView:self];
    CGPoint v = CGPointMake(p.x - _dpadCenter.x, p.y - _dpadCenter.y);
    [self setDPadDirections:[self directionsForVector:v]];
    // The thumb follows the finger, clamped inside the base.
    CGFloat w = _dpadGroup.bounds.size.width;
    CGFloat maxR = w * 0.5 - _dpadThumb.bounds.size.width * 0.5;
    CGFloat len = hypot(v.x, v.y);
    CGFloat scale = len > maxR && len > 0 ? maxR / len : 1.0;
    _dpadThumb.center = CGPointMake(w * 0.5 + v.x * scale, w * 0.5 + v.y * scale);
}

// ---------------------------------------------------------------- touch routing

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (_editing)
        return hit;
    if (hit != self)
        return hit;  // a button, the menu button, or the editor bar
    // Empty space: the left half (and the fixed D-pad's bounds) belong to
    // the D-pad; the right half passes through to the game view.
    if (point.x < CGRectGetMidX(self.bounds) || CGRectContainsPoint(_dpadGroup.frame, point))
        return self;
    return nil;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (_editing)
        return;
    [self noteTouchActivity];
    for (UITouch *touch in touches) {
        if (_dpadTouch != nil)
            break;
        CGPoint p = [touch locationInView:self];
        BOOL track = NO;
        if ([self dpadIsFixed]) {
            // Fixed: only touches inside the pinned D-pad steer it.
            // (Racing is always fixed: the arrow pad sits
            // bottom-left and only its own cells steer.)
            track = CGRectContainsPoint(_dpadGroup.frame, p);
        } else {
            // Floating: any touch on the left half summons the D-pad.
            track = p.x < CGRectGetMidX(self.bounds);
        }
        if (!track)
            continue;
        _dpadTouch = touch;
        if (_racingControls) {
            _dpadCenter = _dpadGroup.center;
            [self updateRacingDPadForTouch:touch];
        } else if (![self dpadIsFixed]) {
            // Floating: the D-pad appears where the thumb landed.
            _dpadCenter = p;
            CGFloat hw = _dpadGroup.bounds.size.width * 0.5;
            CGFloat hh = _dpadGroup.bounds.size.height * 0.5;
            CGRect safe = [self safeArea];
            _dpadGroup.center = CGPointMake(
                MAX(CGRectGetMinX(safe) + hw, MIN(CGRectGetMaxX(safe) - hw, p.x)),
                MAX(CGRectGetMinY(safe) + hh, MIN(CGRectGetMaxY(safe) - hh, p.y)));
            _dpadGroup.hidden = NO;
            [self layoutDPadButtons];
            [self updateDPadForTouch:touch];
        } else {
            _dpadCenter = _dpadGroup.center;
            [self updateDPadForTouch:touch];
        }
    }
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (_editing)
        return;
    for (UITouch *touch in touches) {
        if (touch == _dpadTouch) {
            [self noteTouchActivity];
            if (_racingControls)
                [self updateRacingDPadForTouch:touch];
            else
                [self updateDPadForTouch:touch];
        }
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self endDPadTouches:touches];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self endDPadTouches:touches];
}

- (void)endDPadTouches:(NSSet<UITouch *> *)touches {
    if (_editing)
        return;
    for (UITouch *touch in touches) {
        if (touch == _dpadTouch) {
            _dpadTouch = nil;
            [self setDPadDirections:0];
            _dpadThumb.center = CGPointMake(_dpadGroup.bounds.size.width * 0.5,
                                            _dpadGroup.bounds.size.height * 0.5);
            if (![self dpadIsFixed])
                _dpadGroup.hidden = YES;
        }
    }
}

// ---------------------------------------------------------------- layout

- (CGRect)safeArea {
    UIEdgeInsets insets = self.safeAreaInsets;
    return UIEdgeInsetsInsetRect(self.bounds, insets);
}

// Sparse persistence: a control with no saved position keeps its
// form-factor default, and a saved centre is clamped into the safe area.
- (void)place:(UIView *)control identifier:(NSString *)identifier defaultFrame:(CGRect)frame {
    double savedScale = [self.settings savedScaleForIdentifier:identifier];
    double individual = savedScale != 0 ? MAX(kMinScale, MIN(kMaxScale, savedScale)) : 1.0;
    control.bounds = CGRectMake(0, 0, frame.size.width * individual, frame.size.height * individual);
    NSString *saved = [self.settings savedOriginForIdentifier:identifier];
    CGRect safe = [self safeArea];
    CGPoint center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    if (saved != nil) {
        CGPoint n = CGPointFromString(saved);
        center = CGPointMake(CGRectGetMinX(safe) + MAX(0.0, MIN(1.0, n.x)) * safe.size.width,
                             CGRectGetMinY(safe) + MAX(0.0, MIN(1.0, n.y)) * safe.size.height);
    }
    CGFloat hw = MIN(control.bounds.size.width * 0.5, safe.size.width * 0.5);
    CGFloat hh = MIN(control.bounds.size.height * 0.5, safe.size.height * 0.5);
    center.x = MAX(CGRectGetMinX(safe) + hw, MIN(CGRectGetMaxX(safe) - hw, center.x));
    center.y = MAX(CGRectGetMinY(safe) + hh, MIN(CGRectGetMaxY(safe) - hh, center.y));
    control.center = center;
}

- (void)layoutDPadButtons {
    // The arrows live in group-local coordinates now, so the teal disc
    // (the group itself) lines up with them.
    CGFloat w = _dpadGroup.bounds.size.width;
    CGFloat cell = w / 3.0;
    CGPoint centre = CGPointMake(w * 0.5, w * 0.5);
    const struct { ZELDABubbleButton *button; CGFloat x, y; } cells[] = {
        {_dpadUp, 0, -1}, {_dpadDown, 0, 1}, {_dpadLeft, -1, 0}, {_dpadRight, 1, 0},
    };
    for (const auto &cellInfo : cells) {
        cellInfo.button.bounds = CGRectMake(0, 0, cell, cell);
        cellInfo.button.center = CGPointMake(centre.x + cellInfo.x * cell, centre.y + cellInfo.y * cell);
    }
    for (ZELDABubbleButton *button in @[_dpadUp, _dpadDown, _dpadLeft, _dpadRight])
        button.layer.cornerRadius = cell * 0.5;
    // The base is a disc, and the thumb rests centred on it until a
    // finger steers it. The racing pad is a rounded square with no
    // thumb — the arrows are the control.
    if (_racingControls) {
        _dpadGroup.layer.cornerRadius = 14.0;
        return;
    }
    _dpadGroup.layer.cornerRadius = w * 0.5;
    CGFloat thumbSide = w * 0.34;
    _dpadThumb.bounds = CGRectMake(0, 0, thumbSide, thumbSide);
    _dpadThumb.layer.cornerRadius = thumbSide * 0.5;
    if (_dpadTouch == nil)
        _dpadThumb.center = centre;
    _dpadThumbSpiral.frame = _dpadThumb.bounds;
    _dpadThumbSpiral.path = [self spiralPathInRect:_dpadThumb.bounds].CGPath;
}

// A white spiral for the compass thumb (Wind Waker reference).
- (UIBezierPath *)spiralPathInRect:(CGRect)rect {
    UIBezierPath *path = [UIBezierPath bezierPath];
    CGPoint c = CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect));
    CGFloat maxR = MIN(rect.size.width, rect.size.height) * 0.36;
    const double turns = 2.5;
    const double steps = 60.0;
    for (double i = 0; i <= steps; i++) {
        double t = i / steps * turns * 2.0 * M_PI;
        double r = 1.0 + (maxR - 1.0) * (i / steps);
        CGPoint p = CGPointMake(c.x + r * cos(t), c.y + r * sin(t));
        if (i == 0)
            [path moveToPoint:p];
        else
            [path addLineToPoint:p];
    }
    return path;
}

// Place one face button at its default (or saved) spot; a button not
// in this game's set was never created, so there is nothing to place.
- (void)placeButtonWithMask:(uint32_t)mask identifier:(NSString *)identifier defaultFrame:(CGRect)frame {
    ZELDABubbleButton *button = [self buttonWithMask:mask];
    if (button == nil)
        return;
    [self place:button identifier:identifier defaultFrame:frame];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect safe = [self safeArea];
    CGFloat w = safe.size.width, h = safe.size.height;
    (void)w; (void)h;
    // Defaults are landscape positions (the game screen is landscape).
    // Sizes are in points; the per-control saved scale multiplies them.
    // Racing: A/B are tall pedals on the right — gas (A) rightmost,
    // brake (B) to its left, like real pedals — and L/R are wide
    // shift paddles at the top corners. The other games keep the
    // bubble positions. Hit targets never shrink: the pedals are
    // taller than the bubbles they replace.
    if (_racingControls) {
        [self placeButtonWithMask:ZELDAInputA identifier:@"A"
            defaultFrame:FrameAtNormalizedCenter(safe, 0.93, 0.70, 60, 116)];
        [self placeButtonWithMask:ZELDAInputB identifier:@"B"
            defaultFrame:FrameAtNormalizedCenter(safe, 0.845, 0.72, 56, 104)];
    } else {
        [self placeButtonWithMask:ZELDAInputA identifier:@"A"
            defaultFrame:FrameAtNormalizedCenter(safe, 0.905, 0.72, 64, 64)];
        [self placeButtonWithMask:ZELDAInputB identifier:@"B"
            defaultFrame:FrameAtNormalizedCenter(safe, 0.825, 0.83, 56, 56)];
    }
    [self placeButtonWithMask:ZELDAInputX identifier:@"X"
        defaultFrame:FrameAtNormalizedCenter(safe, 0.875, 0.55, 52, 52)];
    [self placeButtonWithMask:ZELDAInputY identifier:@"Y"
        defaultFrame:FrameAtNormalizedCenter(safe, 0.795, 0.63, 52, 52)];
    [self placeButtonWithMask:ZELDAInputStart identifier:@"Start"
        defaultFrame:FrameAtNormalizedCenter(safe, 0.58, 0.08, 84, 30)];
    [self placeButtonWithMask:ZELDAInputSelect identifier:@"Select"
        defaultFrame:FrameAtNormalizedCenter(safe, 0.42, 0.08, 84, 30)];
    if (_racingControls) {
        [self placeButtonWithMask:ZELDAInputL identifier:@"L"
            defaultFrame:FrameAtNormalizedCenter(safe, 0.06, 0.07, 64, 30)];
        [self placeButtonWithMask:ZELDAInputR identifier:@"R"
            defaultFrame:FrameAtNormalizedCenter(safe, 0.94, 0.07, 64, 30)];
    } else {
        [self placeButtonWithMask:ZELDAInputL identifier:@"L"
            defaultFrame:FrameAtNormalizedCenter(safe, 0.06, 0.07, 56, 28)];
        [self placeButtonWithMask:ZELDAInputR identifier:@"R"
            defaultFrame:FrameAtNormalizedCenter(safe, 0.94, 0.07, 56, 28)];
    }
    // Fast-forward: top-right of the button cluster, above A/X and
    // clear of R and the ⋯ menu. GBA only; nil for other games.
    if (_ffButton != nil)
        [self place:_ffButton identifier:@"FF"
            defaultFrame:FrameAtNormalizedCenter(safe, 0.955, 0.40, 44, 44)];
    // Don't re-place the D-pad mid-touch: in floating mode its position
    // is the thumb's landing spot, not its saved/default spot.
    if (_dpadTouch == nil)
        [self place:_dpadGroup identifier:@"DPad"
            defaultFrame:FrameAtNormalizedCenter(safe, 0.10, 0.68, 132, 132)];
    [self layoutDPadButtons];

    for (ZELDABubbleButton *button in _buttons)
        button.layer.cornerRadius = MIN(button.bounds.size.width, button.bounds.size.height) * 0.5;
    if (_ffButton != nil)
        _ffButton.layer.cornerRadius = MIN(_ffButton.bounds.size.width, _ffButton.bounds.size.height) * 0.5;

    _gridView.frame = self.bounds;
    _menuButton.frame = CGRectMake(CGRectGetMaxX(safe) - 40.0 - 12.0, CGRectGetMinY(safe) + 12.0, 40.0, 40.0);
    // The editor bar: default is centred near the bottom, but a dragged
    // or saved position wins — layout passes must never snap it back,
    // or dragging it would be pointless.
    CGFloat editorWidth = MIN(560.0, CGRectGetWidth(safe) - 24.0);
    CGFloat editorHeight = 132.0;
    CGRect editorFrame;
    if (_editorBarPositioned) {
        editorFrame = CGRectMake(CGRectGetMinX(safe) + _editorBarCenterNormalized.x * safe.size.width - editorWidth * 0.5,
                                 CGRectGetMinY(safe) + _editorBarCenterNormalized.y * safe.size.height - editorHeight * 0.5,
                                 editorWidth, editorHeight);
    } else {
        editorFrame = CGRectMake(CGRectGetMidX(safe) - editorWidth * 0.5,
                                 CGRectGetMaxY(safe) - editorHeight - 12.0, editorWidth, editorHeight);
    }
    _editorBar.frame = [self clampedEditorBarFrame:editorFrame inSafe:safe];
    [self layoutEditorBar];
    // The collapsed pill sits where the bar is, so it is easy to find.
    _editorBarCollapsedButton.frame = CGRectMake(
        MAX(CGRectGetMinX(safe), MIN(CGRectGetMaxX(safe) - 120.0, _editorBar.center.x - 60.0)),
        MAX(CGRectGetMinY(safe), MIN(CGRectGetMaxY(safe) - 36.0, _editorBar.center.y - 18.0)),
        120.0, 36.0);
    // The floating D-pad follows its touch; the fixed one follows its place.
    if (_dpadTouch == nil) {
        if ([self dpadIsFixed])
            _dpadCenter = _dpadGroup.center;
        else if (!_editing)
            _dpadGroup.hidden = YES;
    }
    [self updateAppearance];
}

// Clamp a bar frame to the safe area, and keep it off the ⋯ menu
// button: the bar must never cover the menu, so when it would overlap,
// it is pushed below the menu button (or above it when there is no
// room below).
- (CGRect)clampedEditorBarFrame:(CGRect)frame inSafe:(CGRect)safe {
    CGFloat w = MIN(frame.size.width, safe.size.width);
    CGFloat h = MIN(frame.size.height, safe.size.height);
    CGFloat x = MAX(CGRectGetMinX(safe), MIN(CGRectGetMaxX(safe) - w, frame.origin.x));
    CGFloat y = MAX(CGRectGetMinY(safe), MIN(CGRectGetMaxY(safe) - h, frame.origin.y));
    CGRect out = CGRectMake(x, y, w, h);
    if (CGRectIntersectsRect(out, _menuButton.frame)) {
        CGFloat below = CGRectGetMaxY(_menuButton.frame) + 8.0;
        if (below + h <= CGRectGetMaxY(safe)) {
            out.origin.y = below;
        } else {
            out.origin.y = MAX(CGRectGetMinY(safe), CGRectGetMinY(_menuButton.frame) - 8.0 - h);
        }
    }
    return out;
}

- (void)layoutEditorBar {
    CGFloat pad = 10.0;
    // Row 0: the drag handle strip (grip label + Hide button).
    _editorBarHandle.frame = CGRectMake(0.0, 0.0, _editorBar.bounds.size.width, 24.0);
    for (UIView *v in _editorBarHandle.subviews) {
        if ([v isKindOfClass:UILabel.class])
            v.frame = CGRectMake(8.0, 0.0, _editorBarHandle.bounds.size.width - 96.0, 24.0);
        else if ([v isKindOfClass:UIButton.class])
            v.frame = CGRectMake(_editorBarHandle.bounds.size.width - 84.0, 2.0, 76.0, 20.0);
    }
    // Row 1: the five bar buttons, below the handle.
    CGFloat bw = (_editorBar.bounds.size.width - pad * 2 - 4 * 8.0) / 5.0;
    CGFloat y = 24.0 + 8.0;
    NSArray<UIButton *> *barButtons = [self editorBarButtons];
    for (NSUInteger i = 0; i < barButtons.count; i++) {
        barButtons[i].frame = CGRectMake(pad + i * (bw + 8.0), y, bw, 30.0);
    }
    // Row 2: Size slider, Opacity slider, Fixed D-pad switch.
    CGFloat row2 = y + 38.0;
    CGFloat labelW = 52.0, sliderW = 120.0;
    UILabel *sizeLabel = [self editorBarLabelWithTag:101];
    UILabel *opacityLabel = [self editorBarLabelWithTag:102];
    UILabel *fixedLabel = [self editorBarLabelWithTag:103];
    sizeLabel.frame = CGRectMake(pad, row2, labelW, 28.0);
    _sizeSlider.frame = CGRectMake(pad + labelW, row2, sliderW, 28.0);
    opacityLabel.frame = CGRectMake(pad + labelW + sliderW + 12.0, row2, labelW + 8.0, 28.0);
    _opacitySlider.frame = CGRectMake(pad + labelW * 2 + sliderW + 20.0, row2, sliderW, 28.0);
    fixedLabel.frame = CGRectMake(pad, row2 + 30.0, 92.0, 28.0);
    _fixedDPadSwitch.frame = CGRectMake(pad + 96.0, row2 + 30.0, 51.0, 28.0);
    _editorHint.frame = CGRectMake(pad + 160.0, row2 + 30.0,
                                   _editorBar.bounds.size.width - pad - 160.0, 28.0);
}

- (NSArray<UIButton *> *)editorBarButtons {
    NSMutableArray<UIButton *> *found = [NSMutableArray array];
    for (UIView *v in _editorBar.subviews)
        if ([v isKindOfClass:UIButton.class])
            [found addObject:(UIButton *)v];
    return found;
}

- (UILabel *)editorBarLabelWithTag:(NSInteger)tag {
    for (UIView *v in _editorBar.subviews)
        if ([v isKindOfClass:UILabel.class] && v.tag == tag)
            return (UILabel *)v;
    return nil;
}

// ---------------------------------------------------------------- appearance

- (BOOL)isDPadButton:(UIView *)view {
    return view == _dpadUp || view == _dpadDown || view == _dpadLeft || view == _dpadRight;
}

- (void)updateAppearance {
    CGFloat alpha = _editing ? 1.0 : self.settings.opacity;
    NSSet<NSString *> *removed = [self.settings removedIdentifiers];
    for (UIView *control in [self gameplayControls]) {
        BOOL extraHidden = NO;
        if (control.accessibilityIdentifier.length > 0 && [removed containsObject:control.accessibilityIdentifier])
            extraHidden = YES;
        control.hidden = extraHidden;
        // Face buttons stay interactive; the D-pad's four triangles are
        // visual only — the overlay tracks the D-pad touch itself, so
        // they must never intercept a touch.
        if (![self isDPadButton:control])
            control.userInteractionEnabled = !control.hidden;
        // The compass arrows inherit the group's alpha (the whole rose
        // fades as one); giving them their own alpha would double-fade.
        if (![self isDPadButton:control])
            control.alpha = alpha;
        UIColor *border = [UIColor colorWithWhite:1.0 alpha:0.68];
        CGFloat width = 2.0;
        if (_editing && ![self isDPadButton:control]) {
            border = control == _selected ? [UIColor colorWithRed:0.20 green:0.78 blue:1.0 alpha:1.0]
                                          : [UIColor colorWithRed:1.0 green:0.78 blue:0.20 alpha:0.95];
            width = control == _selected ? 4.0 : 3.0;
        } else if (!_editing && [control isKindOfClass:ZELDABubbleButton.class] && ![self isDPadButton:control]) {
            // The reference's bubble buttons have a navy rim (NAVY 1B2A4A).
            border = [ZELDALook colorNavy];
        }
        if ([self isDPadButton:control] && !_editing)
            width = 0.0;  // the compass arrows carry no rim of their own in play
        control.layer.borderColor = border.CGColor;
        control.layer.borderWidth = width;
    }
    BOOL showGroup = _editing || [self dpadIsFixed] || _dpadTouch != nil;
    _dpadGroup.hidden = !showGroup || [removed containsObject:_dpadGroup.accessibilityIdentifier];
    _dpadGroup.userInteractionEnabled = _editing;
    _dpadGroup.alpha = alpha;  // the whole compass rose fades as one
    _dpadGroup.layer.borderColor = (_selected == _dpadGroup
        ? [UIColor colorWithRed:0.20 green:0.78 blue:1.0 alpha:1.0]
        : [UIColor colorWithRed:1.0 green:0.78 blue:0.20 alpha:0.95]).CGColor;
    _dpadGroup.layer.borderWidth = _editing ? (_selected == _dpadGroup ? 4.0 : 3.0) : 0.0;
    _gridView.hidden = !_editing || !self.settings.editorGrid;
    _editorBar.hidden = !_editing || _editorBarCollapsed;
    // While the bar is collapsed, the floating pill takes its place —
    // tap it to bring the bar back, drag it to move it out of the way.
    _editorBarCollapsedButton.hidden = !_editing || !_editorBarCollapsed;
    _menuButton.alpha = _editing || _menuOpen ? 1.0 : _menuButton.alpha;
}

- (NSArray<UIView *> *)gameplayControls {
    NSMutableArray<UIView *> *controls = [NSMutableArray arrayWithArray:_buttons];
    if (_ffButton != nil)
        [controls addObject:_ffButton];
    [controls addObjectsFromArray:@[_dpadUp, _dpadDown, _dpadLeft, _dpadRight]];
    return controls;
}

// ---------------------------------------------------------------- editing

- (void)setEditing:(BOOL)editing {
    [self setEditing:editing animated:NO];
}

- (void)setEditing:(BOOL)editing animated:(BOOL)animated {
    if (_editing == editing)
        return;
    _editing = editing;
    [self setEditGesturesEnabled:editing];
    if (editing) {
        [self clearTouchInput];
        _selected = nil;
        _sizeSlider.enabled = NO;
        _sizeSlider.value = 1.0f;
        _opacitySlider.value = (float)self.settings.opacity;
        _fixedDPadSwitch.on = [self dpadIsFixed];
        _editorHint.text = @"Drag to move · pinch to resize · trash removes · + restores";
        // Entering the editor always expands the bar, at its saved
        // position when one was dragged before.
        _editorBarCollapsed = NO;
        NSString *savedBar = [self.settings savedOriginForIdentifier:@"EditorBar"];
        if (savedBar != nil) {
            _editorBarCenterNormalized = CGPointFromString(savedBar);
            _editorBarPositioned = YES;
        } else {
            _editorBarPositioned = NO;
        }
    } else {
        _editorBarCollapsed = NO;
    }
    [self setNeedsLayout];
    [self updateAppearance];
}

- (void)editorDone {
    [self setEditing:NO];
}

// ---------------------------------------------------------------- editor bar
// The bar drags by its top handle and collapses to a floating pill, so
// no button is ever trapped underneath it. The bar's position is saved
// per game (identifier "EditorBar") and restored on the next edit;
// Reset clears it along with the rest of the layout.

- (void)toggleEditorBarCollapsed {
    if (!_editing)
        return;
    _editorBarCollapsed = !_editorBarCollapsed;
    [self updateAppearance];
}

- (void)editorBarDragged:(UIPanGestureRecognizer *)drag {
    if (!_editing)
        return;
    if (drag.state == UIGestureRecognizerStateChanged) {
        CGPoint t = [drag translationInView:self];
        CGPoint c = _editorBar.center;
        c.x += t.x;
        c.y += t.y;
        [drag setTranslation:CGPointZero inView:self];
        CGRect safe = [self safeArea];
        CGRect f = [self clampedEditorBarFrame:CGRectMake(c.x - _editorBar.bounds.size.width * 0.5,
                                                          c.y - _editorBar.bounds.size.height * 0.5,
                                                          _editorBar.bounds.size.width,
                                                          _editorBar.bounds.size.height)
                                        inSafe:safe];
        _editorBar.frame = f;
        _editorBarCenterNormalized = CGPointMake((CGRectGetMidX(f) - CGRectGetMinX(safe)) / safe.size.width,
                                                 (CGRectGetMidY(f) - CGRectGetMinY(safe)) / safe.size.height);
        _editorBarPositioned = YES;
    } else if (drag.state == UIGestureRecognizerStateEnded ||
               drag.state == UIGestureRecognizerStateCancelled) {
        [self.settings saveOrigin:_editorBarCenterNormalized forIdentifier:@"EditorBar"];
    }
}

- (void)editorBarPillDragged:(UIPanGestureRecognizer *)drag {
    if (!_editing)
        return;
    if (drag.state == UIGestureRecognizerStateChanged) {
        CGPoint t = [drag translationInView:self];
        CGPoint c = _editorBarCollapsedButton.center;
        c.x += t.x;
        c.y += t.y;
        [drag setTranslation:CGPointZero inView:self];
        CGRect safe = [self safeArea];
        CGFloat hw = _editorBarCollapsedButton.bounds.size.width * 0.5;
        CGFloat hh = _editorBarCollapsedButton.bounds.size.height * 0.5;
        c.x = MAX(CGRectGetMinX(safe) + hw, MIN(CGRectGetMaxX(safe) - hw, c.x));
        c.y = MAX(CGRectGetMinY(safe) + hh, MIN(CGRectGetMaxY(safe) - hh, c.y));
        _editorBarCollapsedButton.center = c;
        // Expanding puts the bar where the pill is.
        _editorBarCenterNormalized = CGPointMake((c.x - CGRectGetMinX(safe)) / safe.size.width,
                                                 (c.y - CGRectGetMinY(safe)) / safe.size.height);
        _editorBarPositioned = YES;
    } else if (drag.state == UIGestureRecognizerStateEnded ||
               drag.state == UIGestureRecognizerStateCancelled) {
        [self.settings saveOrigin:_editorBarCenterNormalized forIdentifier:@"EditorBar"];
    }
}

- (void)addEditGestures:(UIView *)view {
    UIPanGestureRecognizer *drag = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragged:)];
    drag.maximumNumberOfTouches = 1;  // a second finger is a pinch, not a drag
    drag.enabled = NO;
    [view addGestureRecognizer:drag];
    UIPinchGestureRecognizer *pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(pinched:)];
    pinch.enabled = NO;
    [view addGestureRecognizer:pinch];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)];
    tap.enabled = NO;
    [view addGestureRecognizer:tap];
}

- (void)setEditGesturesEnabled:(BOOL)enabled {
    for (UIView *control in [self gameplayControls]) {
        for (UIGestureRecognizer *g in control.gestureRecognizers)
            g.enabled = enabled;
    }
    for (UIGestureRecognizer *g in _dpadGroup.gestureRecognizers)
        g.enabled = enabled;
}

- (void)dragged:(UIPanGestureRecognizer *)drag {
    UIView *control = drag.view;
    if (!_editing || control == nil)
        return;
    CGRect safe = [self safeArea];
    if (drag.state == UIGestureRecognizerStateBegan) {
        [self select:control];
    }
    if (drag.state == UIGestureRecognizerStateChanged) {
        CGPoint t = [drag translationInView:self];
        CGPoint c = control.center;
        c.x += t.x;
        c.y += t.y;
        CGFloat hw = MIN(control.bounds.size.width * 0.5, safe.size.width * 0.5);
        CGFloat hh = MIN(control.bounds.size.height * 0.5, safe.size.height * 0.5);
        c.x = MAX(CGRectGetMinX(safe) + hw, MIN(CGRectGetMaxX(safe) - hw, c.x));
        c.y = MAX(CGRectGetMinY(safe) + hh, MIN(CGRectGetMaxY(safe) - hh, c.y));
        control.center = c;
        [drag setTranslation:CGPointZero inView:self];
        if (control == _dpadGroup)
            [self layoutDPadButtons];
    }
    if (drag.state == UIGestureRecognizerStateEnded || drag.state == UIGestureRecognizerStateCancelled) {
        // Snap to the grid (0.025 normalised steps) before saving.
        CGPoint c = control.center;
        CGFloat hw = MIN(control.bounds.size.width * 0.5, safe.size.width * 0.5);
        CGFloat hh = MIN(control.bounds.size.height * 0.5, safe.size.height * 0.5);
        CGPoint n = CGPointMake((c.x - CGRectGetMinX(safe)) / safe.size.width,
                                (c.y - CGRectGetMinY(safe)) / safe.size.height);
        n.x = round(n.x / kSnapStep) * kSnapStep;
        n.y = round(n.y / kSnapStep) * kSnapStep;
        c = CGPointMake(CGRectGetMinX(safe) + MAX(0.0, MIN(1.0, n.x)) * safe.size.width,
                        CGRectGetMinY(safe) + MAX(0.0, MIN(1.0, n.y)) * safe.size.height);
        c.x = MAX(CGRectGetMinX(safe) + hw, MIN(CGRectGetMaxX(safe) - hw, c.x));
        c.y = MAX(CGRectGetMinY(safe) + hh, MIN(CGRectGetMaxY(safe) - hh, c.y));
        control.center = c;
        if (control == _dpadGroup)
            [self layoutDPadButtons];
        NSString *identifier = control.accessibilityIdentifier;
        if (identifier.length == 0 || safe.size.width <= 0 || safe.size.height <= 0)
            return;
        [self.settings saveOrigin:CGPointMake((c.x - CGRectGetMinX(safe)) / safe.size.width,
                                              (c.y - CGRectGetMinY(safe)) / safe.size.height)
                    forIdentifier:identifier];
    }
}

- (void)tapped:(UITapGestureRecognizer *)tap {
    if (tap.state == UIGestureRecognizerStateEnded)
        [self select:tap.view];
}

- (void)select:(UIView *)control {
    if (!_editing || control.accessibilityIdentifier.length == 0)
        return;
    _selected = control;
    double scale = [self.settings savedScaleForIdentifier:control.accessibilityIdentifier];
    _sizeSlider.value = scale != 0 ? (float)scale : 1.0f;
    _sizeSlider.enabled = YES;
    _editorHint.text = [NSString stringWithFormat:@"%@ size", control.accessibilityLabel];
    [self updateAppearance];
}

- (void)selectedSizeChanged:(UISlider *)slider {
    NSString *identifier = _selected.accessibilityIdentifier;
    if (!_editing || identifier.length == 0)
        return;
    [self.settings saveScale:slider.value forIdentifier:identifier];
    [self setNeedsLayout];
}

// Pinch to resize: two fingers on the selected control scale it
// (0.6–1.75, the same range as the size slider), saved continuously.
- (void)pinched:(UIPinchGestureRecognizer *)pinch {
    UIView *control = pinch.view;
    if (!_editing || control == nil)
        return;
    if (pinch.state == UIGestureRecognizerStateBegan) {
        [self select:control];
        _pinchStartScale = _sizeSlider.value;
    }
    if (pinch.state == UIGestureRecognizerStateChanged) {
        _sizeSlider.value = MAX((float)kMinScale, MIN((float)kMaxScale, (float)(_pinchStartScale * pinch.scale)));
        [self selectedSizeChanged:_sizeSlider];
    }
}

// The editor's trash button: hides the selected control until + brings
// it back. The D-pad is one object in the editor, so removing it removes
// its four buttons as well.
- (void)removeSelectedControl {
    if (!_editing || _selected == nil)
        return;
    [self.settings addRemovedIdentifier:_selected.accessibilityIdentifier];
    if (_selected == _dpadGroup) {
        for (ZELDABubbleButton *button in @[_dpadUp, _dpadDown, _dpadLeft, _dpadRight])
            [self.settings addRemovedIdentifier:button.accessibilityIdentifier];
    }
    _selected = nil;
    _sizeSlider.enabled = NO;
    [self updateAppearance];
}

- (void)restoreRemovedControls {
    if (!_editing)
        return;
    [self.settings restoreRemovedIdentifiers];
    [self updateAppearance];
}

- (void)toggleEditorGrid {
    if (!_editing)
        return;
    self.settings.editorGrid = !self.settings.editorGrid;
    [self updateAppearance];
}

- (void)resetLayout {
    if (!_editing)
        return;
    [self.settings resetLayout];
    _selected = nil;
    _sizeSlider.enabled = NO;
    // Reset also clears the bar's saved position (it lives in the same
    // origins dict) and re-expands it at the default spot.
    _editorBarPositioned = NO;
    _editorBarCollapsed = NO;
    [self setNeedsLayout];
}

- (void)opacityChanged:(UISlider *)slider {
    self.settings.opacity = slider.value;
    [self updateAppearance];
}

- (void)fixedDPadChanged:(UISwitch *)toggle {
    self.settings.fixedDPad = toggle.on;
    [self clearTouchInput];
    [self setNeedsLayout];
}

// ---------------------------------------------------------------- menu fade

- (void)setMenuOpen:(BOOL)open {
    _menuOpen = open;
    if (open) {
        [_menuFadeTimer invalidate];
        _menuFadeTimer = nil;
        _menuButton.alpha = 1.0;
    } else {
        [self noteTouchActivity];
    }
}

- (void)noteTouchActivity {
    if (_menuOpen || _editing) {
        _menuButton.alpha = 1.0;
        return;
    }
    [_menuFadeTimer invalidate];
    _menuButton.alpha = 1.0;
    __weak typeof(self) weakSelf = self;
    _menuFadeTimer = [NSTimer scheduledTimerWithTimeInterval:kMenuFadeDelay repeats:NO block:^(NSTimer *timer) {
        [UIView animateWithDuration:0.4 animations:^{
            weakSelf.menuButton.alpha = kMenuFadedAlpha;
        }];
    }];
}

@end
