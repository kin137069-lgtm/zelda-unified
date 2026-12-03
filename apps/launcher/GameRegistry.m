// Zelda Unified — game registry (see GameRegistry.h).

#import "GameRegistry.h"
#import "tmc_host.h"
#import "zelda_alttp_host.h"
#import "zelda2_host.h"
#import "earthbound_host.h"
#import "zelda1_host.h"
#import "gt_host.h"
#import "gt3_host.h"
#import "cmr2_host.h"

@implementation ZELDAGame

- (instancetype)initWithGameId:(NSString *)gameId
                         title:(NSString *)title
                        system:(NSString *)system
                   systemColor:(UIColor *)systemColor
                  dataFileName:(NSString *)dataFileName
           dataFileDescription:(NSString *)dataFileDescription
               engineAvailable:(BOOL)engineAvailable
                     buttonSet:(ZELDAPadButtonSet)buttonSet {
    if ((self = [super init])) {
        _gameId = [gameId copy];
        _title = [title copy];
        _system = [system copy];
        _systemColor = systemColor;
        _dataFileName = [dataFileName copy];
        _dataFileDescription = [dataFileDescription copy];
        _engineAvailable = engineAvailable;
        _buttonSet = buttonSet;
    }
    return self;
}

- (NSString *)dataDirectory {
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    return [paths[0] stringByAppendingPathComponent:self.gameId];
}

- (nullable NSString *)importedDataFilePath {
    NSString *path = [[self dataDirectory] stringByAppendingPathComponent:self.dataFileName];
    return [[NSFileManager defaultManager] fileExistsAtPath:path] ? path : nil;
}

- (nullable NSString *)bundledDataFilePath {
    NSString *name = [self.dataFileName stringByDeletingPathExtension];
    NSString *ext = [self.dataFileName pathExtension];
    return [[NSBundle mainBundle] pathForResource:name ofType:ext];
}

- (nullable NSString *)bundledRomPath {
    if ([self.gameId isEqualToString:@"earthbound"])
        return [[NSBundle mainBundle] pathForResource:@"earthbound" ofType:@"sfc"];
    return [self bundledDataFilePath];
}

- (nullable NSString *)bundledSavePath {
    if ([self.gameId isEqualToString:@"earthbound"])
        return [[NSBundle mainBundle] pathForResource:@"earthbound" ofType:@"srm"];
    return nil;
}

- (nullable NSString *)dataFilePath {
    // Imported file always wins; the bundled copy is the fallback for
    // the merged IPA, used only when nothing was imported yet.
    NSString *imported = [self importedDataFilePath];
    if (imported != nil)
        return imported;
    return [self bundledDataFilePath];
}

