// Zelda Unified — first-launch setup for the bundled games (see ZELDABundledData.h).

#import "ZELDABundledData.h"
#import "GameRegistry.h"
#import "tmc_host.h"
#import "earthbound_host.h"

@implementation ZELDABundledData

// The one serial queue every bundled-data step runs on (see the
// header: Minish Cap's extractor uses a pid-named temp file, so two
// concurrent extractions would clobber each other).
static dispatch_queue_t ZELDABundledDataQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("dev.zelda.unified.bundled-data", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

+ (void)prepareBundledDataInBackgroundWithCompletion:(void (^)(void))completion {
    void (^done)(void) = completion ?: ^{};
    dispatch_async(ZELDABundledDataQueue(), ^{
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            [self prepareBundledData];
        });
        dispatch_async(dispatch_get_main_queue(), done);
    });
}

// Runs on the serial queue: the whole first-launch pass.
+ (void)prepareBundledData {
    [self extractTMCCacheIfNeeded];
    [self ensureEarthBoundPackAndSaveLocked];
}

// Minish Cap: staged extraction from the bundled .gba, only when the
// cache is not there yet. A cache that exists but is stale is left
// alone — tmc_start re-extracts it synchronously on Play.
+ (void)extractTMCCacheIfNeeded {
    ZELDAGame *tmc = [ZELDAGameRegistry gameWithId:@"tmc"];
    if (tmc == nil)
        return;
    NSString *rom = [tmc bundledRomPath];
    if (rom == nil || !tmc_validate_rom(rom.UTF8String, NULL, 0))
        return;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *cache = [[tmc dataDirectory] stringByAppendingPathComponent:@"gamedata.bin"];
    if ([fm fileExistsAtPath:cache])
        return;
    NSError *error = nil;
    [fm createDirectoryAtPath:[tmc dataDirectory]
        withIntermediateDirectories:YES attributes:nil error:&error];
    char errbuf[1024] = {0};
    if (!tmc_extract(rom.UTF8String, cache.UTF8String, NULL, NULL, errbuf, sizeof(errbuf)))
        NSLog(@"ZeldaUnified: bundled Minish Cap extraction failed: %s", errbuf);
}

+ (void)ensureTMCCache {
    // Main thread only: waits on the serial queue, so a Play tapped
    // while the background prep is mid-extraction waits for it
    // instead of racing it.
    dispatch_sync(ZELDABundledDataQueue(), ^{
        [self extractTMCCacheIfNeeded];
    });
}

+ (BOOL)ensureEarthBoundPackAndSave {
    // Main thread only: waits on the serial queue, so a Play tapped
    // while the background prep is mid-import waits for it instead
    // of importing the same pack twice.
    __block BOOL ok = NO;
    dispatch_sync(ZELDABundledDataQueue(), ^{
        ok = [self ensureEarthBoundPackAndSaveLocked];
    });
    return ok;
}

// Runs on the serial queue (called directly by the prep pass, and
// through ensureEarthBoundPackAndSave by the host).
+ (BOOL)ensureEarthBoundPackAndSaveLocked {
    ZELDAGame *game = [ZELDAGameRegistry gameWithId:@"earthbound"];
    if (game == nil)
        return NO;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = [game dataDirectory];
    NSError *error = nil;
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:&error];
    NSString *pack = [dir stringByAppendingPathComponent:game.dataFileName];
    BOOL packReady = [fm fileExistsAtPath:pack] && earthbound_validate_pack(pack.UTF8String);
    if (!packReady) {
        NSString *rom = [game bundledRomPath];
        if (rom == nil || !earthbound_validate_rom(rom.UTF8String))
            return NO;
        char errbuf[256] = {0};
        if (earthbound_import_rom(rom.UTF8String, pack.UTF8String, errbuf, sizeof(errbuf)) != 0) {
            NSLog(@"ZeldaUnified: bundled EarthBound import failed: %s", errbuf);
            return NO;
        }
    }
    // The bundled save: copy it in ONLY when no save exists yet. An
    // existing earthbound.srm is the player's progress and is never
    // overwritten — not by this copy, and not by a later first launch
    // (Documents survives an install-over of the same app).
    NSString *save = [dir stringByAppendingPathComponent:@"earthbound.srm"];
    if (![fm fileExistsAtPath:save]) {
        NSString *bundledSave = [game bundledSavePath];
        if (bundledSave != nil && [fm fileExistsAtPath:bundledSave]) {
            NSDictionary *attrs = [fm attributesOfItemAtPath:bundledSave error:nil];
            // The bundled save is his 8,192-byte SRAM image; a
            // wrong-sized file is never copied in as a save.
            if ([attrs[NSFileSize] unsignedLongLongValue] == EARTHBOUND_SRAM_SIZE) {
                NSError *copyError = nil;
                if (![fm copyItemAtPath:bundledSave toPath:save error:&copyError])
                    NSLog(@"ZeldaUnified: bundled EarthBound save copy failed: %@", copyError);
            } else {
                NSLog(@"ZeldaUnified: bundled EarthBound save has the wrong size — not copied");
            }
        }
    }
    return YES;
}

@end
