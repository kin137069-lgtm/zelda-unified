// Zelda Unified — the library (see LibraryViewController.h).

#import "LibraryViewController.h"
#import "GameRegistry.h"
#import "GameImportViewController.h"
#import "EngineHostViewController.h"
#import "ZELDABundledData.h"

static NSString *const kCellReuseId = @"ZELDAGameCell";

@interface ZELDAGameCell : UICollectionViewCell
@property(nonatomic, strong) UIView *tileView;
@property(nonatomic, strong) UILabel *tileTitleLabel;
@property(nonatomic, strong) UIImageView *iconView;
@property(nonatomic, strong) UILabel *nameLabel;
@property(nonatomic, strong) UILabel *systemLabel;
@property(nonatomic, strong) UILabel *statusLabel;
- (void)configureWithGame:(ZELDAGame *)game;
@end

@implementation ZELDAGameCell

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.contentView.backgroundColor = [UIColor secondarySystemBackgroundColor];
        self.contentView.layer.cornerRadius = 14.0;
        self.contentView.clipsToBounds = YES;

        _tileView = [[UIView alloc] initWithFrame:CGRectZero];
        _tileView.layer.cornerRadius = 10.0;
        _tileView.clipsToBounds = YES;
        [self.contentView addSubview:_tileView];

        _tileTitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _tileTitleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightBold];
        _tileTitleLabel.textColor = UIColor.whiteColor;
        _tileTitleLabel.numberOfLines = 3;
        _tileTitleLabel.textAlignment = NSTextAlignmentCenter;
        [_tileView addSubview:_tileTitleLabel];

        // The per-game icon, when the merged IPA carries one: the
        // packaging step injects game-icon-<gameId>.png into the app
        // bundle (never in git or CI — the files are game artwork).
        // No icon in the bundle means the code-drawn tile below.
        _iconView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        _iconView.hidden = YES;
        [_tileView addSubview:_iconView];

        _nameLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _nameLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
        _nameLabel.numberOfLines = 2;
        [self.contentView addSubview:_nameLabel];

        _systemLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _systemLabel.font = [UIFont systemFontOfSize:13.0];
        _systemLabel.textColor = UIColor.secondaryLabelColor;
        [self.contentView addSubview:_systemLabel];

        _statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _statusLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
        [self.contentView addSubview:_statusLabel];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat pad = 12.0;
    CGFloat w = self.contentView.bounds.size.width;
    _tileView.frame = CGRectMake(pad, pad, w - pad * 2, 110.0);
    _tileTitleLabel.frame = CGRectInset(_tileView.bounds, 8.0, 8.0);
    // The icon sits as a centred square inside the tile, the tile's
    // colour showing around it.
    CGFloat iconSide = 110.0 - 16.0;
    _iconView.frame = CGRectMake((_tileView.bounds.size.width - iconSide) * 0.5,
                                 (_tileView.bounds.size.height - iconSide) * 0.5,
                                 iconSide, iconSide);
    CGFloat y = pad + 110.0 + 10.0;
    _nameLabel.frame = CGRectMake(pad, y, w - pad * 2, 40.0);
    y += 44.0;
    _systemLabel.frame = CGRectMake(pad, y, w - pad * 2, 18.0);
    y += 20.0;
    _statusLabel.frame = CGRectMake(pad, y, w - pad * 2, 18.0);
}

- (void)configureWithGame:(ZELDAGame *)game {
    _tileView.backgroundColor = game.systemColor;
    _tileTitleLabel.text = game.title;
    // A bundled per-game icon replaces the title text inside the tile;
    // without one the tile falls back to the title text as before.
    NSString *iconPath = [[NSBundle mainBundle]
        pathForResource:[@"game-icon-" stringByAppendingString:game.gameId] ofType:@"png"];
    UIImage *icon = iconPath != nil ? [UIImage imageWithContentsOfFile:iconPath] : nil;
    _iconView.image = icon;
    _iconView.hidden = icon == nil;
    _tileTitleLabel.hidden = icon != nil;
    _nameLabel.text = game.title;
    _systemLabel.text = game.system;
    _statusLabel.text = game.statusText;
    switch ([game status]) {
        case ZELDAGameStatusReady:
            _statusLabel.textColor = [UIColor systemGreenColor];
            break;
        case ZELDAGameStatusNeedsFile:
            _statusLabel.textColor = [UIColor systemOrangeColor];
            break;
        case ZELDAGameStatusNotInstalled:
            _statusLabel.textColor = UIColor.secondaryLabelColor;
            break;
    }
}

@end

@interface LibraryViewController () <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout>
@property(nonatomic, strong) UICollectionView *collectionView;
@property(nonatomic) BOOL didPlayStartupAnimation;
@end

