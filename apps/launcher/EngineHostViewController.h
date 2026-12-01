// Zelda Unified — the game host screen: presents one engine's
// framebuffer through a shared Metal view, steps it on a CADisplayLink,
// and layers the shared touch overlay on top.

#import <UIKit/UIKit.h>
#import "GameRegistry.h"

NS_ASSUME_NONNULL_BEGIN

@interface EngineHostViewController : UIViewController
- (instancetype)initWithGame:(ZELDAGame *)game;
@end

NS_ASSUME_NONNULL_END
