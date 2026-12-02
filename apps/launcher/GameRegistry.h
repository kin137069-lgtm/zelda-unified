// Zelda Unified — game registry: the games' metadata + status.

#import <UIKit/UIKit.h>
#import "ZELDAPadInput.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, ZELDAGameStatus) {
    ZELDAGameStatusReady,        // engine present + game file imported
    ZELDAGameStatusNeedsFile,    // engine present, game file missing
    ZELDAGameStatusNotInstalled, // engine not built yet (later phase)
};

@interface ZELDAGame : NSObject

@property(nonatomic, copy, readonly) NSString *gameId;      // "alttp"
@property(nonatomic, copy, readonly) NSString *title;       // "A Link to the Past"
@property(nonatomic, copy, readonly) NSString *system;      // "SNES"
@property(nonatomic, strong, readonly) UIColor *systemColor;
@property(nonatomic, copy, readonly) NSString *dataFileName;  // e.g. "zelda3_assets.dat"
@property(nonatomic, copy, readonly) NSString *dataFileDescription;  // what the import needs
@property(nonatomic, readonly) BOOL engineAvailable;  // NO until that game's phase lands
// Which buttons the game actually uses (ZELDAPadInput.h): the overlay
// only creates the buttons in this set, so a game never shows a button
// it cannot use.
@property(nonatomic, readonly) ZELDAPadButtonSet buttonSet;

- (instancetype)initWithGameId:(NSString *)gameId
                         title:(NSString *)title
                        system:(NSString *)system
                   systemColor:(UIColor *)systemColor
                  dataFileName:(NSString *)dataFileName
           dataFileDescription:(NSString *)dataFileDescription
               engineAvailable:(BOOL)engineAvailable
                     buttonSet:(ZELDAPadButtonSet)buttonSet;

// The per-game folder in the app container (Documents/<gameId>).
- (NSString *)dataDirectory;

// Current status (recomputed on every call — the file may appear/disappear).
- (ZELDAGameStatus)status;

// Human-readable status line for the picker card.
- (NSString *)statusText;

// Full path of the data file in use: the imported one when present,
// else the bundled one (merged IPA) when the app ships one.
- (nullable NSString *)dataFilePath;

// Full path of the imported data file (Documents), when one was imported.
- (nullable NSString *)importedDataFilePath;

// Full path of the bundled data file (inside the .app), when the app
// ships one (merged IPA). Never present in the CI-built app-only IPA.
- (nullable NSString *)bundledDataFilePath;

// Full path of the bundled ROM in the .app, when the app ships one
// (merged IPA). For most games the ROM IS the data file, so this is
// bundledDataFilePath; EarthBound differs — its data file is the
// .ebpak built from the ROM, and the bundled ROM is earthbound.sfc.
// Never present in the CI-built app-only IPA.
- (nullable NSString *)bundledRomPath;

// Full path of the bundled EarthBound save in the .app, when the app
// ships one (merged IPA) — the player's own save, copied into
// Documents/earthbound/ on first launch only when no save exists
// yet. Nil for every other game.
- (nullable NSString *)bundledSavePath;

@end

@interface ZELDAGameRegistry : NSObject
+ (NSArray<ZELDAGame *> *)allGames;
+ (nullable ZELDAGame *)gameWithId:(NSString *)gameId;
@end

NS_ASSUME_NONNULL_END
