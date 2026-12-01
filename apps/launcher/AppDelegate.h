// Zelda Unified — app delegate. Owns the window; the game host view
// controller owns engine lifecycle (pause/resume/save) itself.

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface AppDelegate : UIResponder <UIApplicationDelegate>

@property(nonatomic, strong, nullable) UIWindow *window;

@end

NS_ASSUME_NONNULL_END
