// Zelda Unified — the game host screen (see EngineHostViewController.h).
//
// One shared Metal view for every engine: the engine renders its CPU
// framebuffer (256x224 ARGB8888 for ALTTP) and the host uploads it into
// one BGRA8Unorm texture, drawn aspect-fit with a nearest sampler so the
// pixels stay crisp.

#import "EngineHostViewController.h"
#import "ZELDAPadOverlay.h"
#import "ZELDAButtonIcon.h"
#import "zelda_alttp_host.h"
#import "earthbound_host.h"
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
    CADisplayLink *_displayLink;
    ZELDAPadOverlay *_overlay;
    // The equipped item id last shown on the Y button (-1 = none yet,
    // so the first tick always sets the picture).
    int _currentItem;
    NSString *_fatalError;
    BOOL _engineStarted;
    BOOL _engineParked;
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

- (instancetype)initWithGame:(ZELDAGame *)game {
    if ((self = [super init])) {
        _game = game;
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
                                                                                         width:ZELDA_ALTTP_FRAME_WIDTH
                                                                                        height:ZELDA_ALTTP_FRAME_HEIGHT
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

    _framebuffer = malloc(ZELDA_ALTTP_FRAME_WIDTH * ZELDA_ALTTP_FRAME_HEIGHT *
                          ZELDA_ALTTP_FRAME_BYTES_PER_PIXEL);
    memset(_framebuffer, 0, ZELDA_ALTTP_FRAME_WIDTH * ZELDA_ALTTP_FRAME_HEIGHT *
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

// Aspect-fit the 4:3 frame into the view: pillarbox or letterbox with
// black bars. Positions are NDC (y up); UV (0,0) is the top-left pixel.
- (void)updateVertexBuffer {
    if (_posBuffer == nil || _uvBuffer == nil)
        return;
    CGFloat viewAspect = self.view.bounds.size.width / MAX(1.0, self.view.bounds.size.height);
    CGFloat gameAspect = (CGFloat)ZELDA_ALTTP_FRAME_WIDTH / (CGFloat)ZELDA_ALTTP_FRAME_HEIGHT;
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

- (void)startEngine {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dataDir = [self.game dataDirectory];
    NSError *error = nil;
    [fm createDirectoryAtPath:dataDir withIntermediateDirectories:YES attributes:nil error:&error];
    if ([self isEarthBound]) {
        // EarthBound needs no bundled seeding and no config: the game
        // file (earthbound.ebpak) is built on the phone by the import
        // screen, and the engine reads it from the data directory.
        [self startAudioSession];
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
    [self startAudioSession];
    char errbuf[256] = {0};
    if (zelda_alttp_start(dataDir.UTF8String, errbuf, sizeof(errbuf)) != 0) {
        [self showFatalError:[NSString stringWithFormat:@"Could not start the game: %s", errbuf]];
        return;
    }
    _engineStarted = YES;
    _engineParked = NO;
    [self startAudioEngine];
    [self startDisplayLink];
}

// SDL's iOS audio driver cannot open a device until the app has an
// active audio session; UIKit never activates one for us, and on a
// real device the open fails ("Could not open audio."). Set the
// session up first — game playback, activated on the main thread.
- (void)startAudioSession {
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
    // EarthBound's at 32000 Hz. Switching games in one process
    // rebuilds the engine at the other rate; the render block below
    // is built for the game that owns this engine instance.
    double rate = [self isEarthBound] ? (double)EARTHBOUND_AUDIO_SAMPLE_RATE : 44100.0;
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
        BOOL isEB = [self isEarthBound];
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
    // A parked engine is still resident (no upstream teardown); relaunch
    // is a reset to the title screen, SRAM kept.
    zelda_alttp_reset();
    zelda_alttp_set_paused(false);
    _engineParked = NO;
    [self resumeAudioEngine];
    [self startDisplayLink];
}

- (void)parkEngine {
    if (_engineParked)
        return;
    [self stopDisplayLink];
    [self pauseAudioEngine];
    [_overlay clearTouchInput];
    if (_engineStarted) {
        if ([self isEarthBound])
            earthbound_stop();  // saves SRAM, destroys the session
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
    } else {
        zelda_alttp_step((int)_overlay.inputMask, _framebuffer,
                         ZELDA_ALTTP_FRAME_WIDTH * ZELDA_ALTTP_FRAME_BYTES_PER_PIXEL);
        // Live item picture: Y shows the item Link has equipped. The
        // accessor reads one byte of engine RAM; the picture only swaps
        // when the item actually changed.
        int item = zelda_alttp_current_item();
        if (item != _currentItem) {
            _currentItem = item;
            [_overlay setItemIcon:ZELDAButtonIconForALTTPItem(item)];
        }
    }
    // Both engines render 256x224, so one texture serves both.
    [_gameTexture replaceRegion:MTLRegionMake2D(0, 0, ZELDA_ALTTP_FRAME_WIDTH, ZELDA_ALTTP_FRAME_HEIGHT)
                    mipmapLevel:0
                      withBytes:_framebuffer
                    bytesPerRow:ZELDA_ALTTP_FRAME_WIDTH * ZELDA_ALTTP_FRAME_BYTES_PER_PIXEL];
    [self renderFrame];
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
    [self stopDisplayLink];
    [self pauseAudioEngine];
    [_overlay clearTouchInput];
    if ([self isEarthBound])
        earthbound_set_paused(true);
    else
        zelda_alttp_set_paused(true);
}

- (void)applicationDidBecomeActive {
    if (!_engineStarted || _engineParked)
        return;
    if ([self isEarthBound])
        earthbound_set_paused(false);
    else
        zelda_alttp_set_paused(false);
    [self resumeAudioEngine];
    [self startDisplayLink];
}

- (void)applicationDidEnterBackground {
    if (_engineStarted) {
        if ([self isEarthBound])
            earthbound_save_sram();
        else
            zelda_alttp_save_sram();
    }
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
