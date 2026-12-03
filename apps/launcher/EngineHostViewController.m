// Zelda Unified — the game host screen (see EngineHostViewController.h).
//
// One shared Metal view for every engine: the engine renders its CPU
// framebuffer (256x224 ARGB8888 for ALTTP, 160x144 for Link's
// Awakening) and the host uploads it into one BGRA8Unorm texture,
// drawn aspect-fit with a nearest sampler so the pixels stay crisp.

#import "EngineHostViewController.h"
#import "ZELDAPadOverlay.h"
#import "ZELDAButtonIcon.h"
#import "ZELDABundledData.h"
#import "tmc_host.h"
#import "zelda_alttp_host.h"
#import "zelda2_host.h"
#import "earthbound_host.h"
#import "la_host.h"
#import "zelda1_host.h"
#import "gt_host.h"
#import "gt3_host.h"
#import "cmr2_host.h"
#import <AVFoundation/AVFoundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <simd/simd.h>

static NSString *const kMetalShaderSource =
    @"#include <metal_stdlib>\n"
    @"using namespace metal;\n"
    @"struct VOut { float4 pos [[position]]; float2 uv; };\n"
    @"vertex VOut zelda_vert(uint vid [[vertex_id]],\n"
    @"                       constant float4 *pos [[buffer(0)]],\n"
    @"                       constant float2 *uv [[buffer(1)]]) {\n"
    @"    VOut o; o.pos = pos[vid]; o.uv = uv[vid]; return o;\n"
    @"}\n"
    @"fragment float4 zelda_frag(VOut in [[stage_in]],\n"
    @"                           texture2d<float> tex [[texture(0)]],\n"
    @"                           sampler s [[sampler(0)]]) {\n"
    @"    return tex.sample(s, in.uv);\n"
    @"}\n";

// Shared input mask (ZELDAPadInput.h) -> NES pad byte, LSB-first
// (A=bit 0, B=bit 1, Select=bit 2, Start=bit 3, Up=bit 4, Down=bit 5,
// Left=bit 6, Right=bit 7). Single player only (pad 2 unused).
static uint8_t ZELDANESPadByte(uint32_t mask) {
    uint8_t pad = 0;
    if (mask & ZELDAInputA) pad |= ZELDA2_INPUT_A;
    if (mask & ZELDAInputB) pad |= ZELDA2_INPUT_B;
    if (mask & ZELDAInputSelect) pad |= ZELDA2_INPUT_SELECT;
    if (mask & ZELDAInputStart) pad |= ZELDA2_INPUT_START;
    if (mask & ZELDAInputUp) pad |= ZELDA2_INPUT_UP;
    if (mask & ZELDAInputDown) pad |= ZELDA2_INPUT_DOWN;
    if (mask & ZELDAInputLeft) pad |= ZELDA2_INPUT_LEFT;
    if (mask & ZELDAInputRight) pad |= ZELDA2_INPUT_RIGHT;
    return pad;
}

// Shared input mask (ZELDAPadInput.h) -> NES pad byte, MSB-first
// (A=bit 7, B=bit 6, Select=bit 5, Start=bit 4, Up=bit 3, Down=bit 2,
// Left=bit 1, Right=bit 0) — the nesrecomp cyc_set_controller order.
// NOTE: the opposite bit order from Zelda II's LSB-first byte.
// Single player only (pad 2 unused).
static uint8_t ZELDA1NESPadByte(uint32_t mask) {
    uint8_t pad = 0;
    if (mask & ZELDAInputA) pad |= ZELDA1_INPUT_A;
    if (mask & ZELDAInputB) pad |= ZELDA1_INPUT_B;
    if (mask & ZELDAInputSelect) pad |= ZELDA1_INPUT_SELECT;
    if (mask & ZELDAInputStart) pad |= ZELDA1_INPUT_START;
    if (mask & ZELDAInputUp) pad |= ZELDA1_INPUT_UP;
    if (mask & ZELDAInputDown) pad |= ZELDA1_INPUT_DOWN;
    if (mask & ZELDAInputLeft) pad |= ZELDA1_INPUT_LEFT;
    if (mask & ZELDAInputRight) pad |= ZELDA1_INPUT_RIGHT;
    return pad;
}

// A plain view whose backing layer is a CAMetalLayer.
@interface ZELDAGameMetalView : UIView
@end
@implementation ZELDAGameMetalView
+ (Class)layerClass {
    return [CAMetalLayer class];
}
@end

@interface EngineHostViewController ()
@property(nonatomic, strong) ZELDAGame *game;
@end

@implementation EngineHostViewController {
    ZELDAGameMetalView *_gameView;
    CAMetalLayer *_metalLayer;
    id<MTLDevice> _device;
    id<MTLCommandQueue> _commandQueue;
    id<MTLRenderPipelineState> _pipeline;
    id<MTLTexture> _gameTexture;
    id<MTLBuffer> _posBuffer;
    id<MTLBuffer> _uvBuffer;
    id<MTLSamplerState> _sampler;
    uint8_t *_framebuffer;
    // Per-game frame geometry: ALTTP is 256x224, Zelda II is 256x240,
    // Minish Cap is 240x160, Link's Awakening is 160x144, Zelda 1 is
    // 256x240.
    // Every texture / buffer / aspect computation uses these, never
    // the ALTTP constants directly.
    NSUInteger _frameWidth;
    NSUInteger _frameHeight;
    BOOL _isZelda2;
    BOOL _isLA;
    BOOL _isZelda1;
    CADisplayLink *_displayLink;
    ZELDAPadOverlay *_overlay;
    // The equipped item id last shown on the Y button (-1 = none yet,
    // so the first tick always sets the picture).
    int _currentItem;
    NSString *_fatalError;
    BOOL _engineStarted;
    BOOL _engineParked;
    // Minish Cap (thread-owned engine, not host-stepped): the frame
    // geometry is the GBA's 240x160, and _tmcSequence tracks the
    // newest published frame across ticks.
    BOOL _isTMC;
    uint64_t _tmcSequence;
    // GT Advance 2 (host-stepped over the runtime's TCP seam, like
    // EarthBound): the frame geometry is the GBA's 240x160.
    BOOL _isGT2;
    // GT Advance 3 (same seam, same geometry, its own prefixed native
    // program selected by gt3_start — see gt3_host.h).
    BOOL _isGT3;
    // Colin McRae Rally 2.0 (same seam, same geometry, its own prefixed
    // native program selected by cmr2_start — see cmr2_host.h).
    BOOL _isCMR2;
    // Sound: AVAudioEngine drives the engine's SPC audio
    // (zelda_alttp_render_audio) from a source node. The audio-only SDL
    // path played silent on device (its device starts paused and only
    // upstream's main loop unpauses it), so SDL never touches audio.
    AVAudioEngine *_audioEngine;
    BOOL _audioEngineRunning;
    // The sample rate the current audio engine was built for: ALTTP
    // runs at 44100 Hz, EarthBound's DSP at 32000 Hz. Playing the
    // other game in the same process rebuilds the engine.
    double _audioSampleRate;
}

