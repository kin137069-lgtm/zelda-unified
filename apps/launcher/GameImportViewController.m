// Zelda Unified — per-game import screen (see GameImportViewController.h).

#import "GameImportViewController.h"
#import "EngineHostViewController.h"
#import "tmc_host.h"
#import "zelda_alttp_host.h"
#import "zelda2_host.h"
#import "earthbound_host.h"
#import "zelda1_host.h"
#import "gt_host.h"
#import "gt3_host.h"
#import "cmr2_host.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// Progress from the C extractor (extracting thread) to the UI: the
// context is a block, invoked on the main thread. The block is kept
// alive by the dispatch block that runs the extraction, so the
// unretained bridge here is safe — the trampoline only runs inside
// tmc_extract, which runs inside that dispatch block.
typedef void (^TMCImportProgressBlock)(NSString *stage, double fraction);
static void TMCImportProgressTrampoline(void *context, const char *stage, double fraction) {
    TMCImportProgressBlock block = (__bridge TMCImportProgressBlock)context;
    NSString *stageString = stage != NULL ? @(stage) : @"";
    dispatch_async(dispatch_get_main_queue(), ^{
        block(stageString, fraction);
    });
}

@interface GameImportViewController () <UIDocumentPickerDelegate>
@property(nonatomic, strong) ZELDAGame *game;
@property(nonatomic, strong) UILabel *statusLabel;
@property(nonatomic, strong) UIButton *playButton;
@property(nonatomic, strong) UIButton *removeButton;
@end

@implementation GameImportViewController

- (instancetype)initWithGame:(ZELDAGame *)game {
    if ((self = [super init])) {
        _game = game;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.game.title;
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:scroll];

    CGFloat pad = 20.0;
    CGFloat w = self.view.bounds.size.width - pad * 2;
    CGFloat y = 20.0;

    UILabel *needLabel = [self labelWithText:
        [NSString stringWithFormat:@"This game needs one file:\n%@", self.game.dataFileDescription]
                            font:[UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold]];
    needLabel.frame = CGRectMake(pad, y, w, 60.0);
    [scroll addSubview:needLabel];
    y += 76.0;

    // The "how to get this file" text is per game: ALTTP needs a
    // generated .dat, Zelda II, Zelda 1 and Minish Cap take the ROM
    // itself (hash-checked). The label height fits the longest text.
    NSString *howText = [self howText];
    CGFloat howHeight = ([self.game.gameId isEqualToString:@"zelda2"] ||
                         [self.game.gameId isEqualToString:@"zelda1"]) ? 180.0 : 260.0;
    UILabel *howLabel = [self labelWithText:howText
                            font:[UIFont systemFontOfSize:15.0]];
    howLabel.frame = CGRectMake(pad, y, w, howHeight);
    [scroll addSubview:howLabel];
    y += howHeight + 16.0;

    UIButton *choose = [UIButton buttonWithType:UIButtonTypeSystem];
    [choose setTitle:@"Choose File…" forState:UIControlStateNormal];
    choose.titleLabel.font = [UIFont systemFontOfSize:18.0 weight:UIFontWeightSemibold];
    choose.backgroundColor = [UIColor systemBlueColor];
    [choose setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    choose.layer.cornerRadius = 10.0;
    choose.frame = CGRectMake(pad, y, w, 52.0);
    [choose addTarget:self action:@selector(chooseFile) forControlEvents:UIControlEventTouchUpInside];
    [scroll addSubview:choose];
    y += 68.0;

    _statusLabel = [self labelWithText:@"" font:[UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium]];
    _statusLabel.frame = CGRectMake(pad, y, w, 44.0);
    [scroll addSubview:_statusLabel];
    y += 56.0;

    _playButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_playButton setTitle:@"Play" forState:UIControlStateNormal];
    _playButton.titleLabel.font = [UIFont systemFontOfSize:18.0 weight:UIFontWeightSemibold];
    _playButton.backgroundColor = [UIColor systemGreenColor];
    [_playButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    _playButton.layer.cornerRadius = 10.0;
    _playButton.frame = CGRectMake(pad, y, w, 52.0);
    [_playButton addTarget:self action:@selector(play) forControlEvents:UIControlEventTouchUpInside];
    [scroll addSubview:_playButton];
    y += 68.0;

    _removeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_removeButton setTitle:@"Remove game file" forState:UIControlStateNormal];
    _removeButton.titleLabel.font = [UIFont systemFontOfSize:15.0];
    [_removeButton setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
    _removeButton.frame = CGRectMake(pad, y, w, 44.0);
    [_removeButton addTarget:self action:@selector(removeFile) forControlEvents:UIControlEventTouchUpInside];
    [scroll addSubview:_removeButton];
    y += 60.0;

    scroll.contentSize = CGSizeMake(self.view.bounds.size.width, y);
    [self refreshStatus];
}

// Landscape only, like the rest of the app.
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskLandscape;
}

