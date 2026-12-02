// Zelda Unified — first-launch setup for the bundled games (v0.1.7).
//
// The merged IPA ships the five import-needed ROMs inside the app
// bundle (injected at packaging, never in git or CI) plus the
// player's EarthBound save. On first launch this pass derives what
// the engines need from them, so every card reads Ready with no
// import step:
//   - Minish Cap: extract gamedata.bin from the bundled .gba
//     (tmc_extract — the same staged extraction the import screen
//     runs; a few seconds, on a background queue).
//   - EarthBound: build earthbound.ebpak from the bundled .sfc
//     (earthbound_import_rom) and copy the bundled earthbound.srm
//     into Documents/earthbound/ when no save exists yet — never
//     overwriting one.
//   - Zelda 1 / Zelda II / GT Advance 2: nothing to derive — the
//     engines read the bundled ROM directly (Zelda 1 and GT2 via
//     dataFilePath; Zelda II via a Documents seed in
//     EngineHostViewController, ALTTP-style).
// Imported files always win: every step here runs only when the
// derived file is missing (EarthBound's pack: missing or invalid),
// and the bundled ROM is only read, never moved or modified.
//
// Serialisation: ALL of this runs on one serial queue. That matters
// for Minish Cap — RomDataExtract writes to a pid-named temp file,
// so two concurrent extractions in one process would clobber each
// other's temp file. The launch prep and the synchronous ensure
// calls the host makes before starting a game share the queue, so a
// Play tapped while the prep is still extracting waits for it (a few
// seconds, first launch only) instead of racing it.

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ZELDABundledData : NSObject

// Run the first-launch prep once per process, in the background.
// Calls completion on the main queue when the pass is done (or
// immediately, on the main queue, if it already ran). The picker
// reloads on completion, so cards flip to Ready as their derived
// files land.
+ (void)prepareBundledDataInBackgroundWithCompletion:(void (^)(void))completion;

// Minish Cap: make sure the extracted cache exists before tmc_start
// runs. Synchronous — waits for the background prep when it is
// mid-extraction. Call from the main thread only, before tmc_start.
// When the cache is already there this is just a file-exists check.
+ (void)ensureTMCCache;

// EarthBound: build the pack from the bundled ROM when it is missing
// or invalid, then seed the bundled save when no save exists yet.
// Synchronous (the import is fast, under a second) — safe to call
// from the host right before earthbound_start, so a Play tapped
// before the background prep finishes still works. Returns YES when
// the pack is in place afterwards. Call from the main thread only.
+ (BOOL)ensureEarthBoundPackAndSave;

@end

NS_ASSUME_NONNULL_END
