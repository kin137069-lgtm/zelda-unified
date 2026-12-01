// Zelda Unified — per-game import screen: explains what file the game
// needs, lets the user pick it from Files, verifies it, and stores it
// in the game's folder. No game data ever ships in the app.

#import <UIKit/UIKit.h>
#import "GameRegistry.h"

NS_ASSUME_NONNULL_BEGIN

@interface GameImportViewController : UIViewController
- (instancetype)initWithGame:(ZELDAGame *)game;
@end

NS_ASSUME_NONNULL_END
