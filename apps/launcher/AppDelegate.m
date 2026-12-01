// Zelda Unified — app delegate (see AppDelegate.h).

#import "AppDelegate.h"
#import "LibraryViewController.h"

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    LibraryViewController *library = [[LibraryViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:library];
    nav.navigationBar.prefersLargeTitles = YES;
    self.window.rootViewController = nav;
    [self.window makeKeyAndVisible];
    return YES;
}

// The whole app is landscape-only (picker and game alike).
- (UIInterfaceOrientationMask)application:(UIApplication *)application
    supportedInterfaceOrientationsForWindow:(nullable UIWindow *)window {
    return UIInterfaceOrientationMaskLandscape;
}

@end