// How to get this game's file: per game, since ALTTP needs a
// generated .dat and Minish Cap takes the ROM itself.
- (NSString *)howText {
    if ([self.game.gameId isEqualToString:@"earthbound"]) {
        return @"How to get this file (once):\n"
               "Send your own EarthBound (USA) ROM to this phone "
               "(Files, AirDrop or Drive) as .sfc — or .smc if it "
               "has a 512-byte copier header — and choose it below.\n\n"
               "The app checks the file (SHA-256 a8fe2226…) and "
               "builds the game file on your phone. Only the "
               "unmodified USA dump is accepted; any other version "
               "is rejected. The ROM itself is not kept afterwards — "
               "only the built game file stays in this app's folder. "
               "Nothing is uploaded anywhere.";
    }
    if ([self.game.gameId isEqualToString:@"zelda2"]) {
        return @"How to get this file:\n"
               "Send your own Zelda II (USA) .nes file to this phone "
               "(Files, AirDrop or Drive) and choose it below.\n\n"
               "The app checks the file before accepting it: it must "
               "be the USA dump (body CRC BA322865). Any other version "
               "is rejected. Nothing is uploaded anywhere; the file "
               "stays in this app's folder on your phone.";
    }
    if ([self.game.gameId isEqualToString:@"zelda1"]) {
        return @"How to get this file:\n"
               "Send your own The Legend of Zelda (USA) .nes file to this phone "
               "(Files, AirDrop or Drive) and choose it below.\n\n"
               "The app checks the file before accepting it: it must "
               "be the USA PRG0 dump (PRG CRC 3fe272fb). The Rev A / PRG1 "
               "version is rejected. Nothing is uploaded anywhere; the file "
               "stays in this app's folder on your phone.";
    }
    if ([self.game.gameId isEqualToString:@"tmc"]) {
        return @"How to get this file (once, on your PC):\n"
               "1. Dump your own The Minish Cap (USA) Game Boy Advance "
               "cartridge — the .gba file, 16,777,216 bytes.\n"
               "2. Send it to this phone (Files, AirDrop or Drive) and "
               "choose it below.\n\n"
               "The file is checked against the USA release (SHA-1 "
               "b4bd50e4…) and the game data is then extracted on this "
               "phone into gamedata.bin (about 13 MB). The ROM itself "
               "stays in this app's folder, so the data can be "
               "re-extracted if needed. Nothing is uploaded anywhere.";
    }
    if ([self.game.gameId isEqualToString:@"gt2"]) {
        return @"How to get this file:\n"
               "Send your own GT Advance 2 (USA) Game Boy Advance "
               "cartridge dump — the .gba file, 8,388,608 bytes — to "
               "this phone (Files, AirDrop or Drive) and choose it "
               "below.\n\n"
               "The app checks the file before accepting it: it must "
               "be the USA dump (SHA-1 7a7c2a76…). Any other version "
               "is rejected. Nothing is uploaded anywhere; the file "
               "stays in this app's folder on your phone.";
    }
    if ([self.game.gameId isEqualToString:@"gt3"]) {
        return @"How to get this file:\n"
               "Send your own GT Advance 3 (USA) Game Boy Advance "
               "cartridge dump — the .gba file, 8,388,608 bytes — to "
               "this phone (Files, AirDrop or Drive) and choose it "
               "below.\n\n"
               "The app checks the file before accepting it: it must "
               "be the USA dump (SHA-1 f1b9dd89…). Any other version "
               "is rejected. Nothing is uploaded anywhere; the file "
               "stays in this app's folder on your phone.";
    }
    if ([self.game.gameId isEqualToString:@"cmr2"]) {
        return @"How to get this file:\n"
               "Send your own Colin McRae Rally 2.0 (USA) Game Boy "
               "Advance cartridge dump — the .gba file, 4,194,304 "
               "bytes — to this phone (Files, AirDrop or Drive) and "
               "choose it below.\n\n"
               "The app checks the file before accepting it: it must "
               "be the USA dump (SHA-1 c29cb5e9…). Any other version "
               "is rejected. Nothing is uploaded anywhere; the file "
               "stays in this app's folder on your phone.";
    }
    return @"How to get this file (once, on your PC):\n"
           "1. Install Python, then run: pip install Pillow PyYAML\n"
           "2. Get the zelda3 source (snesrev/zelda3) and put your USA "
           "A Link to the Past ROM next to it as zelda3.sfc\n"
           "3. Run: python assets\\restool.py --extract-from-rom\n"
           "4. That writes zelda3_assets.dat (about 0.7 MB). Send it to "
           "this phone (Files, AirDrop or Drive) and choose it below.\n\n"
           "The ROM itself cannot be imported — only the generated "
           "zelda3_assets.dat. Nothing is uploaded anywhere; the file "
           "stays in this app's folder on your phone.";
}

