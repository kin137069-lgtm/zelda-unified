// Zelda Unified — per-game controls settings.
//
// Layouts, opacity and size are saved per game in NSUserDefaults, under
// keys namespaced by game id (e.g. "alttp"). The layout model follows
// the BlueWake editor: a control with no saved position keeps its
// default; a saved centre is stored normalised to the safe area, so it
// survives rotation and different screen sizes.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface ZELDAPadSettings : NSObject

@property(nonatomic, copy, readonly) NSString *gameId;

- (instancetype)initWithGameId:(NSString *)gameId;

// Opacity of the controls while playing (default 0.45).
@property(nonatomic) CGFloat opacity;
// Fixed D-pad (default NO = floating: the D-pad appears where the left
// thumb lands). When YES the D-pad stays pinned at its saved/default spot.
@property(nonatomic) BOOL fixedDPad;
// Editor grid background (default YES).
@property(nonatomic) BOOL editorGrid;

// Per-control layout, keyed by control identifier ("A", "B", "DPad", ...).
- (nullable NSString *)savedOriginForIdentifier:(NSString *)identifier;  // "x,y" normalised
- (void)saveOrigin:(CGPoint)normalisedCenter forIdentifier:(NSString *)identifier;
- (double)savedScaleForIdentifier:(NSString *)identifier;  // 0 when none saved
- (void)saveScale:(double)scale forIdentifier:(NSString *)identifier;
- (NSSet<NSString *> *)removedIdentifiers;
- (void)addRemovedIdentifier:(NSString *)identifier;
- (void)restoreRemovedIdentifiers;
- (void)resetLayout;  // clears origins, scales and removals

@end

NS_ASSUME_NONNULL_END
