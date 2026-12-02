// Zelda Unified — per-game import screen (see GameImportViewController.h).

#import "GameImportViewController.h"
#import "EngineHostViewController.h"
#import "zelda_alttp_host.h"
#import "zelda2_host.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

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
    // generated .dat, Zelda II takes the ROM itself (hash-checked).
    NSString *howText;
    CGFloat howHeight;
    if ([self.game.gameId isEqualToString:@"zelda2"]) {
        howText = @"How to get this file:\n"
                  "Send your own Zelda II (USA) .nes file to this phone "
                  "(Files, AirDrop or Drive) and choose it below.\n\n"
                  "The app checks the file before accepting it: it must "
                  "be the USA dump (body CRC BA322865). Any other version "
                  "is rejected. Nothing is uploaded anywhere; the file "
                  "stays in this app's folder on your phone.";
        howHeight = 180.0;
    } else {
        howText = @"How to get this file (once, on your PC):\n"
                  "1. Install Python, then run: pip install Pillow PyYAML\n"
                  "2. Get the zelda3 source (snesrev/zelda3) and put your USA "
                  "A Link to the Past ROM next to it as zelda3.sfc\n"
                  "3. Run: python assets\\restool.py --extract-from-rom\n"
                  "4. That writes zelda3_assets.dat (about 0.7 MB). Send it to "
                  "this phone (Files, AirDrop or Drive) and choose it below.\n\n"
                  "The ROM itself cannot be imported — only the generated "
                  "zelda3_assets.dat. Nothing is uploaded anywhere; the file "
                  "stays in this app's folder on your phone.";
        howHeight = 260.0;
    }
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
    BOOL valid = NO;
    NSString *invalidMessage = nil;
    if ([self.game.gameId isEqualToString:@"alttp"]) {
        valid = zelda_alttp_validate_assets(url.path.UTF8String);
        invalidMessage = @"That file is not a valid zelda3_assets.dat. It must be generated from the USA A Link to the Past (SNES) ROM — see the steps above.";
    } else if ([self.game.gameId isEqualToString:@"zelda2"]) {
        valid = zelda2_validate_rom(url.path.UTF8String);
        invalidMessage = @"That file is not the Zelda II (USA) ROM. It must be the USA dump — body CRC BA322865, SHA1 11333adb723a5975e0ecca3aee8f4747aa8d2d26.";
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
    [self refreshStatus];
}

- (void)showError:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Invalid file"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