- (BOOL)isEarthBound {
    return [self.game.gameId isEqualToString:@"earthbound"];
}

- (BOOL)isGT2 {
    return [self.game.gameId isEqualToString:@"gt2"];
}

- (BOOL)isGT3 {
    return [self.game.gameId isEqualToString:@"gt3"];
}

- (BOOL)isCMR2 {
    return [self.game.gameId isEqualToString:@"cmr2"];
}

- (instancetype)initWithGame:(ZELDAGame *)game {
    if ((self = [super init])) {
        _game = game;
        _isZelda2 = [game.gameId isEqualToString:@"zelda2"];
        _isLA = [game.gameId isEqualToString:@"la"];
        _isZelda1 = [game.gameId isEqualToString:@"zelda1"];
        _isTMC = [game.gameId isEqualToString:@"tmc"];
        _isGT2 = [game.gameId isEqualToString:@"gt2"];
        _isGT3 = [game.gameId isEqualToString:@"gt3"];
        _isCMR2 = [game.gameId isEqualToString:@"cmr2"];
        if (_isTMC) {
            _frameWidth = TMC_FRAME_WIDTH;
            _frameHeight = TMC_FRAME_HEIGHT;
        } else if (_isGT2) {
            _frameWidth = GT_FRAME_WIDTH;
            _frameHeight = GT_FRAME_HEIGHT;
        } else if (_isGT3) {
            _frameWidth = GT3_FRAME_WIDTH;
            _frameHeight = GT3_FRAME_HEIGHT;
        }
        } else if (_isCMR2) {
            _frameWidth = CMR2_FRAME_WIDTH;
            _frameHeight = CMR2_FRAME_HEIGHT;
        } else if (_isZelda2) {
            _frameWidth = ZELDA2_FRAME_WIDTH;
            _frameHeight = ZELDA2_FRAME_HEIGHT;
        } else if (_isLA) {
            _frameWidth = LA_FRAME_WIDTH;
            _frameHeight = LA_FRAME_HEIGHT;
        } else if (_isZelda1) {
            _frameWidth = ZELDA1_FRAME_WIDTH;
            _frameHeight = ZELDA1_FRAME_HEIGHT;
        } else {
            _frameWidth = ZELDA_ALTTP_FRAME_WIDTH;
            _frameHeight = ZELDA_ALTTP_FRAME_HEIGHT;
        }
        _tmcSequence = 0;
    }
    return self;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskLandscape;
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;

    _device = MTLCreateSystemDefaultDevice();
    if (_device == nil) {
        _fatalError = @"This device has no Metal support, so the game cannot be shown.";
        return;
    }
    _gameView = [[ZELDAGameMetalView alloc] initWithFrame:self.view.bounds];
    _gameView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_gameView];
    _metalLayer = (CAMetalLayer *)_gameView.layer;
    _metalLayer.device = _device;
    _metalLayer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    _metalLayer.framebufferOnly = YES;
    _metalLayer.contentsScale = [UIScreen mainScreen].scale;

    NSError *error = nil;
    id<MTLLibrary> library = [_device newLibraryWithSource:kMetalShaderSource options:nil error:&error];
    if (library == nil) {
        _fatalError = [NSString stringWithFormat:@"Could not build the presentation shader: %@", error.localizedDescription];
        return;
    }
    MTLRenderPipelineDescriptor *desc = [[MTLRenderPipelineDescriptor alloc] init];
    desc.vertexFunction = [library newFunctionWithName:@"zelda_vert"];
    desc.fragmentFunction = [library newFunctionWithName:@"zelda_frag"];
    desc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    _pipeline = [_device newRenderPipelineStateWithDescriptor:desc error:&error];
    if (_pipeline == nil) {
        _fatalError = [NSString stringWithFormat:@"Could not build the presentation pipeline: %@", error.localizedDescription];
        return;
    }
    _commandQueue = [_device newCommandQueue];

    MTLTextureDescriptor *texDesc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                         width:_frameWidth
                                                                                        height:_frameHeight
                                                                                     mipmapped:NO];
    texDesc.usage = MTLTextureUsageShaderRead;
    _gameTexture = [_device newTextureWithDescriptor:texDesc];

    _posBuffer = [_device newBufferWithLength:4 * sizeof(simd_float4) options:MTLResourceStorageModeShared];
    _uvBuffer = [_device newBufferWithLength:4 * sizeof(simd_float2) options:MTLResourceStorageModeShared];

    MTLSamplerDescriptor *samplerDesc = [[MTLSamplerDescriptor alloc] init];
    samplerDesc.minFilter = MTLSamplerMinMagFilterNearest;
    samplerDesc.magFilter = MTLSamplerMinMagFilterNearest;
    samplerDesc.sAddressMode = MTLSamplerAddressModeClampToEdge;
    samplerDesc.tAddressMode = MTLSamplerAddressModeClampToEdge;
    _sampler = [_device newSamplerStateWithDescriptor:samplerDesc];

    _framebuffer = malloc(_frameWidth * _frameHeight *
                          ZELDA_ALTTP_FRAME_BYTES_PER_PIXEL);
    memset(_framebuffer, 0, _frameWidth * _frameHeight *
                            ZELDA_ALTTP_FRAME_BYTES_PER_PIXEL);
    _overlay = [[ZELDAPadOverlay alloc] initWithGameId:self.game.gameId
                                             buttonSet:self.game.buttonSet];
    _currentItem = -1;  // the first tick sets Y's picture from the engine
    _overlay.frame = self.view.bounds;
    _overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_overlay.menuButton addTarget:self action:@selector(showMenu) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_overlay];

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(applicationWillResignActive)
                   name:UIApplicationWillResignActiveNotification object:nil];
    [center addObserver:self selector:@selector(applicationDidBecomeActive)
                   name:UIApplicationDidBecomeActiveNotification object:nil];
    [center addObserver:self selector:@selector(applicationDidEnterBackground)
                   name:UIApplicationDidEnterBackgroundNotification object:nil];
}