- (ZELDAGameStatus)status {
    if (!self.engineAvailable)
        return ZELDAGameStatusNotInstalled;
    // Link's Awakening is compiled into the binary (the ROM bytes are
    // in gen/rom_rom.c) — installed once the binary lands, no import.
    if ([self.gameId isEqualToString:@"la"])
        return ZELDAGameStatusReady;
    NSString *path = [self dataFilePath];
    if (path == nil)
        return ZELDAGameStatusNeedsFile;
    // The ALTTP engine validates the file's header (signature + 165
    // assets + offset walk) before it ever starts; the EarthBound
    // engine validates the pack by decoding it and hashing the
    // reconstructed image against the USA ROM.
    if ([self.gameId isEqualToString:@"alttp"])
        return zelda_alttp_validate_assets(path.UTF8String) ? ZELDAGameStatusReady : ZELDAGameStatusNeedsFile;
    // The Zelda II engine hash-gates the ROM itself (body CRC32
    // BA322865, SHA1 11333adb…d26) before it ever starts.
    if ([self.gameId isEqualToString:@"zelda2"])
        return zelda2_validate_rom(path.UTF8String) ? ZELDAGameStatusReady : ZELDAGameStatusNeedsFile;
    // Minish Cap: the ROM must SHA-1 to the USA dump. The extracted
    // cache (gamedata.bin) is NOT required for Ready: tmc_start
    // re-extracts a missing or stale cache from the ROM
    // synchronously, and the launch-time bundled-data prep
    // (ZELDABundledData) extracts it in the background on first
    // launch, so the first Play is normally instant. A bundled ROM
    // therefore reads Ready with no import step.
    if ([self.gameId isEqualToString:@"tmc"])
        return (path != nil && tmc_validate_rom(path.UTF8String, NULL, 0))
            ? ZELDAGameStatusReady : ZELDAGameStatusNeedsFile;
    // EarthBound: the pack (built from the ROM) must validate — or
    // the bundled ROM must validate, in which case the pack is built
    // from it at first launch (background prep) or synchronously at
    // Play. A bundled ROM therefore reads Ready with no import step.
    if ([self.gameId isEqualToString:@"earthbound"]) {
        if (path != nil && earthbound_validate_pack(path.UTF8String))
            return ZELDAGameStatusReady;
        NSString *rom = [self bundledRomPath];
        if (rom != nil && earthbound_validate_rom(rom.UTF8String))
            return ZELDAGameStatusReady;
        return ZELDAGameStatusNeedsFile;
    }
    // The Zelda 1 engine hash-gates the ROM itself (PRG0 only: PRG
    // CRC32 3fe272fb, PRG SHA-1 a12d74c7…bcf6) before it ever starts.
    if ([self.gameId isEqualToString:@"zelda1"])
        return zelda1_validate_rom(path.UTF8String) ? ZELDAGameStatusReady : ZELDAGameStatusNeedsFile;
    // GT Advance 2: the ROM must be the USA dump (8,388,608 bytes,
    // SHA-1 7a7c2a76…) before it ever starts.
    if ([self.gameId isEqualToString:@"gt2"])
        return gt_validate_rom(path.UTF8String, NULL, 0) ? ZELDAGameStatusReady : ZELDAGameStatusNeedsFile;
    // GT Advance 3: the ROM must be the USA dump (8,388,608 bytes,
    // SHA-1 f1b9dd89…) before it ever starts.
    if ([self.gameId isEqualToString:@"gt3"])
        return gt3_validate_rom(path.UTF8String, NULL, 0) ? ZELDAGameStatusReady : ZELDAGameStatusNeedsFile;
    // Colin McRae Rally 2.0: the ROM must be the USA dump (4,194,304
    // bytes, SHA-1 c29cb5e9…) before it ever starts.
    if ([self.gameId isEqualToString:@"cmr2"])
        return cmr2_validate_rom(path.UTF8String, NULL, 0) ? ZELDAGameStatusReady : ZELDAGameStatusNeedsFile;
    return ZELDAGameStatusNeedsFile;
}

- (NSString *)statusText {
    switch ([self status]) {
        case ZELDAGameStatusReady: return @"Ready";
        case ZELDAGameStatusNeedsFile: return @"Needs game file";
        case ZELDAGameStatusNotInstalled: return @"Not installed";
    }
}

@end

@implementation ZELDAGameRegistry