- (UILabel *)labelWithText:(NSString *)text font:(UIFont *)font {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.text = text;
    label.font = font;
    label.numberOfLines = 0;
    return label;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshStatus];
}

- (void)refreshStatus {
    ZELDAGameStatus status = [self.game status];
    BOOL ready = status == ZELDAGameStatusReady;
    _playButton.enabled = ready;
    _playButton.alpha = ready ? 1.0 : 0.4;
    // Only an imported file can be removed — a bundled copy (merged
    // IPA) lives in the read-only app bundle.
    _removeButton.hidden = [self.game importedDataFilePath] == nil;
    if (ready) {
        _statusLabel.text = @"✓ Game file ready — tap Play.";
        _statusLabel.textColor = [UIColor systemGreenColor];
    } else if ([self.game dataFilePath] != nil) {
        if ([self.game.gameId isEqualToString:@"zelda2"])
            _statusLabel.text = @"The file in place is not the Zelda II (USA) ROM (body CRC BA322865) — choose the right one.";
        else if ([self.game.gameId isEqualToString:@"earthbound"])
            _statusLabel.text = @"The file in place is not a valid EarthBound game file — import your USA ROM again.";
        else if ([self.game.gameId isEqualToString:@"tmc"])
            _statusLabel.text = @"The ROM is in place but the game data is not extracted yet — choose the file again to extract it.";
        else if ([self.game.gameId isEqualToString:@"zelda1"])
            _statusLabel.text = @"The file in place is not the Zelda 1 (USA) PRG0 ROM (PRG CRC 3fe272fb) — choose the right one.";
        else if ([self.game.gameId isEqualToString:@"gt2"])
            _statusLabel.text = @"The file in place is not the GT Advance 2 (USA) ROM (SHA-1 7a7c2a76…) — choose the right one.";
        else if ([self.game.gameId isEqualToString:@"gt3"])
            _statusLabel.text = @"The file in place is not the GT Advance 3 (USA) ROM (SHA-1 f1b9dd89…) — choose the right one.";
        else if ([self.game.gameId isEqualToString:@"cmr2"])
            _statusLabel.text = @"The file in place is not the Colin McRae Rally 2.0 (USA) ROM (SHA-1 c29cb5e9…) — choose the right one.";
        else
            _statusLabel.text = @"The file in place is not a valid zelda3_assets.dat — choose the right one.";
        _statusLabel.textColor = [UIColor systemRedColor];
    } else {
        _statusLabel.text = @"No game file imported yet.";
        _statusLabel.textColor = UIColor.secondaryLabelColor;
    }
}

