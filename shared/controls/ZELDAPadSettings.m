// Zelda Unified — per-game controls settings (see ZELDAPadSettings.h).

#import "ZELDAPadSettings.h"

@implementation ZELDAPadSettings

- (instancetype)initWithGameId:(NSString *)gameId {
    if ((self = [super init])) {
        _gameId = [gameId copy];
    }
    return self;
}

- (NSString *)key:(NSString *)name {
    return [NSString stringWithFormat:@"ZeldaUnified.Layout.%@.%@", self.gameId, name];
}

- (NSString *)controlKey:(NSString *)name {
    return [NSString stringWithFormat:@"ZeldaUnified.Controls.%@.%@", self.gameId, name];
}

- (NSUserDefaults *)defaults {
    return [NSUserDefaults standardUserDefaults];
}

- (CGFloat)opacity {
    double v = [[self defaults] doubleForKey:[self controlKey:@"Opacity"]];
    return v == 0 ? 0.45 : (CGFloat)v;
}

- (void)setOpacity:(CGFloat)opacity {
    [[self defaults] setDouble:opacity forKey:[self controlKey:@"Opacity"]];
}

- (BOOL)fixedDPad {
    return [[self defaults] boolForKey:[self controlKey:@"FixedDPad"]];
}

- (void)setFixedDPad:(BOOL)fixedDPad {
    [[self defaults] setBool:fixedDPad forKey:[self controlKey:@"FixedDPad"]];
}

- (BOOL)editorGrid {
    if ([[self defaults] objectForKey:[self controlKey:@"EditorGrid"]] == nil)
        return YES;
    return [[self defaults] boolForKey:[self controlKey:@"EditorGrid"]];
}

- (void)setEditorGrid:(BOOL)editorGrid {
    [[self defaults] setBool:editorGrid forKey:[self controlKey:@"EditorGrid"]];
}

- (nullable NSString *)savedOriginForIdentifier:(NSString *)identifier {
    NSDictionary *origins = [[self defaults] dictionaryForKey:[self key:@"ControlOrigins"]];
    id saved = origins[identifier];
    return [saved isKindOfClass:NSString.class] ? saved : nil;
}

- (void)saveOrigin:(CGPoint)normalisedCenter forIdentifier:(NSString *)identifier {
    NSMutableDictionary *origins = [[[self defaults] dictionaryForKey:[self key:@"ControlOrigins"]] mutableCopy];
    if (origins == nil)
        origins = [NSMutableDictionary dictionary];
    origins[identifier] = NSStringFromCGPoint(normalisedCenter);
    [[self defaults] setObject:origins forKey:[self key:@"ControlOrigins"]];
}

- (double)savedScaleForIdentifier:(NSString *)identifier {
    NSDictionary *scales = [[self defaults] dictionaryForKey:[self key:@"ControlSizeScales"]];
    NSNumber *scale = scales[identifier];
    return scale != nil ? scale.doubleValue : 0;
}

- (void)saveScale:(double)scale forIdentifier:(NSString *)identifier {
    NSMutableDictionary *scales = [[[self defaults] dictionaryForKey:[self key:@"ControlSizeScales"]] mutableCopy];
    if (scales == nil)
        scales = [NSMutableDictionary dictionary];
    scales[identifier] = @(MAX(0.6, MIN(1.75, scale)));
    [[self defaults] setObject:scales forKey:[self key:@"ControlSizeScales"]];
}

- (NSSet<NSString *> *)removedIdentifiers {
    NSArray *removed = [[self defaults] arrayForKey:[self key:@"RemovedControls"]];
    return removed != nil ? [NSSet setWithArray:removed] : [NSSet set];
}

- (void)addRemovedIdentifier:(NSString *)identifier {
    NSMutableSet<NSString *> *removed = [NSMutableSet setWithSet:[self removedIdentifiers]];
    [removed addObject:identifier];
    [[self defaults] setObject:removed.allObjects forKey:[self key:@"RemovedControls"]];
}

- (void)restoreRemovedIdentifiers {
    [[self defaults] removeObjectForKey:[self key:@"RemovedControls"]];
}

- (void)resetLayout {
    NSUserDefaults *d = [self defaults];
    [d removeObjectForKey:[self key:@"ControlOrigins"]];
    [d removeObjectForKey:[self key:@"ControlSizeScales"]];
    [d removeObjectForKey:[self key:@"RemovedControls"]];
}

@end