+ (NSArray<ZELDAGame *> *)allGames {
    static NSArray<ZELDAGame *> *games = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        games = @[
            [[ZELDAGame alloc] initWithGameId:@"zelda1"
                                        title:@"The Legend of Zelda"
                                       system:@"NES"
                                  systemColor:[UIColor colorWithRed:0.85 green:0.25 blue:0.25 alpha:1.0]
                                 dataFileName:@"zelda.nes"
                          dataFileDescription:@"The Legend of Zelda (USA), PRG0 (.nes) — hash-checked: PRG CRC 3fe272fb"
                              engineAvailable:YES
                                    buttonSet:ZELDAPadButtonSetNES],
            [[ZELDAGame alloc] initWithGameId:@"zelda2"
                                        title:@"Zelda II: The Adventure of Link"
                                       system:@"NES"
                                  systemColor:[UIColor colorWithRed:0.85 green:0.25 blue:0.25 alpha:1.0]
                                 dataFileName:@"zelda2.nes"
                          dataFileDescription:@"Zelda II (USA) (.nes) — hash-checked: body CRC BA322865"
                              engineAvailable:YES
                                    buttonSet:ZELDAPadButtonSetNES],
            [[ZELDAGame alloc] initWithGameId:@"alttp"
                                        title:@"A Link to the Past"
                                       system:@"SNES"
                                  systemColor:[UIColor colorWithRed:0.55 green:0.35 blue:0.85 alpha:1.0]
                                 dataFileName:@"zelda3_assets.dat"
                          dataFileDescription:@"zelda3_assets.dat — generated from your USA A Link to the Past (SNES) ROM"
                              engineAvailable:YES
                                    buttonSet:ZELDAPadButtonSetALTTP],
            [[ZELDAGame alloc] initWithGameId:@"la"
                                        title:@"Link's Awakening"
                                       system:@"Game Boy"
                                  systemColor:[UIColor colorWithRed:0.25 green:0.65 blue:0.35 alpha:1.0]
                                 dataFileName:@"linksawakening.gbc"
                          dataFileDescription:@"Link's Awakening DX (USA, Europe) (Rev 2) — baked into the app, no import needed"
                              engineAvailable:YES
                                    buttonSet:ZELDAPadButtonSetNES],
            [[ZELDAGame alloc] initWithGameId:@"tmc"
                                        title:@"The Minish Cap"
                                       system:@"GBA"
                                  systemColor:[UIColor colorWithRed:0.35 green:0.35 blue:0.85 alpha:1.0]
                                 dataFileName:@"minishcap.gba"
                          dataFileDescription:@"The Minish Cap (USA) (.gba) — SHA-1 b4bd50e4…"
                              engineAvailable:YES
                                    buttonSet:ZELDAPadButtonSetGBA],
            [[ZELDAGame alloc] initWithGameId:@"earthbound"
                                        title:@"EarthBound"
                                       system:@"SNES"
                                  systemColor:[UIColor colorWithRed:0.60 green:0.15 blue:0.20 alpha:1.0]
                                 dataFileName:@"earthbound.ebpak"
                          dataFileDescription:@"EarthBound (USA) (.sfc/.smc) — the app checks it and builds the game file on your phone"
                              engineAvailable:YES
                                    buttonSet:ZELDAPadButtonSetSNES],
            [[ZELDAGame alloc] initWithGameId:@"gt2"
                                        title:@"GT Advance 2: Rally Racing"
                                       system:@"GBA"
                                  systemColor:[UIColor colorWithRed:0.90 green:0.55 blue:0.15 alpha:1.0]
                                 dataFileName:@"gtadvance2.gba"
                          dataFileDescription:@"GT Advance 2 (USA) (.gba) — SHA-1 7a7c2a76…"
                              engineAvailable:YES
                                    buttonSet:ZELDAPadButtonSetGBA],
            [[ZELDAGame alloc] initWithGameId:@"gt3"
                                        title:@"GT Advance 3: Pro Concept Racing"
                                       system:@"GBA"
                                  systemColor:[UIColor colorWithRed:0.88 green:0.42 blue:0.10 alpha:1.0]
                                 dataFileName:@"gtadvance3.gba"
                          dataFileDescription:@"GT Advance 3 (USA) (.gba) — SHA-1 f1b9dd89…"
                              engineAvailable:YES
                                    buttonSet:ZELDAPadButtonSetGBA],
            [[ZELDAGame alloc] initWithGameId:@"cmr2"
                                        title:@"Colin McRae Rally 2.0"
                                       system:@"GBA"
                                  systemColor:[UIColor colorWithRed:0.10 green:0.30 blue:0.70 alpha:1.0]
                                 dataFileName:@"colinmcrae2.gba"
                          dataFileDescription:@"Colin McRae Rally 2.0 (USA) (.gba) — SHA-1 c29cb5e9…"
                              engineAvailable:YES
                                    buttonSet:ZELDAPadButtonSetGBA],
        ];
    });
    return games;
}

+ (nullable ZELDAGame *)gameWithId:(NSString *)gameId {
    for (ZELDAGame *game in [self allGames])
        if ([game.gameId isEqualToString:gameId])
            return game;
    return nil;
}

@end
