// Zelda Unified — shared controls look (see ZELDAPadLook.h).

#import "ZELDAPadLook.h"
#import "ZELDAPadInput.h"

@implementation ZELDALook

+ (UIColor *)colorFromHex:(uint32_t)hex alpha:(CGFloat)alpha {
    return [UIColor colorWithRed:((hex >> 16) & 0xFF) / 255.0
                           green:((hex >> 8) & 0xFF) / 255.0
                            blue:(hex & 0xFF) / 255.0
                           alpha:alpha];
}

+ (UIColor *)colorGreen { return [self colorFromHex:0x3CB043 alpha:0.92]; }
+ (UIColor *)colorRed { return [self colorFromHex:0xD9362B alpha:0.92]; }
+ (UIColor *)colorSky { return [self colorFromHex:0x2F8FD8 alpha:0.92]; }
+ (UIColor *)colorViolet { return [self colorFromHex:0x7E4FC9 alpha:0.94]; }
+ (UIColor *)colorAmber { return [self colorFromHex:0xE9A925 alpha:1.0]; }
+ (UIColor *)colorNavy { return [self colorFromHex:0x1B2A4A alpha:1.0]; }
+ (UIColor *)colorTeal { return [self colorFromHex:0x22A6A0 alpha:0.92]; }
+ (UIColor *)colorTealLight { return [self colorFromHex:0x4DB8AB alpha:0.95]; }
+ (UIColor *)colorGrey { return [UIColor colorWithWhite:0.28 alpha:0.92]; }

+ (UIColor *)fillColorForInputMask:(uint32_t)mask {
    if (mask == ZELDAInputA) return [self colorGreen];
    if (mask == ZELDAInputB) return [self colorRed];
    if (mask == ZELDAInputX || mask == ZELDAInputY) return [self colorSky];
    if (mask == ZELDAInputUp || mask == ZELDAInputDown || mask == ZELDAInputLeft || mask == ZELDAInputRight)
        return [self colorViolet];
    if (mask == ZELDAInputL || mask == ZELDAInputR) return [self colorViolet];
    if (mask == ZELDAInputStart || mask == ZELDAInputSelect) return [self colorGrey];
    return [UIColor colorWithWhite:0.22 alpha:0.88];
}

+ (UIColor *)titleColorForInputMask:(uint32_t)mask {
    if (mask == ZELDAInputUp || mask == ZELDAInputDown || mask == ZELDAInputLeft || mask == ZELDAInputRight)
        return [self colorAmber];
    return UIColor.whiteColor;
}

@end

@implementation ZELDABubbleButton {
    UIView *_shineView;
    UIView *_pressedView;
}

- (void)ensureBubbleViews {
    if (_shineView != nil)
        return;
    _shineView = [[UIView alloc] initWithFrame:CGRectZero];
    _shineView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.33];
    _shineView.userInteractionEnabled = NO;
    [self addSubview:_shineView];
    _pressedView = [[UIView alloc] initWithFrame:CGRectZero];
    _pressedView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.3];
    _pressedView.userInteractionEnabled = NO;
    _pressedView.hidden = YES;
    [self addSubview:_pressedView];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self ensureBubbleViews];
    CGFloat side = MIN(self.bounds.size.width, self.bounds.size.height);
    CGFloat d = side * 0.35;
    _shineView.frame = CGRectMake(side * 0.08, side * 0.08, d, d);
    _shineView.layer.cornerRadius = d * 0.5;
    _pressedView.frame = self.bounds;
    _pressedView.layer.cornerRadius = side * 0.5;
    if (_dashedOutline != nil) {
        _dashedOutline.frame = self.bounds;
        _dashedOutline.path = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(self.bounds, 3.0, 3.0)].CGPath;
    }
    if (_iconView != nil) {
        // The picture fills most of the bubble (82% of the side) and
        // sits above the shine so it stays crisp white, below the
        // pressed wash so a press still reads.
        CGFloat inset = side * 0.09;
        _iconView.frame = CGRectMake((self.bounds.size.width - side) * 0.5 + inset,
                                     (self.bounds.size.height - side) * 0.5 + inset,
                                     side - inset * 2, side - inset * 2);
        [self insertSubview:_iconView aboveSubview:_shineView];
    }
    // The icon replaces the title: keep the label hidden on every
    // layout pass, so no path can re-show the text under the picture
    // (v0.1.3: Start drew "St…rt" under the pause glyph).
    self.titleLabel.hidden = (_iconView != nil);
    // The shine stays under the title, the pressed wash over everything.
    [self sendSubviewToBack:_shineView];
    [self bringSubviewToFront:_pressedView];
}

- (void)setButtonIcon:(ZELDAButtonIcon)icon {
    if (icon == ZELDAButtonIconNone) {
        [_iconView removeFromSuperview];
        _iconView = nil;
        self.titleLabel.hidden = NO;
        // Restore the letter the icon replaced; the identifier is the
        // title addButton: gave the button ("A", "B", "Start", ...).
        if (self.accessibilityIdentifier.length > 0)
            [self setTitle:self.accessibilityIdentifier forState:UIControlStateNormal];
        return;
    }
    if (_iconView == nil) {
        _iconView = [[ZELDAButtonIconView alloc] initWithFrame:CGRectZero];
        [self addSubview:_iconView];
    }
    _iconView.icon = icon;
    // The picture replaces the letter. Hiding the label alone does not
    // suppress the title on device: v0.1.3 drew "St…rt" — the word
    // "Start" under the centred pause glyph, which covered its middle.
    // B/Y only looked right because their big glyphs covered the text.
    // So clear the title text too; the string stays recoverable from
    // accessibilityIdentifier (see the None branch above).
    [self setTitle:@"" forState:UIControlStateNormal];
    self.titleLabel.hidden = YES;
    [self setNeedsLayout];
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [self ensureBubbleViews];
    _pressedView.hidden = !highlighted;
}

@end

@implementation ZELDAGridView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;
    }
    return self;
}

- (void)drawRect:(CGRect)rect {
    [[UIColor colorWithWhite:1.0 alpha:0.07] setStroke];
    UIBezierPath *path = [UIBezierPath bezierPath];
    const CGFloat step = 40.0;
    for (CGFloat x = 0; x <= CGRectGetWidth(self.bounds); x += step) {
        [path moveToPoint:CGPointMake(x, 0)];
        [path addLineToPoint:CGPointMake(x, CGRectGetHeight(self.bounds))];
    }
    for (CGFloat y = 0; y <= CGRectGetHeight(self.bounds); y += step) {
        [path moveToPoint:CGPointMake(0, y)];
        [path addLineToPoint:CGPointMake(CGRectGetWidth(self.bounds), y)];
    }
    path.lineWidth = 1.0;
    [path stroke];
}

@end