@implementation LibraryViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Zelda";
    // The title is a label (not the bar's plain title string) so the
    // startup animation can fade + scale it in.
    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    titleLabel.text = @"Zelda";
    titleLabel.font = [UIFont systemFontOfSize:20.0 weight:UIFontWeightBold];
    [titleLabel sizeToFit];
    self.navigationItem.titleView = titleLabel;
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    UICollectionViewFlowLayout *layout = [[UICollectionViewFlowLayout alloc] init];
    layout.minimumInteritemSpacing = 12.0;
    layout.minimumLineSpacing = 16.0;
    layout.sectionInset = UIEdgeInsetsMake(16.0, 16.0, 16.0, 16.0);

    _collectionView = [[UICollectionView alloc] initWithFrame:self.view.bounds collectionViewLayout:layout];
    _collectionView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _collectionView.backgroundColor = [UIColor systemBackgroundColor];
    _collectionView.dataSource = self;
    _collectionView.delegate = self;
    [_collectionView registerClass:[ZELDAGameCell class] forCellWithReuseIdentifier:kCellReuseId];
    [self.view addSubview:_collectionView];

    // Bundled games (v0.1.7): derive what the engines need from the
    // ROMs shipped in the app bundle (Minish Cap extraction,
    // EarthBound pack + save) in the background; cards flip to Ready
    // as their files land. Once per process — the helper guards that.
    __weak typeof(self) weakSelf = self;
    [ZELDABundledData prepareBundledDataInBackgroundWithCompletion:^{
        [weakSelf.collectionView reloadData];
    }];
}

// Landscape only — the picker is a landscape grid.
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskLandscape;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [_collectionView reloadData];
    if (!self.didPlayStartupAnimation) {
        // First appearance only: the tiles start faded + shrunk, and
        // viewDidAppear animates them in staggered (below).
        [_collectionView layoutIfNeeded];
        for (UICollectionViewCell *cell in _collectionView.visibleCells) {
            cell.alpha = 0.0;
            cell.transform = CGAffineTransformMakeScale(0.85, 0.85);
        }
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.didPlayStartupAnimation)
        return;
    self.didPlayStartupAnimation = YES;
    if (UIAccessibilityIsReduceMotionEnabled()) {
        for (UICollectionViewCell *cell in _collectionView.visibleCells) {
            cell.alpha = 1.0;
            cell.transform = CGAffineTransformIdentity;
        }
        return;
    }
    // Startup animation (v0.1.7 — the picker looked rigid/static):
    // the title fades + scales in, then the game tiles animate in
    // staggered. Quick and subtle — ~0.7 s total, no splash, no
    // delay to playing: the picker is interactive throughout, this
    // only animates.
    UIView *titleView = self.navigationItem.titleView;
    titleView.alpha = 0.0;
    titleView.transform = CGAffineTransformMakeScale(0.9, 0.9);
    [UIView animateWithDuration:0.35 delay:0.0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        titleView.alpha = 1.0;
        titleView.transform = CGAffineTransformIdentity;
    } completion:nil];
    NSArray<NSIndexPath *> *visible = [[_collectionView indexPathsForVisibleItems]
        sortedArrayUsingSelector:@selector(compare:)];
    NSTimeInterval delay = 0.12;
    for (NSIndexPath *indexPath in visible) {
        UICollectionViewCell *cell = [_collectionView cellForItemAtIndexPath:indexPath];
        if (cell == nil)
            continue;
        [UIView animateWithDuration:0.4 delay:delay options:UIViewAnimationOptionCurveEaseOut animations:^{
            cell.alpha = 1.0;
            cell.transform = CGAffineTransformIdentity;
        } completion:nil];
        delay += 0.06;
    }
}

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return [ZELDAGameRegistry allGames].count;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView
                  cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    ZELDAGameCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:kCellReuseId
                                                                    forIndexPath:indexPath];
    [cell configureWithGame:[ZELDAGameRegistry allGames][indexPath.item]];
    return cell;
}

- (CGSize)collectionView:(UICollectionView *)collectionView
                  layout:(UICollectionViewLayout *)collectionViewLayout
  sizeForItemAtIndexPath:(NSIndexPath *)indexPath {
    UICollectionViewFlowLayout *layout = (UICollectionViewFlowLayout *)collectionViewLayout;
    NSInteger columns = collectionView.bounds.size.width > collectionView.bounds.size.height ? 3 : 2;
    CGFloat totalSpacing = layout.sectionInset.left + layout.sectionInset.right +
                           layout.minimumInteritemSpacing * (columns - 1);
    CGFloat width = (collectionView.bounds.size.width - totalSpacing) / columns;
    return CGSizeMake(width, 230.0);
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    [collectionView deselectItemAtIndexPath:indexPath animated:YES];
    ZELDAGame *game = [ZELDAGameRegistry allGames][indexPath.item];
    switch ([game status]) {
        case ZELDAGameStatusReady: {
            EngineHostViewController *host = [[EngineHostViewController alloc] initWithGame:game];
            [self.navigationController pushViewController:host animated:YES];
            break;
        }
        case ZELDAGameStatusNeedsFile: {
            GameImportViewController *importVC = [[GameImportViewController alloc] initWithGame:game];
            [self.navigationController pushViewController:importVC animated:YES];
            break;
        }
        case ZELDAGameStatusNotInstalled: {
            UIAlertController *alert = [UIAlertController
                alertControllerWithTitle:game.title
                                 message:@"This game is not in the app yet — it comes in a later phase. A Link to the Past, Zelda II, The Minish Cap, EarthBound and Link's Awakening are playable in this build."
                          preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
            break;
        }
    }
}

@end