- (void)chooseFile {
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[UTTypeData] asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (url == nil)
        return;
    BOOL access = [url startAccessingSecurityScopedResource];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = [self.game dataDirectory];
    NSError *error = nil;
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:&error];
    NSString *dest = [dir stringByAppendingPathComponent:self.game.dataFileName];
    // Validate before replacing: a bad file must never clobber a good one.
    // EarthBound differs from ALTTP: the picked file is the ROM itself,
    // which the engine checks and converts into the game file — the ROM
    // is never copied into the folder.
    if ([self.game.gameId isEqualToString:@"earthbound"]) {
        if (!earthbound_validate_rom(url.path.UTF8String)) {
            if (access)
                [url stopAccessingSecurityScopedResource];
            [self showError:@"That file is not the EarthBound (USA) ROM. It must be the unmodified USA dump (SHA-256 a8fe2226…) — .sfc, or .smc with a 512-byte copier header."];
            return;
        }
        char errbuf[256] = {0};
        if (earthbound_import_rom(url.path.UTF8String, dest.UTF8String,
                                  errbuf, sizeof(errbuf)) != 0) {
            if (access)
                [url stopAccessingSecurityScopedResource];
            [self showError:[NSString stringWithFormat:@"Could not build the game file: %s", errbuf]];
            return;
        }
        if (access)
            [url stopAccessingSecurityScopedResource];
        [self refreshStatus];
        return;
    }
    BOOL valid = NO;
    NSString *invalidMessage = nil;
    char tmcErr[512] = {0};
    char gtErr[512] = {0};
    if ([self.game.gameId isEqualToString:@"alttp"]) {
        valid = zelda_alttp_validate_assets(url.path.UTF8String);
        invalidMessage = @"That file is not a valid zelda3_assets.dat. It must be generated from the USA A Link to the Past (SNES) ROM — see the steps above.";
    } else if ([self.game.gameId isEqualToString:@"zelda2"]) {
        valid = zelda2_validate_rom(url.path.UTF8String);
        invalidMessage = @"That file is not the Zelda II (USA) ROM. It must be the USA dump — body CRC BA322865, SHA1 11333adb723a5975e0ecca3aee8f4747aa8d2d26.";
    } else if ([self.game.gameId isEqualToString:@"tmc"]) {
        valid = tmc_validate_rom(url.path.UTF8String, tmcErr, sizeof(tmcErr));
        invalidMessage = @(tmcErr);
    } else if ([self.game.gameId isEqualToString:@"zelda1"]) {
        valid = zelda1_validate_rom(url.path.UTF8String);
        invalidMessage = @"That file is not the Zelda 1 (USA) PRG0 ROM. It must be the USA dump — PRG CRC 3fe272fb, PRG SHA-1 a12d74c73a0481599a5d832361d168f4737bbcf6.";
    } else if ([self.game.gameId isEqualToString:@"gt2"]) {
        valid = gt_validate_rom(url.path.UTF8String, gtErr, sizeof(gtErr));
        invalidMessage = @(gtErr);
    } else if ([self.game.gameId isEqualToString:@"gt3"]) {
        valid = gt3_validate_rom(url.path.UTF8String, gtErr, sizeof(gtErr));
        invalidMessage = @(gtErr);
    } else if ([self.game.gameId isEqualToString:@"cmr2"]) {
        valid = cmr2_validate_rom(url.path.UTF8String, gtErr, sizeof(gtErr));
        invalidMessage = @(gtErr);
    }
    if (!valid) {
        if (access)
            [url stopAccessingSecurityScopedResource];
        [self showError:invalidMessage];
        return;
    }
    [fm removeItemAtPath:dest error:nil];
    if (![fm copyItemAtURL:url toURL:[NSURL fileURLWithPath:dest] error:&error]) {
        if (access)
            [url stopAccessingSecurityScopedResource];
        [self showError:[NSString stringWithFormat:@"Could not save the file: %@", error.localizedDescription]];
        return;
    }
    if (access)
        [url stopAccessingSecurityScopedResource];
    if ([self.game.gameId isEqualToString:@"tmc"]) {
        // Extract the game data from the ROM into the cache now, on a
        // background queue, with the staged progress on the status
        // label. Play stays disabled until the cache is there (the
        // registry's status requires it).
        NSString *cache = [dir stringByAppendingPathComponent:@"gamedata.bin"];
        _statusLabel.text = @"Extracting game data…";
        _statusLabel.textColor = UIColor.secondaryLabelColor;
        __weak typeof(self) weakSelf = self;
        TMCImportProgressBlock progressBlock = ^(NSString *stage, double fraction) {
            GameImportViewController *strongSelf = weakSelf;
            if (strongSelf == nil)
                return;
            strongSelf.statusLabel.text = [NSString stringWithFormat:@"%@ — %.0f%%", stage, fraction * 100.0];
        };
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            char extractErr[1024] = {0};
            BOOL ok = tmc_extract(dest.UTF8String, cache.UTF8String,
                                  TMCImportProgressTrampoline, (__bridge void *)progressBlock,
                                  extractErr, sizeof(extractErr));
            // C arrays cannot be captured by ObjC blocks: convert the
            // error buffer to an NSString on this queue first.
            NSString *extractErrStr = @(extractErr);
            dispatch_async(dispatch_get_main_queue(), ^{
                GameImportViewController *strongSelf = weakSelf;
                if (strongSelf == nil)
                    return;
                if (!ok)
                    [strongSelf showError:extractErrStr title:@"Extraction failed"];
                [strongSelf refreshStatus];
            });
        });
        return;
    }
    [self refreshStatus];
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
}

- (void)play {
    if ([self.game status] != ZELDAGameStatusReady)
        return;
    EngineHostViewController *host = [[EngineHostViewController alloc] initWithGame:self.game];
    [self.navigationController pushViewController:host animated:YES];
}

- (void)removeFile {
    NSString *path = [self.game importedDataFilePath];
    if (path != nil)
        [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    if ([self.game.gameId isEqualToString:@"tmc"]) {
        // The extracted cache goes with the ROM (it is re-extracted
        // on the next import). The save (Documents/tmc.sav) is the
        // player's progress and stays: re-importing the same ROM
        // picks it up again.
        NSString *cache = [[self.game dataDirectory] stringByAppendingPathComponent:@"gamedata.bin"];
        [[NSFileManager defaultManager] removeItemAtPath:cache error:nil];
    }
    [self refreshStatus];
}

- (void)showError:(NSString *)message {
    [self showError:message title:@"Invalid file"];
}

- (void)showError:(NSString *)message title:(NSString *)title {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