- (void)dealloc {
    [self stopAudioEngine];
    free(_framebuffer);
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.navigationController.navigationBarHidden = YES;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (_fatalError != nil) {
        [self showFatalError:_fatalError];
        return;
    }
    if (!_engineStarted)
        [self startEngine];
    else if (_engineParked)
        [self resumeEngine];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (self.isMovingFromParentViewController) {
        self.navigationController.navigationBarHidden = NO;
        [self parkEngine];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    _metalLayer.drawableSize = CGSizeMake(self.view.bounds.size.width * [UIScreen mainScreen].scale,
                                          self.view.bounds.size.height * [UIScreen mainScreen].scale);
    [self updateVertexBuffer];
}

// Aspect-fit the frame into the view: pillarbox or letterbox with
// black bars. Positions are NDC (y up); UV (0,0) is the top-left pixel.
- (void)updateVertexBuffer {
    if (_posBuffer == nil || _uvBuffer == nil)
        return;
    CGFloat viewAspect = self.view.bounds.size.width / MAX(1.0, self.view.bounds.size.height);
    CGFloat gameAspect = (CGFloat)_frameWidth / (CGFloat)_frameHeight;
    float sx = 1.0f, sy = 1.0f;
    if (viewAspect > gameAspect)
        sx = (float)(gameAspect / viewAspect);
    else
        sy = (float)(viewAspect / gameAspect);
    simd_float4 *pos = (simd_float4 *)_posBuffer.contents;
    pos[0] = (simd_float4){-sx, sy, 0, 1};   // top-left
    pos[1] = (simd_float4){sx, sy, 0, 1};    // top-right
    pos[2] = (simd_float4){-sx, -sy, 0, 1};  // bottom-left
    pos[3] = (simd_float4){sx, -sy, 0, 1};   // bottom-right
    simd_float2 *uv = (simd_float2 *)_uvBuffer.contents;
    uv[0] = (simd_float2){0, 0};
    uv[1] = (simd_float2){1, 0};
    uv[2] = (simd_float2){0, 1};
    uv[3] = (simd_float2){1, 1};
}

// ---------------------------------------------------------------- engine

// SDL's iOS audio driver cannot open a device until the app has an
// active audio session; UIKit never activates one for us, and on a
// real device the open fails ("Could not open audio."). Set the
// session up first — game playback, activated on the main thread.
// Both engines need this: ALTTP's AVAudioEngine source node and
// TMC's RemoteIO unit both go through the same session.
- (void)activateAudioSession {
    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *sessionError = nil;
    [session setCategory:AVAudioSessionCategoryPlayback error:&sessionError];
    if (sessionError != nil)
        NSLog(@"ZeldaUnified: could not set audio category: %@", sessionError);
    sessionError = nil;
    [session setActive:YES error:&sessionError];
    if (sessionError != nil)
        NSLog(@"ZeldaUnified: could not activate audio session: %@", sessionError);
}

- (void)startEngine {
    if (_isTMC) {
        [self startTMCEngine];
        return;
    }
    if ([self isGT2]) {
        [self startGT2Engine];
        return;
    }
    if ([self isGT3]) {
        [self startGT3Engine];
        return;
    }
    if ([self isCMR2]) {
        [self startCMR2Engine];
        return;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dataDir = [self.game dataDirectory];
    NSError *error = nil;
    [fm createDirectoryAtPath:dataDir withIntermediateDirectories:YES attributes:nil error:&error];
    if ([self isEarthBound]) {
        // EarthBound needs no bundled seeding and no config: the game
        // file (earthbound.ebpak) is built on the phone by the import
        // screen, and the engine reads it from the data directory.
        // With a bundled ROM the pack is built at first launch (the
        // background prep) — this call is the safety net for a Play
        // tapped before the prep finished: it builds the pack from
        // the bundled ROM and seeds the bundled save when no save
        // exists yet, both before earthbound_start reads them.
        [ZELDABundledData ensureEarthBoundPackAndSave];
        [self activateAudioSession];
        char errbuf[256] = {0};
        if (earthbound_start(dataDir.UTF8String, errbuf, sizeof(errbuf)) != 0) {
            [self showFatalError:[NSString stringWithFormat:@"Could not start the game: %s", errbuf]];
            return;
        }
        _engineStarted = YES;
        _engineParked = NO;
        [self startAudioEngine];
        [self startDisplayLink];
        return;
    }
    if (_isLA) {
        // Link's Awakening needs no bundled seeding and no config:
        // the ROM is baked into the binary, and the save lives at
        // Documents/la/linksawakening.sav.
        [self activateAudioSession];
        char errbuf[256] = {0};
        if (la_start(dataDir.UTF8String, errbuf, sizeof(errbuf)) != 0) {
            [self showFatalError:[NSString stringWithFormat:@"Could not start the game: %s", errbuf]];
            return;
        }
        _engineStarted = YES;
        _engineParked = NO;
        [self startAudioEngine];
        [self startDisplayLink];
        return;
    }
    if (_isZelda1) {
        // Zelda 1 takes explicit paths: the ROM (imported, else the
        // bundled copy in the merged IPA) and its save.
        NSString *romPath = [self.game dataFilePath];
        if (romPath == nil) {
            [self showFatalError:@"No game file imported yet."];
            return;
        }
        NSString *savePath = [dataDir stringByAppendingPathComponent:@"zelda1.sav"];
        [self activateAudioSession];
        if (!zelda1_start(romPath.UTF8String, savePath.UTF8String)) {
            [self showFatalError:@"Could not start the game: the Zelda 1 ROM could not be loaded."];
            return;
        }
        _engineStarted = YES;
        _engineParked = NO;
        [self startAudioEngine];
        [self startDisplayLink];
        return;
    }
    if (!_isZelda2) {
        // ALTTP only: the saves folder, the bundled .dat seed, and the
        // shipped config. Zelda II keeps its ROM and its sram.sav
        // directly in its data directory and needs none of this.
        [fm createDirectoryAtPath:[dataDir stringByAppendingPathComponent:@"saves"]
            withIntermediateDirectories:YES attributes:nil error:&error];
        // The engine reads zelda3_assets.dat from the data directory. When
        // nothing was imported yet, seed it from the bundled copy (merged
        // IPA) after validating it — the same validation the import screen
        // applies. An imported file always wins: this only runs when the
        // data directory has no file yet.
        NSString *importedPath = [dataDir stringByAppendingPathComponent:self.game.dataFileName];
        if (![fm fileExistsAtPath:importedPath]) {
            NSString *bundled = [self.game bundledDataFilePath];
            if (bundled != nil && zelda_alttp_validate_assets(bundled.UTF8String))
                [fm copyItemAtPath:bundled toPath:importedPath error:nil];
        }
        // The shipped 4:3-defaults config, copied in on first launch.
        NSString *iniPath = [dataDir stringByAppendingPathComponent:@"zelda3.ini"];
        if (![fm fileExistsAtPath:iniPath]) {
            NSString *bundled = [[NSBundle mainBundle] pathForResource:@"zelda3" ofType:@"ini"];
            if (bundled != nil)
                [fm copyItemAtPath:bundled toPath:iniPath error:nil];
        }
    }
    // Zelda II keeps its ROM and its sram.sav directly in its data
    // directory and needs none of the ALTTP seeding above — except
    // one: zelda2_start reads the ROM from the data directory, so a
    // bundled ROM (merged IPA) is seeded in here, validated, exactly
    // like the ALTTP .dat above. An imported file always wins: this
    // only runs when the data directory has no file yet.
    if (_isZelda2) {
        NSString *importedPath = [dataDir stringByAppendingPathComponent:self.game.dataFileName];
        if (![fm fileExistsAtPath:importedPath]) {
            NSString *bundled = [self.game bundledDataFilePath];
            if (bundled != nil && zelda2_validate_rom(bundled.UTF8String))
                [fm copyItemAtPath:bundled toPath:importedPath error:nil];
        }
    }
    char errbuf[256] = {0};
    [self activateAudioSession];
    int startRc = _isZelda2 ? zelda2_start(dataDir.UTF8String, errbuf, sizeof(errbuf))
                            : zelda_alttp_start(dataDir.UTF8String, errbuf, sizeof(errbuf));
    if (startRc != 0) {        [self showFatalError:[NSString stringWithFormat:@"Could not start the game: %s", errbuf]];
        return;
    }
    _engineStarted = YES;
    _engineParked = NO;
    [self startAudioEngine];
    [self startDisplayLink];
}

// GT Advance 3: host-stepped over the runtime's TCP seam (see
// gt3_host.h), like GT Advance 2 — one gt3_step per display tick,
// audio through gt3_render_audio at 65,536 Hz. Same stop-on-quit
// lifecycle: park destroys the session (gt3_stop flushes the 512-byte
// EEPROM save and quits the game thread), and relaunch starts fresh
// from the kept ROM + save, back at the title screen. gt3_start
// selects GT3's prefixed native program (Patch 6); GT Advance 2
// stays the stock program and is unaffected.
- (void)startGT3Engine {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dataDir = [self.game dataDirectory];
    NSError *error = nil;
    [fm createDirectoryAtPath:dataDir withIntermediateDirectories:YES attributes:nil error:&error];
    NSString *romPath = [self.game dataFilePath];
    if (romPath == nil) {
        [self showFatalError:@"No game file imported yet."];
        return;
    }
    // The EEPROM save lives in the game's own folder
    // (Documents/gt3/gt3.sav); the runtime's player-owned state
    // (config, diagnostics) goes under the same folder.
    NSString *savePath = [dataDir stringByAppendingPathComponent:@"gt3.sav"];
    char errbuf[256] = {0};
    [self activateAudioSession];
    if (gt3_start(romPath.UTF8String, savePath.UTF8String, dataDir.UTF8String,
                 errbuf, sizeof(errbuf)) != 0) {
        [self showFatalError:[NSString stringWithFormat:@"Could not start the game: %s", errbuf]];
        return;
    }
    _engineStarted = YES;
    _engineParked = NO;
    [self startAudioEngine];
    [self startDisplayLink];
}

// Minish Cap: the engine owns its thread (see tmc_host.h), so start
// is: save path + cache load (re-extracting from the stored ROM if
// the cache is missing) + its own RemoteIO audio + the game thread.
// No AVAudioEngine, no per-frame step — the display link only feeds
// keys, copies frames and ticks display sync (see tickTMC:).
- (void)startTMCEngine {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dataDir = [self.game dataDirectory];
    NSError *error = nil;
    [fm createDirectoryAtPath:dataDir withIntermediateDirectories:YES attributes:nil error:&error];
    NSString *romPath = [self.game dataFilePath];
    if (romPath == nil) {
        [self showFatalError:@"No game file imported yet."];
        return;
    }
    NSString *cachePath = [dataDir stringByAppendingPathComponent:@"gamedata.bin"];
    // The EEPROM save lives at Documents/tmc.sav (the 8 KB image,
    // written through by the port on every block write).
    NSArray<NSString *> *docPaths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *savePath = [docPaths[0] stringByAppendingPathComponent:@"tmc.sav"];
    // With a bundled ROM the cache is extracted at first launch (the
    // background prep) — this call is the safety net for a Play
    // tapped before the prep finished: it waits for a mid-flight
    // extraction, or extracts now, so tmc_start never races the prep
    // (both write the same pid-named temp file).
    [ZELDABundledData ensureTMCCache];
    char errbuf[1024] = {0};
    [self activateAudioSession];
    if (tmc_start(romPath.UTF8String, savePath.UTF8String, cachePath.UTF8String,
                  errbuf, sizeof(errbuf)) != 0) {
        [self showFatalError:[NSString stringWithFormat:@"Could not start the game: %s", errbuf]];
        return;
    }
    _engineStarted = YES;
    _engineParked = NO;
    [self startDisplayLink];
}

// GT Advance 2: host-stepped over the runtime's TCP seam (see
// gt_host.h), like EarthBound — one gt_step per display tick, audio
// through gt_render_audio at 65,536 Hz. Stop-on-quit lifecycle:
// park destroys the session (gt_stop flushes the EEPROM save and
// quits the game thread), and relaunch starts fresh from the kept
// ROM + save, back at the title screen.
- (void)startGT2Engine {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dataDir = [self.game dataDirectory];
    NSError *error = nil;
    [fm createDirectoryAtPath:dataDir withIntermediateDirectories:YES attributes:nil error:&error];
    NSString *romPath = [self.game dataFilePath];
    if (romPath == nil) {
        [self showFatalError:@"No game file imported yet."];
        return;
    }
    // The EEPROM save lives in the game's own folder
    // (Documents/gt2/gt2.sav); the runtime's player-owned state
    // (config, diagnostics) goes under the same folder.
    NSString *savePath = [dataDir stringByAppendingPathComponent:@"gt2.sav"];
    char errbuf[256] = {0};
    [self activateAudioSession];
    if (gt_start(romPath.UTF8String, savePath.UTF8String, dataDir.UTF8String,
                 errbuf, sizeof(errbuf)) != 0) {
        [self showFatalError:[NSString stringWithFormat:@"Could not start the game: %s", errbuf]];
        return;
    }
    _engineStarted = YES;
    _engineParked = NO;
    [self startAudioEngine];
    [self startDisplayLink];
}

// Colin McRae Rally 2.0: host-stepped over the runtime's TCP seam (see
// cmr2_host.h), like GT Advance 2 — one cmr2_step per display tick,
// audio through cmr2_render_audio at 65,536 Hz. Same stop-on-quit
// lifecycle: park destroys the session (cmr2_stop flushes the 512-byte
// EEPROM save and quits the game thread), and relaunch starts fresh
// from the kept ROM + save, back at the title screen. cmr2_start
// selects CMR2's prefixed native program (Patch 6); GT Advance 2
// stays the stock program and is unaffected.
- (void)startCMR2Engine {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dataDir = [self.game dataDirectory];
    NSError *error = nil;
    [fm createDirectoryAtPath:dataDir withIntermediateDirectories:YES attributes:nil error:&error];
    NSString *romPath = [self.game dataFilePath];
    if (romPath == nil) {
        [self showFatalError:@"No game file imported yet."];
        return;
    }
    // The EEPROM save lives in the game's own folder
    // (Documents/cmr2/cmr2.sav); the runtime's player-owned state
    // (config, diagnostics) goes under the same folder.
    NSString *savePath = [dataDir stringByAppendingPathComponent:@"cmr2.sav"];
    char errbuf[256] = {0};
    [self activateAudioSession];
    if (cmr2_start(romPath.UTF8String, savePath.UTF8String, dataDir.UTF8String,
                 errbuf, sizeof(errbuf)) != 0) {
        [self showFatalError:[NSString stringWithFormat:@"Could not start the game: %s", errbuf]];
        return;
    }
    _engineStarted = YES;
    _engineParked = NO;
    [self startAudioEngine];
    [self startDisplayLink];
}

// ---------------------------------------------------------------- audio
// The engine's SPC audio, driven from AVAudioEngine (see
// zelda_alttp_render_audio in zelda_alttp_host.h). The format matches
// the shipped zelda3.ini (44100 Hz, stereo, int16 interleaved); the
// engine's mixer converts to the hardware rate. The render block runs
// on a real-time thread and only calls the C render function, which
// fills silence when the engine is not started or is paused.
// Audio failure never blocks launch: a failed start just means silence.

- (void)startAudioEngine {
    // The DSP rate is per game: ALTTP's SPC audio runs at 44100 Hz,
    // EarthBound's at 32000 Hz, GT Advance 2's, GT Advance 3's and
    // Colin McRae Rally 2.0's mono mixers at 65536 Hz. Switching games
    // in one process rebuilds the engine at the other rate; the render
    // block below is built for the game that owns this engine instance.
    double rate = [self isEarthBound] ? (double)EARTHBOUND_AUDIO_SAMPLE_RATE
                  : [self isGT2] ? (double)GT_AUDIO_SAMPLE_RATE
                  : [self isGT3] ? (double)GT3_AUDIO_SAMPLE_RATE
                  : [self isCMR2] ? (double)CMR2_AUDIO_SAMPLE_RATE : 44100.0;
    if (_audioEngineRunning && _audioSampleRate == rate)
        return;
    if (_audioEngine != nil && _audioSampleRate != rate)
        [self stopAudioEngine];
    _audioSampleRate = rate;
    if (_audioEngine == nil) {
        AVAudioFormat *format = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatInt16
                                                                 sampleRate:rate
                                                                   channels:2
                                                                interleaved:YES];
        if (format == nil) {
            NSLog(@"ZeldaUnified: could not make the audio format, starting silent");
            return;
        }
        // The game never changes while this controller lives, so the
        // render block captures the flags by value (no self capture, no
        // retain cycle on the real-time thread).
        BOOL isZelda2 = _isZelda2;
        BOOL isEB = [self isEarthBound];
        BOOL isLA = _isLA;
        BOOL isZelda1 = _isZelda1;
        BOOL isGT = [self isGT2];
        BOOL isGT3 = [self isGT3];
        BOOL isCMR2 = [self isCMR2];
        AVAudioSourceNode *node = [[AVAudioSourceNode alloc] initWithFormat:format
                                                                 renderBlock:^OSStatus(BOOL *isSilence,
                                                                                       const AudioTimeStamp *timestamp,
                                                                                       AVAudioFrameCount frameCount,
                                                                                       AudioBufferList *outputData) {
            (void)timestamp;
            if (outputData->mNumberBuffers < 1 || outputData->mBuffers[0].mData == NULL) {
                *isSilence = YES;
                return noErr;
            }
            if (isEB)
                earthbound_render_audio((int16_t *)outputData->mBuffers[0].mData,
                                        (int)frameCount, 2);
            else if (isGT)
                gt_render_audio((int16_t *)outputData->mBuffers[0].mData,
                                (int)frameCount, 2);
            else if (isGT3)
                gt3_render_audio((int16_t *)outputData->mBuffers[0].mData,
                                (int)frameCount, 2);
            else if (isCMR2)
                cmr2_render_audio((int16_t *)outputData->mBuffers[0].mData,
                                (int)frameCount, 2);
            else if (isZelda2)
                zelda2_render_audio((int16_t *)outputData->mBuffers[0].mData,
                                    (int)frameCount, 2);
            else if (isLA)
                la_render_audio((int16_t *)outputData->mBuffers[0].mData,
                                (int)frameCount, 2);
            else if (isZelda1)
                zelda1_render_audio((int16_t *)outputData->mBuffers[0].mData,
                                    (size_t)frameCount);
            else
                zelda_alttp_render_audio((int16_t *)outputData->mBuffers[0].mData,
                                         (int)frameCount, 2);
            *isSilence = NO;
            return noErr;
        }];
        _audioEngine = [[AVAudioEngine alloc] init];
        [_audioEngine attachNode:node];
        [_audioEngine connect:node to:_audioEngine.mainMixerNode format:format];
        [_audioEngine prepare];
    }
    NSError *error = nil;
    if (![_audioEngine startAndReturnError:&error]) {
        NSLog(@"ZeldaUnified: could not start audio engine: %@ — starting silent", error);
        return;
    }
    _audioEngineRunning = YES;
}

- (void)pauseAudioEngine {
    if (_audioEngine != nil && _audioEngineRunning) {
        [_audioEngine pause];
        _audioEngineRunning = NO;
    }
}

- (void)resumeAudioEngine {
    if (_audioEngine == nil) {
        [self startAudioEngine];
        return;
    }
    if (_audioEngineRunning)
        return;
    NSError *error = nil;
    if (![_audioEngine startAndReturnError:&error]) {
        NSLog(@"ZeldaUnified: could not resume audio engine: %@ — staying silent", error);
        return;
    }
    _audioEngineRunning = YES;
}

- (void)stopAudioEngine {
    if (_audioEngine != nil) {
        [_audioEngine stop];
        _audioEngine = nil;
        _audioEngineRunning = NO;
        _audioSampleRate = 0;
    }
}

- (void)resumeEngine {
    if ([self isEarthBound]) {
        // The session was destroyed on park (EarthBound has a real
        // teardown, unlike ALTTP); relaunch rebuilds it from the kept
        // image + SRAM, back at the title screen.
        [self startEngine];
        return;
    }
    if ([self isGT2]) {
        // Same stop-on-quit shape as EarthBound: the session was
        // destroyed on park (gt_stop flushes the save and quits the
        // game thread); relaunch starts fresh from the kept ROM +
        // save, back at the title screen.
        [self startEngine];
        return;
    }
    if ([self isGT3]) {
        // Same stop-on-quit shape as GT Advance 2: the session was
        // destroyed on park (gt3_stop flushes the save and quits the
        // game thread); relaunch starts fresh from the kept ROM +
        // save, back at the title screen.
        [self startEngine];
        return;
    }
    if ([self isCMR2]) {
        // Same stop-on-quit shape as GT Advance 2: the session was
        // destroyed on park (cmr2_stop flushes the save and quits the
        // game thread); relaunch starts fresh from the kept ROM +
        // save, back at the title screen.
        [self startEngine];
        return;
    }
    if (_isTMC) {
        // A parked TMC engine resumes in place (paused, exact spot) —
        // no reset. The game thread is still resident; unpause it and
        // restart its audio.
        tmc_resume();
        _engineParked = NO;
        [self startDisplayLink];
        return;
    }
    // A parked engine is still resident (no upstream teardown); relaunch
    // is a reset to the title screen, SRAM kept.
    if (_isZelda2)
        zelda2_reset();
    else if (_isLA)
        la_reset();
    else if (_isZelda1)
        zelda1_reset();
    else
        zelda_alttp_reset();
    if (_isZelda2)
        zelda2_set_paused(false);
    else if (_isLA)
        la_set_paused(false);
    else if (_isZelda1)
        zelda1_set_paused(false);
    else
        zelda_alttp_set_paused(false);
    _engineParked = NO;
    [self resumeAudioEngine];
    [self startDisplayLink];
}

- (void)parkEngine {
    if (_engineParked)
        return;
    if (_isTMC) {
        // Park, never stop: FrontendStopGame is one-way (the thread
        // parks forever, no restart in-process). tmc_park pauses the
        // thread at a loop boundary and stops its audio; the game
        // keeps its exact place for the next launch.
        [self stopDisplayLink];
        [_overlay clearTouchInput];
        if (_engineStarted)
            tmc_park();
        _engineParked = YES;
        return;
    }
    [self stopDisplayLink];
    [self pauseAudioEngine];
    [_overlay clearTouchInput];
    if (_engineStarted) {
        if ([self isEarthBound])
            earthbound_stop();  // saves SRAM, destroys the session
        else if ([self isGT2])
            gt_stop();  // flushes the EEPROM save, destroys the session
        else if ([self isGT3])
            gt3_stop();  // flushes the EEPROM save, destroys the session
        else if ([self isCMR2])
            cmr2_stop();  // flushes the EEPROM save, destroys the session
        else if (_isZelda2)
            zelda2_stop();  // saves SRAM, silences audio
        else if (_isLA)
            la_stop();  // saves SRAM, silences audio
        else if (_isZelda1)
            zelda1_stop();  // saves SRAM, silences audio
        else
            zelda_alttp_stop();  // saves SRAM, silences audio
    }
    _engineParked = YES;
}

- (void)startDisplayLink {
    [self stopDisplayLink];
    _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
    _displayLink.preferredFramesPerSecond = 60;
    [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)stopDisplayLink {
    [_displayLink invalidate];
    _displayLink = nil;
}

- (void)tick:(CADisplayLink *)link {
    if (_engineParked || !_engineStarted)
        return;
    if (_isTMC) {
        [self tickTMC:link];
        return;
    }
    if ([self isEarthBound]) {
        char errbuf[256] = {0};
        int stepped = earthbound_step((uint16_t)_overlay.inputMask, _framebuffer,
                                      EARTHBOUND_FRAME_WIDTH * EARTHBOUND_FRAME_BYTES_PER_PIXEL,
                                      errbuf, sizeof(errbuf));
        if (stepped < 0) {
            // Engine fault (STP / unknown code): the session is gone;
            // park and show the error. A fault never corrupts a save.
            [self stopDisplayLink];
            [self pauseAudioEngine];
            [_overlay clearTouchInput];
            _engineParked = YES;
            [self showFatalError:[NSString stringWithFormat:@"The game stopped: %s", errbuf]];
            return;
        }
    } else if ([self isGT2]) {
        char errbuf[256] = {0};
        int stepped = gt_step((uint32_t)_overlay.inputMask, _framebuffer,
                              GT_FRAME_WIDTH * GT_FRAME_BYTES_PER_PIXEL,
                              errbuf, sizeof(errbuf));
        if (stepped < 0) {
            // Engine fault (lost connection to the game thread): the
            // session is gone; park and show the error. A fault never
            // corrupts a save (the save is only written on flush/quit,
            // never mid-frame).
            [self stopDisplayLink];
            [self pauseAudioEngine];
            [_overlay clearTouchInput];
            _engineParked = YES;
            [self showFatalError:[NSString stringWithFormat:@"The game stopped: %s", errbuf]];
            return;
        }
    } else if ([self isGT3]) {
        char errbuf[256] = {0};
        int stepped = gt3_step((uint32_t)_overlay.inputMask, _framebuffer,
                              GT3_FRAME_WIDTH * GT3_FRAME_BYTES_PER_PIXEL,
                              errbuf, sizeof(errbuf));
        if (stepped < 0) {
            // Engine fault (lost connection to the game thread): the
            // session is gone; park and show the error. A fault never
            // corrupts a save (the save is only written on flush/quit,
            // never mid-frame).
            [self stopDisplayLink];
            [self pauseAudioEngine];
            [_overlay clearTouchInput];
            _engineParked = YES;
            [self showFatalError:[NSString stringWithFormat:@"The game stopped: %s", errbuf]];
            return;
        }
    } else if ([self isCMR2]) {
        char errbuf[256] = {0};
        int stepped = cmr2_step((uint32_t)_overlay.inputMask, _framebuffer,
                              CMR2_FRAME_WIDTH * CMR2_FRAME_BYTES_PER_PIXEL,
                              errbuf, sizeof(errbuf));
        if (stepped < 0) {
            // Engine fault (lost connection to the game thread): the
            // session is gone; park and show the error. A fault never
            // corrupts a save (the save is only written on flush/quit,
            // never mid-frame).
            [self stopDisplayLink];
            [self pauseAudioEngine];
            [_overlay clearTouchInput];
            _engineParked = YES;
            [self showFatalError:[NSString stringWithFormat:@"The game stopped: %s", errbuf]];
            return;
        }
    } else if (_isZelda2) {
        zelda2_step(ZELDANESPadByte(_overlay.inputMask), _framebuffer,
                    _frameWidth * ZELDA2_FRAME_BYTES_PER_PIXEL);
    } else if (_isLA) {
        // la_step paces internally (59.7275 Hz, 0..=5 frames per tick)
        // and presents the last finished frame.
        la_step((int)_overlay.inputMask, _framebuffer,
                _frameWidth * ZELDA_ALTTP_FRAME_BYTES_PER_PIXEL);
    } else if (_isZelda1) {
        zelda1_step(ZELDA1NESPadByte(_overlay.inputMask), _framebuffer,
                    _frameWidth * ZELDA_ALTTP_FRAME_BYTES_PER_PIXEL);
    } else {
        zelda_alttp_step((int)_overlay.inputMask, _framebuffer,
                         _frameWidth * ZELDA_ALTTP_FRAME_BYTES_PER_PIXEL);
    }
    [_gameTexture replaceRegion:MTLRegionMake2D(0, 0, _frameWidth, _frameHeight)
                    mipmapLevel:0
                      withBytes:_framebuffer
                    bytesPerRow:_frameWidth * ZELDA_ALTTP_FRAME_BYTES_PER_PIXEL];
    [self renderFrame];
    if (_isZelda2 || [self isEarthBound] || _isLA || _isZelda1 || [self isGT2] || [self isGT3] || [self isCMR2])
        return;
    // Live item picture: Y shows the item Link has equipped. The
    // accessor reads one byte of engine RAM; the picture only swaps
    // when the item actually changed.
    int item = zelda_alttp_current_item();
    if (item != _currentItem) {
        _currentItem = item;
        [_overlay setItemIcon:ZELDAButtonIconForALTTPItem(item)];
    }
}

// Minish Cap tick: the game thread paces itself (display sync, fed
// by this link's targetTimestamp), so the link only feeds the held
// keys + fast-forward and presents the newest published frame. No
// fresh frame yet (starting up, or paused) means nothing to draw —
// the layer keeps showing the last presented drawable.
- (void)tickTMC:(CADisplayLink *)link {
    tmc_display_sync_tick(link.targetTimestamp);
    tmc_set_keys(_overlay.inputMask);
    tmc_set_fast_forward(_overlay.fastForwardHeld);
    bool cut = false;
    if (tmc_copy_frame((uint32_t *)_framebuffer, &_tmcSequence, &cut)) {
        [_gameTexture replaceRegion:MTLRegionMake2D(0, 0, _frameWidth, _frameHeight)
                        mipmapLevel:0
                          withBytes:_framebuffer
                        bytesPerRow:_frameWidth * TMC_FRAME_BYTES_PER_PIXEL];
        [self renderFrame];
    }
}

- (void)renderFrame {
    id<CAMetalDrawable> drawable = [_metalLayer nextDrawable];
    if (drawable == nil)
        return;
    id<MTLCommandBuffer> cb = [_commandQueue commandBuffer];
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = drawable.texture;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:pass];
    [enc setRenderPipelineState:_pipeline];
    [enc setVertexBuffer:_posBuffer offset:0 atIndex:0];
    [enc setVertexBuffer:_uvBuffer offset:0 atIndex:1];
    [enc setFragmentTexture:_gameTexture atIndex:0];
    [enc setFragmentSamplerState:_sampler atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
    [enc endEncoding];
    [cb presentDrawable:drawable];
    [cb commit];
}

// ---------------------------------------------------------------- lifecycle

- (void)applicationWillResignActive {
    if (!_engineStarted || _engineParked)
        return;
    if (_isTMC) {
        [self stopDisplayLink];
        [_overlay clearTouchInput];
        tmc_set_paused(true);
        tmc_audio_set_running(false);
        return;
    }
    [self stopDisplayLink];
    [self pauseAudioEngine];
    [_overlay clearTouchInput];
    if ([self isEarthBound])
        earthbound_set_paused(true);
    else if ([self isGT2])
        gt_set_paused(true);
    else if ([self isGT3])
        gt3_set_paused(true);
    else if ([self isCMR2])
        cmr2_set_paused(true);
    else if (_isZelda2)
        zelda2_set_paused(true);
    else if (_isLA)
        la_set_paused(true);
    else if (_isZelda1)
        zelda1_set_paused(true);
    else
        zelda_alttp_set_paused(true);
}

- (void)applicationDidBecomeActive {
    if (!_engineStarted || _engineParked)
        return;
    if (_isTMC) {
        tmc_set_paused(false);
        tmc_audio_set_running(true);
        [self startDisplayLink];
        return;
    }
    if ([self isEarthBound])
        earthbound_set_paused(false);
    else if ([self isGT2])
        gt_set_paused(false);
    else if ([self isGT3])
        gt3_set_paused(false);
    else if ([self isCMR2])
        cmr2_set_paused(false);
    else if (_isZelda2)
        zelda2_set_paused(false);
    else if (_isLA)
        la_set_paused(false);
    else if (_isZelda1)
        zelda1_set_paused(false);
    else
        zelda_alttp_set_paused(false);
    [self resumeAudioEngine];
    [self startDisplayLink];
}

- (void)applicationDidEnterBackground {
    if (!_engineStarted)
        return;
    if (_isTMC) {
        // No-op by design: the port's EEPROM writes through to
        // Documents/tmc.sav on every block write (see tmc_save).
        tmc_save();
        return;
    }
    if ([self isEarthBound])
        earthbound_save_sram();
    else if ([self isGT2])
        gt_save();
    else if ([self isGT3])
        gt3_save();
    else if ([self isCMR2])
        cmr2_save();
    else if (_isZelda2)
        zelda2_save_sram();
    else if (_isLA)
        la_save_sram();
    else if (_isZelda1)
        zelda1_save_sram();
    else
        zelda_alttp_save_sram();
}

// ---------------------------------------------------------------- menu

- (void)showMenu {
    [_overlay setMenuOpen:YES];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    // The action names what is inside the editor, so the user can find
    // move/resize/opacity without guessing.
    [sheet addAction:[UIAlertAction actionWithTitle:@"Edit Controls (move · resize · opacity)"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
                                                EngineHostViewController *strongSelf = weakSelf;
                                                if (!strongSelf) return;
                                                [strongSelf->_overlay setMenuOpen:NO];
                                                [strongSelf->_overlay setEditing:YES];
                                            }]];
    if (_isTMC) {
        // Back to the title screen through the game's own soft reset
        // (A+B+Select+Start), keeping the EEPROM save. The parked
        // engine resumes in place otherwise, so this is the only way
        // back to the title without relaunching the app.
        [sheet addAction:[UIAlertAction actionWithTitle:@"Reset to Title Screen"
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
                                                    EngineHostViewController *strongSelf = weakSelf;
                                                    if (!strongSelf) return;
                                                    [strongSelf->_overlay setMenuOpen:NO];
                                                    tmc_request_reset();
                                                }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Quit to Library"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
                                                EngineHostViewController *strongSelf = weakSelf;
                                                if (!strongSelf) return;
                                                [strongSelf->_overlay setMenuOpen:NO];
                                                [strongSelf.navigationController popViewControllerAnimated:YES];
                                            }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel"
                                              style:UIAlertActionStyleCancel
                                            handler:^(UIAlertAction *action) {
                                                EngineHostViewController *strongSelf = weakSelf;
                                                if (!strongSelf) return;
                                                [strongSelf->_overlay setMenuOpen:NO];
                                            }]];
    sheet.popoverPresentationController.sourceView = _overlay.menuButton;
    sheet.popoverPresentationController.sourceRect = _overlay.menuButton.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)showFatalError:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Zelda Unified"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
                                                [weakSelf.navigationController popViewControllerAnimated:YES];
                                            }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
