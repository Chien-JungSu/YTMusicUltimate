#import "YTMDownloads.h"
#import "../YTMUPlaylistDownloader.h"
#import "../YTMUOfflinePlayerPage.h"
#import "../YTMUFolderPicker.h"
#import "../YTMULyrics.h"
#import "../YTMUGlass.h"
#import "../YTMUTabBar.h"
#import "../YTMUFolderBar.h"
#import "../YTMUPlayingIndicator.h"
#import "../YTMUOfflineMode.h"
#import "../YTMUOfflineBar.h"

static const CGFloat kNavigationBarSpace = 64; // See YTMTab.x
static const CGFloat kHeaderSpacing = 12;
static const CGFloat kTotalHeight = 18;
static const CGFloat kOfflineModeHeight = 40;
static const CGFloat kFolderCoverSize = 96;
static const CGFloat kCoverSize = 44;

@interface YTMDownloads () <UITextFieldDelegate, UINavigationControllerDelegate, UIImagePickerControllerDelegate>
@property (nonatomic, copy) NSArray<YTMUOfflineSong *> *folderSongs; // audioFiles are those that match the search
@property (nonatomic, copy) NSArray<YTMUOfflineSong *> *songsWithoutLyrics;
@property (nonatomic, strong) UISearchTextField *searchField;
@property (nonatomic, strong) UISwitch *offlineSwitch;
@property (nonatomic, strong) UILabel *offlineLabel;
@property (nonatomic, strong) UIStackView *folderInfo;
@property (nonatomic, strong) UILabel *totalLabel; // Instead of it for the songs of all folders
@property (nonatomic, strong) UIButton *folderCover;
@property (nonatomic, copy) NSString *folderCoverKey; // What it was made of
@property (nonatomic, strong) UILabel *folderName;
@property (nonatomic, strong) UILabel *folderCount;
@property (nonatomic, copy) NSString *pickingFolder;
@property (nonatomic, strong) NSLayoutConstraint *selectionBarBottom;
@property (nonatomic, strong) NSLayoutConstraint *selectionBarLeading;
@property (nonatomic, strong) NSLayoutConstraint *selectionBarTrailing;
@property (nonatomic, strong) NSCache<NSString *, UIImage *> *covers;
@property (nonatomic, copy) NSString *folder; // nil shows the songs of all folders
@property (nonatomic, strong) UIView *header;
@property (nonatomic, copy) NSString *markedPath; // Of the song that is marked as current
@property (nonatomic, strong) UIStackView *chips;
@property (nonatomic, strong) YTMUFolderBar *folderBar; // Instead of most chips with Liquid Glass
@property (nonatomic, strong) UIStackView *headerButtons;
@property (nonatomic, copy) NSArray<NSString *> *folders;
@property (nonatomic, strong) UIView *selectionBar;
@property (nonatomic, strong) UILabel *selectionLabel;
@property (nonatomic) BOOL isSelecting;
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedPaths;
@end

@implementation YTMDownloads

- (void)viewDidLoad {
    [super viewDidLoad];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:YTMUGlass.isEnabled ? UITableViewStyleGrouped : UITableViewStyleInsetGrouped];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = [UIColor colorWithRed:3/255.0 green:3/255.0 blue:3/255.0 alpha:1.0];
    [self.view addSubview:self.tableView];

    [NSLayoutConstraint activateConstraints:@[
        [self.tableView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [self.tableView.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [self.tableView.widthAnchor constraintEqualToAnchor:self.view.widthAnchor],
        [self.tableView.heightAnchor constraintEqualToAnchor:self.view.heightAnchor]
    ]];

    self.covers = [[NSCache alloc] init];
    self.selectedPaths = [NSMutableSet set];
    self.tableView.allowsMultipleSelectionDuringEditing = YES;
    if (YTMUGlass.isEnabled) self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self setUpHeader];
    [self maybeShowEmptyState];
    [self refreshAudioFiles];

    [self setUpSelectionBar];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(playerDidChange) name:YTMUOfflinePlayerDidChange object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadData) name:@"ReloadDataNotification" object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updateOfflineMode) name:YTMUOfflineModeDidChange object:nil];
}

- (void)maybeShowEmptyState {
    if (self.audioFiles.count == 0) {
        self.imageView = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"yt_outline_audio_48pt" inBundle:[NSBundle mainBundle] compatibleWithTraitCollection:nil]];
        self.imageView.contentMode = UIViewContentModeScaleAspectFit;
        self.imageView.tintColor = [[UIColor whiteColor] colorWithAlphaComponent:0.8];
        self.imageView.translatesAutoresizingMaskIntoConstraints = NO;
        [self.tableView addSubview:self.imageView];

        self.label = [[UILabel alloc] initWithFrame:CGRectZero];
        self.label.text = LOC(@"EMPTY");
        self.label.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.8];
        self.label.numberOfLines = 0;
        self.label.font = [UIFont systemFontOfSize:16];
        self.label.textAlignment = NSTextAlignmentCenter;
        self.label.translatesAutoresizingMaskIntoConstraints = NO;
        [self.label sizeToFit];
        [self.tableView addSubview:self.label];

        [NSLayoutConstraint activateConstraints:@[
            [self.imageView.centerXAnchor constraintEqualToAnchor:self.tableView.centerXAnchor],
            [self.imageView.bottomAnchor constraintEqualToAnchor:self.tableView.centerYAnchor constant:-30],
            [self.imageView.widthAnchor constraintEqualToConstant:48],
            [self.imageView.heightAnchor constraintEqualToConstant:48],

            [self.label.centerXAnchor constraintEqualToAnchor:self.tableView.centerXAnchor],
            [self.label.topAnchor constraintEqualToAnchor:self.imageView.bottomAnchor constant:20],
            [self.label.leadingAnchor constraintEqualToAnchor:self.tableView.leadingAnchor constant:20],
            [self.label.trailingAnchor constraintEqualToAnchor:self.tableView.trailingAnchor constant:-20],
        ]];
    }
}

- (void)scrollToTop {
    [self.searchField resignFirstResponder];
    [self.tableView setContentOffset:CGPointMake(0, -self.tableView.adjustedContentInset.top) animated:YES];
}

#pragma mark - Bars

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    YTMUOfflineBar.isCovered = self.isSelecting;
    [self updateBars];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateBars];
}

- (void)viewSafeAreaInsetsDidChange {
    [super viewSafeAreaInsetsDidChange];
    [self updateBars];
}

- (void)playerDidChange {
    [self updateBars];

    // Only a new song needs new rows, the bars of the current one move on from where they are
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    NSString *path = player.isActive ? player.currentSong.path : nil;
    if (path == self.markedPath || [path isEqualToString:self.markedPath]) {
        for (NSIndexPath *indexPath in self.tableView.indexPathsForVisibleRows) {
            if (!path || indexPath.section != 0 || indexPath.row >= (NSInteger)self.audioFiles.count) continue;
            if (![self.audioFiles[indexPath.row].path isEqualToString:path]) continue;
            UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];
            [YTMUPlayingIndicator showOnView:cell.imageView isVisible:YES isPlaying:player.isPlaying];
        }
        return;
    }
    self.markedPath = path;
    [self reloadTable];
}

// The app's own bars cover the bottom of this page
- (CGFloat)topOfBarsInView:(UIView *)view {
    CGFloat top = CGRectGetMaxY(self.view.bounds);
    if (view == self.view || view.hidden || view.alpha < 0.01) return top;

    // The floating one is larger than what is visible of it
    if ([view isKindOfClass:NSClassFromString(@"YTFloatingPivotBarView")] && [view respondsToSelector:@selector(contentView)]) {
        UIView *contentView = [(id)view contentView];
        if (CGRectGetHeight(contentView.bounds) > 0) view = contentView;
        CGRect frame = [view convertRect:view.bounds toView:self.view];
        BOOL isAtBottom = CGRectGetMinY(frame) > CGRectGetMidY(self.view.bounds) && CGRectGetMinY(frame) < top;
        return isAtBottom && CGRectGetHeight(frame) > 0 ? CGRectGetMinY(frame) : top;
    }
    if ([view isKindOfClass:NSClassFromString(@"YTPivotBarView")] || [view isKindOfClass:NSClassFromString(@"YTMMiniPlayerView")]) {
        CGRect frame = [view convertRect:view.bounds toView:self.view];
        BOOL isAtBottom = CGRectGetMinY(frame) > CGRectGetMidY(self.view.bounds) && CGRectGetMinY(frame) < top;
        return isAtBottom && CGRectGetHeight(frame) > 0 ? CGRectGetMinY(frame) : top;
    }
    for (UIView *subview in view.subviews) top = MIN(top, [self topOfBarsInView:subview]);
    return top;
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    YTMUOfflineBar.isCovered = NO;
}

- (void)updateBars {
    [YTMUOfflineBar update];
    if (!self.view.window) return;

    CGFloat margin = YTMUOfflineBar.margin;
    if (fabs(self.selectionBarLeading.constant - margin) > 0.5) {
        self.selectionBarLeading.constant = margin;
        self.selectionBarTrailing.constant = -margin;
    }

    CGFloat bottom = [self topOfBarsInView:self.view.window] - CGRectGetMaxY(self.view.bounds);
    BOOL showsBar = [YTMUOfflinePlayer sharedInstance].isActive || self.isSelecting;
    CGFloat covered = -bottom;
    if (YTMUGlass.isEnabled) {
        // Above the home indicator if there is no bar
        bottom = MIN(bottom, -self.view.safeAreaInsets.bottom) - kGlassSpacing;
        if (showsBar) covered = kGlassMiniPlayerHeight + kGlassSpacing - bottom;
    }
    if (fabs(self.selectionBarBottom.constant - bottom) > 0.5) self.selectionBarBottom.constant = bottom;

    UIEdgeInsets insets = self.tableView.contentInset;
    CGFloat inset = showsBar ? kMiniPlayerHeight : 0;
    // The songs continue below the bars. The table adds the safe area itself.
    if (YTMUGlass.isEnabled) inset = MAX(0, covered - self.view.safeAreaInsets.bottom);
    if (fabs(insets.bottom - inset) > 0.5) {
        insets.bottom = inset;
        self.tableView.contentInset = insets;
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)reloadData {
    [self refreshAudioFiles];
    [self reloadTable];
}

// Reloading a table forgets what was selected
- (void)reloadTable {
    [self.tableView reloadData];
    if (!self.isSelecting) return;

    NSMutableSet *existingPaths = [NSMutableSet set];
    for (YTMUOfflineSong *song in self.folderSongs) {
        if ([self.selectedPaths containsObject:song.path]) [existingPaths addObject:song.path];
    }
    [self.audioFiles enumerateObjectsUsingBlock:^(YTMUOfflineSong *song, NSUInteger index, BOOL *stop) {
        if (![existingPaths containsObject:song.path]) return;
        [self.tableView selectRowAtIndexPath:[NSIndexPath indexPathForRow:index inSection:0] animated:NO scrollPosition:UITableViewScrollPositionNone];
    }];
    self.selectedPaths = existingPaths;
    [self selectionDidChange];
}

- (void)refreshAudioFiles {
    NSArray<NSString *> *folders = [YTMUOfflineLibrary folders];
    if (self.folder.length > 0 && ![folders containsObject:self.folder]) self.folder = nil;

    self.folderSongs = [YTMUOfflineLibrary songsInFolder:self.folder];
    [self filterSongs];
    if (![folders isEqualToArray:self.folders]) {
        self.folders = folders;
        [self updateChips];
    }

    [self updateFolderInfo];
    [self updateHeaderHeight];
}

- (void)filterSongs {
    NSString *search = [self.searchField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSPredicate *predicate = [NSPredicate predicateWithBlock:^BOOL(YTMUOfflineSong *song, NSDictionary *bindings) {
        return search.length == 0 || [song matchesSearch:search];
    }];
    self.audioFiles = [[self.folderSongs filteredArrayUsingPredicate:predicate] mutableCopy];
    self.songsWithoutLyrics = [self.audioFiles filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(YTMUOfflineSong *song, NSDictionary *bindings) {
        return [YTMULyrics shouldFetchForSong:song];
    }]];

    // An empty folder has other rows there
    BOOL showsEmptyState = self.folderSongs.count == 0 && !self.folder;
    self.imageView.tintColor = showsEmptyState ? [[UIColor whiteColor] colorWithAlphaComponent:0.8] : [UIColor clearColor];
    self.label.textColor = self.imageView.tintColor;
}

- (void)didChangeSearch {
    [self filterSongs];
    [self reloadTable];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

#pragma mark - Table view stuff
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return self.folderSongs.count > 0 && self.audioFiles.count == 0 ? LOC(@"NO_RESULTS") : nil;
    return @"\n\n\n"; //Temporary, see YTMTab.x
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return section == 0 ? CGFLOAT_MIN : UITableViewAutomaticDimension;
}

// Not a section header, reloading the table would close the keyboard
- (void)setUpHeader {
    self.chips = [[UIStackView alloc] init];
    self.chips.spacing = 8;
    self.chips.translatesAutoresizingMaskIntoConstraints = NO;

    UIScrollView *scrollView = [[UIScrollView alloc] init];
    scrollView.showsHorizontalScrollIndicator = NO;
    scrollView.clipsToBounds = !YTMUGlass.isEnabled; // Glass gets larger while it is touched
    [scrollView addSubview:self.chips];

    UIButton *sortButton = [self buttonWithTitle:nil icon:@"arrow.up.arrow.down" action:@selector(chooseSort:)];
    sortButton.accessibilityLabel = LOC(@"SORT");
    UIButton *selectButton = [self buttonWithTitle:nil icon:@"checkmark.circle" action:@selector(startSelecting)];
    selectButton.accessibilityLabel = LOC(@"SELECT");
    UIButton *moreButton = [self buttonWithTitle:nil icon:@"ellipsis" action:@selector(showActions:)];
    moreButton.accessibilityLabel = LOC(@"MORE");
    if (@available(iOS 15.0, *)) {
        __weak YTMDownloads *weakSelf = self;
        __weak UIButton *weakButton = moreButton;
        // They change while something is downloaded, so they are looked up each time
        moreButton.menu = [UIMenu menuWithTitle:@"" children:@[[UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
            completion([weakSelf actionMenuFrom:weakButton]);
        }]]];
        moreButton.showsMenuAsPrimaryAction = YES;
        [moreButton removeTarget:self action:@selector(showActions:) forControlEvents:UIControlEventTouchUpInside];
    }
    UIButton *playButton = [self buttonWithTitle:LOC(@"PLAY") icon:@"play.fill" action:@selector(playAll)];
    UIButton *shuffleButton = [self buttonWithTitle:LOC(@"SHUFFLE") icon:@"shuffle" action:@selector(shuffleAll)];

    if (YTMUGlass.isEnabled) {
        playButton = [self glassButtonWithTitle:LOC(@"PLAY") icon:@"play.fill" isProminent:YES action:@selector(playAll)];
        shuffleButton = [self glassButtonWithTitle:LOC(@"SHUFFLE") icon:@"shuffle" isProminent:NO action:@selector(shuffleAll)];
        sortButton.backgroundColor = selectButton.backgroundColor = moreButton.backgroundColor = [UIColor clearColor];
    }

    self.headerButtons = [[UIStackView alloc] initWithArrangedSubviews:@[playButton, shuffleButton]];
    if (YTMUGlass.isEnabled) {
        UIStackView *pair = [[UIStackView alloc] initWithArrangedSubviews:@[sortButton, selectButton, moreButton]];
        [self.headerButtons addArrangedSubview:[YTMUGlass viewAround:pair insets:UIEdgeInsetsMake(0, 4, 0, 4)]];
    } else {
        [self.headerButtons addArrangedSubview:sortButton];
        [self.headerButtons addArrangedSubview:selectButton];
        [self.headerButtons addArrangedSubview:moreButton];
    }
    self.headerButtons.spacing = 8;

    self.searchField = [[UISearchTextField alloc] init];
    self.searchField.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.searchField.placeholder = LOC(@"SEARCH_SONGS");
    self.searchField.returnKeyType = UIReturnKeySearch;
    self.searchField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.searchField.delegate = self;
    [self.searchField addTarget:self action:@selector(didChangeSearch) forControlEvents:UIControlEventEditingChanged];

    self.totalLabel = [[UILabel alloc] init];
    self.totalLabel.textColor = [UIColor lightGrayColor];
    self.totalLabel.font = [UIFont systemFontOfSize:14];

    [self setUpFolderInfo];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[self.searchField, [self offlineModeRow], scrollView, self.folderInfo, self.totalLabel, self.headerButtons]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = kHeaderSpacing;
    stack.translatesAutoresizingMaskIntoConstraints = NO;

    self.header = [[UIView alloc] init];
    self.header.clipsToBounds = YES;
    self.header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.header addSubview:stack];

    // The table gives the header no width at first
    NSLayoutConstraint *trailing = [stack.trailingAnchor constraintEqualToAnchor:self.header.trailingAnchor constant:-16];
    trailing.priority = UILayoutPriorityDefaultHigh;

    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:self.header.topAnchor constant:kNavigationBarSpace],
        [stack.leadingAnchor constraintEqualToAnchor:self.header.leadingAnchor constant:16],
        trailing,

        [self.searchField.heightAnchor constraintEqualToConstant:36],
        [scrollView.heightAnchor constraintEqualToConstant:36],

        [self.chips.topAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.topAnchor],
        [self.chips.bottomAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.bottomAnchor],
        [self.chips.leadingAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.leadingAnchor],
        [self.chips.trailingAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.trailingAnchor],
        [self.chips.heightAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.heightAnchor],

        [self.totalLabel.heightAnchor constraintEqualToConstant:kTotalHeight],
        [self.headerButtons.heightAnchor constraintEqualToConstant:40],
        [playButton.widthAnchor constraintEqualToAnchor:shuffleButton.widthAnchor],
        [sortButton.widthAnchor constraintEqualToConstant:40],
        [selectButton.widthAnchor constraintEqualToConstant:40],
        [moreButton.widthAnchor constraintEqualToConstant:40]
    ]];
}

- (UIView *)offlineModeRow {
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightMedium];
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"wifi.slash" withConfiguration:configuration]];
    icon.tintColor = [UIColor whiteColor];
    icon.contentMode = UIViewContentModeCenter;

    UILabel *title = [[UILabel alloc] init];
    title.text = LOC(@"OFFLINE_MODE");
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    self.offlineLabel = [[UILabel alloc] init];
    self.offlineLabel.textColor = [UIColor lightGrayColor];
    self.offlineLabel.font = [UIFont systemFontOfSize:12];
    self.offlineLabel.adjustsFontSizeToFitWidth = YES;
    self.offlineLabel.minimumScaleFactor = 0.8;
    UIStackView *labels = [[UIStackView alloc] initWithArrangedSubviews:@[title, self.offlineLabel]];
    labels.axis = UILayoutConstraintAxisVertical;
    labels.spacing = 1;

    self.offlineSwitch = [[UISwitch alloc] init];
    self.offlineSwitch.accessibilityLabel = LOC(@"OFFLINE_MODE");
    [self.offlineSwitch addTarget:self action:@selector(didSwitchOfflineMode) forControlEvents:UIControlEventValueChanged];
    [self.offlineSwitch setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.offlineSwitch setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[icon, labels, self.offlineSwitch]];
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 12;
    row.layoutMarginsRelativeArrangement = YES;
    row.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(0, 4, 0, 4);
    [row.heightAnchor constraintEqualToConstant:kOfflineModeHeight].active = YES;
    [icon.widthAnchor constraintEqualToConstant:26].active = YES;
    [self updateOfflineMode];
    return row;
}

- (void)updateOfflineMode {
    if (self.offlineSwitch.isOn != YTMUOfflineMode.isOn) [self.offlineSwitch setOn:YTMUOfflineMode.isOn animated:YES];
    self.offlineLabel.text = YTMUOfflineMode.isOn || YTMUOfflineMode.isConnected ? LOC(@"OFFLINE_MODE_DESC") : LOC(@"NO_CONNECTION");
}

- (void)didSwitchOfflineMode {
    YTMUOfflineMode.isOn = self.offlineSwitch.isOn;
}

- (void)updateHeaderHeight {
    self.folderInfo.hidden = !self.folder;
    self.totalLabel.hidden = self.folder || self.folderSongs.count == 0;
    self.headerButtons.hidden = self.folderSongs.count == 0;

    CGFloat height = kNavigationBarSpace + 36 + kHeaderSpacing + kOfflineModeHeight + kHeaderSpacing + 36 + kHeaderSpacing;
    if (!self.folderInfo.hidden) height += kFolderCoverSize + kHeaderSpacing;
    if (!self.totalLabel.hidden) height += kTotalHeight + kHeaderSpacing;
    if (!self.headerButtons.hidden) height += 40 + kHeaderSpacing;
    if (self.tableView.tableHeaderView && CGRectGetHeight(self.header.frame) == height) return;

    self.header.frame = CGRectMake(0, 0, CGRectGetWidth(self.tableView.bounds), height);
    self.tableView.tableHeaderView = self.header; // Only setting it again changes the height
}

#pragma mark - Folder cover

- (void)setUpFolderInfo {
    self.folderCover = [UIButton buttonWithType:UIButtonTypeCustom];
    self.folderCover.imageView.contentMode = UIViewContentModeScaleAspectFill;
    self.folderCover.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    self.folderCover.tintColor = [UIColor lightGrayColor];
    self.folderCover.layer.cornerRadius = 6;
    self.folderCover.clipsToBounds = YES;
    self.folderCover.accessibilityLabel = LOC(@"CHANGE_COVER");
    [self.folderCover addTarget:self action:@selector(changeCover) forControlEvents:UIControlEventTouchUpInside];

    self.folderName = [[UILabel alloc] init];
    self.folderName.textColor = [UIColor whiteColor];
    self.folderName.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
    self.folderName.numberOfLines = 2;
    self.folderCount = [[UILabel alloc] init];
    self.folderCount.textColor = [UIColor lightGrayColor];
    self.folderCount.font = [UIFont systemFontOfSize:14];

    UIButton *changeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [changeButton setTitle:LOC(@"CHANGE_COVER") forState:UIControlStateNormal];
    changeButton.tintColor = [UIColor whiteColor];
    changeButton.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    [changeButton addTarget:self action:@selector(changeCover) forControlEvents:UIControlEventTouchUpInside];

    if (YTMUGlass.isEnabled) {
        changeButton = [YTMUGlass buttonWithTitle:LOC(@"CHANGE_COVER") icon:nil size:13 isProminent:NO];
        [changeButton addTarget:self action:@selector(changeCover) forControlEvents:UIControlEventTouchUpInside];
        [changeButton.heightAnchor constraintEqualToConstant:30].active = YES;
        self.folderCover.layer.cornerRadius = 14;
    }

    UIStackView *labels = [[UIStackView alloc] initWithArrangedSubviews:@[self.folderName, self.folderCount, changeButton]];
    labels.axis = UILayoutConstraintAxisVertical;
    if (YTMUGlass.isEnabled) [labels setCustomSpacing:6 afterView:self.folderCount];
    labels.alignment = UIStackViewAlignmentLeading;

    self.folderInfo = [[UIStackView alloc] initWithArrangedSubviews:@[self.folderCover, labels]];
    self.folderInfo.alignment = UIStackViewAlignmentCenter;
    self.folderInfo.spacing = 14;
    [NSLayoutConstraint activateConstraints:@[
        [self.folderCover.widthAnchor constraintEqualToConstant:kFolderCoverSize],
        [self.folderCover.heightAnchor constraintEqualToConstant:kFolderCoverSize]
    ]];
}

- (void)updateFolderInfo {
    NSString *count = [NSString stringWithFormat:LOC(@"SONG_COUNT"), (long)self.folderSongs.count];
    NSString *size = [YTMUOfflineLibrary sizeOfSongs:self.folderSongs];
    NSArray<YTMUOfflineSong *> *songs = self.folderSongs;
    self.totalLabel.text = self.folderCount.text = [NSString stringWithFormat:@"%@ · %@", count, size];
    if (songs.count > 0) [YTMUOfflineLibrary durationOfSongs:songs completion:^(NSString *duration) {
        if (songs != self.folderSongs) return; // Another folder is shown now
        self.totalLabel.text = self.folderCount.text = [NSString stringWithFormat:@"%@ · %@ · %@", count, duration, size];
    }];

    if (!self.folder) return;
    self.folderName.text = [YTMUOfflineLibrary displayNameOfFolder:self.folder];

    // Drawing it takes a moment, and this is called whenever a song is saved
    NSMutableArray<YTMUOfflineSong *> *coverSongs = [NSMutableArray array];
    BOOL isCustom = [YTMUOfflineLibrary hasCustomCoverOfFolder:self.folder];
    for (YTMUOfflineSong *song in isCustom ? @[] : self.folderSongs) {
        if ([[NSFileManager defaultManager] fileExistsAtPath:song.coverURL.path]) [coverSongs addObject:song];
        if (coverSongs.count == 4) break;
    }
    NSString *key = [NSString stringWithFormat:@"%@/%d/%@", self.folder, isCustom, [[coverSongs valueForKey:@"path"] componentsJoinedByString:@"/"]];
    if ([key isEqualToString:self.folderCoverKey]) return;
    self.folderCoverKey = key;

    UIImage *cover = [YTMUOfflineLibrary coverOfFolder:self.folder songs:coverSongs];
    [self.folderCover setImage:cover ? [cover imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal] : [UIImage systemImageNamed:@"music.note.list"] forState:UIControlStateNormal];
}

- (void)changeCover {
    NSString *folder = self.folder;
    NSMutableArray *options = [NSMutableArray arrayWithObject:LOC(@"CHOOSE_PHOTO")];
    if ([YTMUOfflineLibrary hasCustomCoverOfFolder:folder]) [options addObject:LOC(@"REMOVE_COVER")];

    [YTMUFolderPicker chooseFrom:options title:LOC(@"CHANGE_COVER") completion:^(NSUInteger index) {
        if (index == 1) {
            [YTMUOfflineLibrary setCover:nil ofFolder:folder];
            [self reloadData];
            return;
        }

        self.pickingFolder = folder;
        UIImagePickerController *picker = [[UIImagePickerController alloc] init];
        picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
        picker.allowsEditing = YES; // Lets the user crop it to a square
        picker.delegate = self;
        [self presentViewController:picker animated:YES completion:nil];
    }];
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey, id> *)info {
    [picker dismissViewControllerAnimated:YES completion:nil];
    UIImage *image = info[UIImagePickerControllerEditedImage] ?: info[UIImagePickerControllerOriginalImage];
    BOOL success = image && [YTMUOfflineLibrary setCover:image ofFolder:self.pickingFolder];
    self.folderCoverKey = nil;
    [self reloadData];
    if (!success) [self showToast:LOC(@"SOME_FAILED")];
}

#pragma mark - Folders

// The first two are all songs and the default folder
- (void)updateChips {
    NSMutableArray<NSString *> *titles = [NSMutableArray arrayWithObjects:LOC(@"ALL_FOLDERS"), [YTMUOfflineLibrary displayNameOfFolder:@""], nil];
    [titles addObjectsFromArray:self.folders];
    NSUInteger selectedIndex = !self.folder ? 0 : self.folder.length == 0 ? 1 : [self.folders indexOfObject:self.folder] + 2;

    if (YTMUGlass.isEnabled) {
        [self updateFolderBarWithTitles:titles selectedIndex:selectedIndex];
        return;
    }

    for (UIView *chip in self.chips.arrangedSubviews) [chip removeFromSuperview];
    [titles enumerateObjectsUsingBlock:^(NSString *title, NSUInteger index, BOOL *stop) {
        UIButton *chip = [self chipWithTitle:title isSelected:index == selectedIndex action:@selector(didTapChip:)];
        chip.tag = index;
        [self.chips addArrangedSubview:chip];
    }];

    UIButton *addChip = [self chipWithTitle:@"+" isSelected:NO action:@selector(createFolder)];
    addChip.accessibilityLabel = LOC(@"NEW_FOLDER");
    [self.chips addArrangedSubview:addChip];
}

// Its lens flows from folder to folder, so it has to stay the same view when another one is chosen
- (void)updateFolderBarWithTitles:(NSArray<NSString *> *)titles selectedIndex:(NSUInteger)selectedIndex {
    if (![self.folderBar.titles isEqualToArray:titles]) {
        for (UIView *chip in self.chips.arrangedSubviews) [chip removeFromSuperview];

        self.folderBar = [[YTMUFolderBar alloc] initWithTitles:titles];
        [self.folderBar addTarget:self action:@selector(didChooseFolder:) forControlEvents:UIControlEventValueChanged];
        [self.chips addArrangedSubview:self.folderBar];

        UIButton *addButton = [self chipWithTitle:@"+" isSelected:NO action:@selector(createFolder)];
        addButton.accessibilityLabel = LOC(@"NEW_FOLDER");
        [self.chips addArrangedSubview:addButton];
    }
    self.folderBar.selectedIndex = selectedIndex;
}

- (void)didChooseFolder:(YTMUFolderBar *)folderBar {
    [self showFolderAtIndex:folderBar.selectedIndex];
}

- (UIButton *)chipWithTitle:(NSString *)title isSelected:(BOOL)isSelected action:(SEL)action {
    if (YTMUGlass.isEnabled) {
        UIButton *chip = [YTMUGlass buttonWithTitle:title icon:nil size:14 isProminent:isSelected];
        if (isSelected) chip.accessibilityTraits |= UIAccessibilityTraitSelected;
        [chip addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
        return chip;
    }

    UIButton *chip = [UIButton buttonWithType:UIButtonTypeSystem];
    [chip setTitle:title forState:UIControlStateNormal];
    [chip setTitleColor:isSelected ? [UIColor blackColor] : [UIColor whiteColor] forState:UIControlStateNormal];
    chip.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    chip.backgroundColor = isSelected ? [UIColor whiteColor] : [UIColor colorWithWhite:1.0 alpha:0.12];
    chip.layer.cornerRadius = 8;
    chip.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
    if (isSelected) chip.accessibilityTraits |= UIAccessibilityTraitSelected;
    [chip addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return chip;
}

- (void)didTapChip:(UIButton *)chip {
    [self showFolderAtIndex:chip.tag];
}

- (void)showFolderAtIndex:(NSInteger)index {
    if (index <= 0) {
        [self showFolder:nil];
    } else {
        [self showFolder:index == 1 ? @"" : self.folders[index - 2]];
    }
}

- (void)showFolder:(NSString *)folder {
    [self stopSelecting];
    self.folder = folder;
    self.folders = nil; // Updates the chips as well
    [self reloadData];
}

- (void)createFolder {
    [YTMUFolderPicker createFolderWithSuggestedName:nil completion:^(NSString *folder) {
        self.searchField.text = nil;
        [self showFolder:folder];
    }];
}

- (void)renameFolder {
    NSString *folder = self.folder;
    [YTMUFolderPicker askNameWithTitle:LOC(@"RENAME_FOLDER") text:folder completion:^(NSString *name) {
        NSString *newFolder = [YTMUOfflineLibrary renameFolder:folder to:name];
        if (newFolder) {
            [self showFolder:newFolder];
        } else {
            [self showToast:LOC(@"FOLDER_NAME_INVALID")];
        }
    }];
}

- (void)deleteFolder {
    NSString *folder = self.folder;
    YTAlertView *alertView = [NSClassFromString(@"YTAlertView") confirmationDialogWithAction:^{
        BOOL success = [YTMUOfflineLibrary deleteFolder:folder];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self showFolder:success ? nil : folder];
            if (!success) [self showToast:LOC(@"SOME_FAILED")];
        });
    }
    actionTitle:LOC(@"DELETE")];
    alertView.title = [NSString stringWithFormat:@"%@: %@", LOC(@"DELETE_FOLDER"), folder];
    alertView.subtitle = [NSString stringWithFormat:LOC(@"DELETE_FOLDER_MESSAGE"), [YTMUOfflineLibrary displayNameOfFolder:@""]];
    [alertView show];
}

- (void)showToast:(NSString *)message {
    [[[NSClassFromString(@"YTMToastController") alloc] init] showMessage:message];
}

#pragma mark - Selecting songs

- (void)setUpSelectionBar {
    self.selectionLabel = [[UILabel alloc] init];
    self.selectionLabel.textColor = [UIColor whiteColor];
    self.selectionLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    self.selectionLabel.adjustsFontSizeToFitWidth = YES;

    NSArray<UIButton *> *buttons = @[
        [self barButtonWithIcon:@"xmark" label:LOC(@"CANCEL") action:@selector(stopSelecting)],
        [self barButtonWithIcon:@"checkmark.circle" label:LOC(@"SELECT_ALL") action:@selector(selectAllSongs)],
        [self barButtonWithIcon:@"folder" label:LOC(@"MOVE_TO_FOLDER") action:@selector(moveSelectedSongs)],
        [self barButtonWithIcon:@"trash" label:LOC(@"DELETE") action:@selector(deleteSelectedSongs)]
    ];
    buttons[3].tintColor = [UIColor systemRedColor];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[buttons[0], self.selectionLabel, buttons[1], buttons[2], buttons[3]]];
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 8;
    stack.translatesAutoresizingMaskIntoConstraints = NO;

    self.selectionBar = [[UIView alloc] init];
    if (YTMUGlass.isEnabled) {
        self.selectionLabel.textAlignment = NSTextAlignmentCenter;
        UIStackView *actions = [[UIStackView alloc] initWithArrangedSubviews:@[buttons[1], buttons[2], buttons[3]]];
        for (UIView *view in stack.arrangedSubviews) [view removeFromSuperview];
        [stack addArrangedSubview:[YTMUGlass viewAround:buttons[0] insets:UIEdgeInsetsMake(4, 4, 4, 4)]];
        [stack addArrangedSubview:[YTMUGlass viewAround:self.selectionLabel insets:UIEdgeInsetsMake(0, 12, 0, 12)]];
        [stack addArrangedSubview:[YTMUGlass viewAround:actions insets:UIEdgeInsetsMake(4, 8, 4, 8)]];
        stack.alignment = UIStackViewAlignmentFill;
    } else {
        self.selectionBar.backgroundColor = [UIColor colorWithWhite:0.18 alpha:1.0];
    }
    self.selectionBar.hidden = YES;
    self.selectionBar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.selectionBar addSubview:stack];
    [self.view addSubview:self.selectionBar];

    // In the place of the mini player
    self.selectionBarBottom = [self.selectionBar.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor];
    self.selectionBarLeading = [self.selectionBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:YTMUOfflineBar.margin];
    self.selectionBarTrailing = [self.selectionBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-YTMUOfflineBar.margin];
    CGFloat barMargin = YTMUGlass.isEnabled ? 0 : 8;
    NSMutableArray *constraints = [NSMutableArray arrayWithArray:@[
        [self.selectionBar.heightAnchor constraintEqualToConstant:YTMUGlass.isEnabled ? kGlassMiniPlayerHeight : kMiniPlayerHeight],
        self.selectionBarBottom,
        self.selectionBarLeading,
        self.selectionBarTrailing,
        [stack.leadingAnchor constraintEqualToAnchor:self.selectionBar.leadingAnchor constant:barMargin],
        [stack.trailingAnchor constraintEqualToAnchor:self.selectionBar.trailingAnchor constant:-barMargin],
        [stack.centerYAnchor constraintEqualToAnchor:self.selectionBar.centerYAnchor]
    ]];
    for (UIButton *button in buttons) {
        [constraints addObject:[button.widthAnchor constraintEqualToConstant:44]];
        [constraints addObject:[button.heightAnchor constraintEqualToConstant:44]];
    }
    [NSLayoutConstraint activateConstraints:constraints];
}

- (UIButton *)barButtonWithIcon:(NSString *)icon label:(NSString *)label action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setImage:[UIImage systemImageNamed:icon] forState:UIControlStateNormal];
    button.tintColor = [UIColor whiteColor];
    button.accessibilityLabel = label;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)startSelecting {
    if (self.isSelecting) return;
    self.isSelecting = YES;
    [self.selectedPaths removeAllObjects];
    [self.tableView setEditing:NO animated:NO]; // A swiped row counts as editing as well
    [self.tableView setEditing:YES animated:YES];
    self.selectionBar.hidden = NO;
    YTMUOfflineBar.isCovered = YES;
    [self selectionDidChange];
    [self updateBars];
}

- (void)stopSelecting {
    if (!self.isSelecting) return;
    self.isSelecting = NO;
    [self.selectedPaths removeAllObjects];
    [self.tableView setEditing:NO animated:YES];
    self.selectionBar.hidden = YES;
    YTMUOfflineBar.isCovered = NO;
    [self updateBars];
}

- (void)selectionDidChange {
    NSString *count = [NSString stringWithFormat:LOC(@"SONG_COUNT"), (long)self.selectedPaths.count];
    self.selectionLabel.text = [NSString stringWithFormat:@"%@ · %@", count, [YTMUOfflineLibrary sizeOfSongs:[self selectedSongs]]];
}

- (void)selectAllSongs {
    // Only those that are listed, others may be selected from before searching
    NSSet *listedPaths = [NSSet setWithArray:[self.audioFiles valueForKey:@"path"]];
    if ([listedPaths isSubsetOfSet:self.selectedPaths]) {
        [self.selectedPaths minusSet:listedPaths];
    } else {
        [self.selectedPaths unionSet:listedPaths];
    }
    [self reloadTable];
}

- (NSArray<YTMUOfflineSong *> *)selectedSongs {
    return [self.folderSongs filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(YTMUOfflineSong *song, NSDictionary *bindings) {
        return [self.selectedPaths containsObject:song.path];
    }]];
}

- (void)moveSelectedSongs {
    [self moveSongs:[self selectedSongs]];
}

- (void)moveSongs:(NSArray<YTMUOfflineSong *> *)songs {
    if (songs.count == 0) return;
    NSString *title = [NSString stringWithFormat:@"%@ (%@)", LOC(@"MOVE_TO_FOLDER"), [NSString stringWithFormat:LOC(@"SONG_COUNT"), (long)songs.count]];

    [YTMUFolderPicker chooseFolderWithTitle:title suggestedName:nil excluding:self.folder completion:^(NSString *folder) {
        BOOL success = [YTMUOfflineLibrary moveSongs:songs toFolder:folder];
        [self stopSelecting];
        [self reloadData];
        [self showToast:success ? LOC(@"DONE") : LOC(@"SOME_FAILED")];
    }];
}

- (void)deleteSelectedSongs {
    [self confirmDeletingSongs:[self selectedSongs]];
}

- (void)confirmDeletingSongs:(NSArray<YTMUOfflineSong *> *)songs {
    if (songs.count == 0) return;

    YTAlertView *alertView = [NSClassFromString(@"YTAlertView") confirmationDialogWithAction:^{
        BOOL success = [YTMUOfflineLibrary removeSongs:songs];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self stopSelecting];
            [self reloadData];
            if (!success) [self showToast:LOC(@"SOME_FAILED")];
        });
    }
    actionTitle:LOC(@"DELETE")];
    alertView.title = @"YTMusicUltimate";
    NSString *name = songs.count == 1 ? songs.firstObject.name : [NSString stringWithFormat:LOC(@"SONG_COUNT"), (long)songs.count];
    alertView.subtitle = [NSString stringWithFormat:LOC(@"DELETE_MESSAGE"), name];
    [alertView show];
}

#pragma mark - Header buttons

- (UIButton *)buttonWithTitle:(NSString *)title icon:(NSString *)icon action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightSemibold];
    [button setPreferredSymbolConfiguration:configuration forImageInState:UIControlStateNormal];
    [button setImage:[UIImage systemImageNamed:icon] forState:UIControlStateNormal];
    if (title) [button setTitle:[@" " stringByAppendingString:title] forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    button.titleLabel.adjustsFontSizeToFitWidth = YES;
    button.tintColor = [UIColor whiteColor];
    button.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    button.layer.cornerRadius = 20;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (UIButton *)glassButtonWithTitle:(NSString *)title icon:(NSString *)icon isProminent:(BOOL)isProminent action:(SEL)action {
    UIButton *button = [YTMUGlass buttonWithTitle:title icon:icon size:15 isProminent:isProminent];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)playAll {
    [YTMUOfflinePlayer sharedInstance].isShuffled = NO;
    [self playIndex:0];
}

- (void)shuffleAll {
    if (self.audioFiles.count == 0) return;
    [YTMUOfflinePlayer sharedInstance].isShuffled = YES;
    [self playIndex:arc4random_uniform((uint32_t)self.audioFiles.count)];
}

- (void)playIndex:(NSUInteger)index {
    [self playSongs:[self.audioFiles copy] startingAt:index];
}

- (void)playSongs:(NSArray<YTMUOfflineSong *> *)songs startingAt:(NSUInteger)index {
    if (index >= songs.count) return;
    [[YTMUOfflinePlayer sharedInstance] playSongs:songs startingAt:index];
    [YTMUOfflinePlayerPage presentFrom:self];
}

- (void)chooseSort:(UIButton *)sender {
    NSArray *titles = @[LOC(@"SORT_NEWEST"), LOC(@"SORT_OLDEST"), LOC(@"SORT_TITLE"), LOC(@"SORT_ARTIST")]; // Same order as YTMUOfflineSort

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:LOC(@"SORT") message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    sheet.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    for (NSUInteger i = 0; i < titles.count; i++) {
        NSString *title = YTMUOfflineLibrary.sort == (YTMUOfflineSort)i ? [@"✓ " stringByAppendingString:titles[i]] : titles[i];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            YTMUOfflineLibrary.sort = i;
            [self reloadData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = sender;
    sheet.popoverPresentationController.sourceRect = sender.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return UITableViewAutomaticDimension;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) {
        return self.audioFiles.count;
    }

    if (section == 1) {
        return self.folderSongs.count == 0 ? [self actions].count : 0; // Otherwise in the menu of the header
    }

    return 0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"cell"];
    }

    if (indexPath.section == 0 && indexPath.row < self.audioFiles.count) {
        YTMUOfflineSong *song = self.audioFiles[indexPath.row];
        YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
        BOOL isCurrent = player.isActive && [player.currentSong.path isEqualToString:song.path];

        cell.textLabel.text = song.title;
        cell.textLabel.numberOfLines = 2;
        cell.textLabel.textColor = [UIColor whiteColor];
        // Shows the folder where songs of several folders are listed
        NSMutableArray<NSString *> *details = [NSMutableArray array];
        if (song.artist.length > 0) [details addObject:song.artist];
        if (!self.folder && song.folder.length > 0) [details addObject:song.folder];
        [details addObject:[YTMUOfflineLibrary sizeOfSongs:@[song]]];
        cell.detailTextLabel.text = [details componentsJoinedByString:@" · "];
        cell.detailTextLabel.lineBreakMode = NSLineBreakByTruncatingMiddle; // Keeps the size visible
        cell.detailTextLabel.textColor = [UIColor lightGrayColor];
        cell.textLabel.font = [UIFont systemFontOfSize:17 weight:isCurrent ? UIFontWeightSemibold : UIFontWeightRegular];
        if (YTMUGlass.isEnabled) {
            [YTMUGlass styleCell:cell isHighlighted:isCurrent];
        } else {
            cell.backgroundColor = [[UIColor grayColor] colorWithAlphaComponent:isCurrent ? 0.5 : 0.25];
        }

        UIImage *cover = [self.covers objectForKey:song.path];
        if (!cover) {
            cover = [self roundedImage:[song loadCover]];
            if (cover) [self.covers setObject:cover forKey:song.path];
        }
        cell.imageView.image = cover ?: [self emptyCover];
        [YTMUPlayingIndicator showOnView:cell.imageView isVisible:isCurrent isPlaying:player.isPlaying];
    }

    else if (indexPath.section == 1) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"cell0"];
        NSDictionary *data = [self actions][indexPath.row];

        cell.textLabel.text = data[@"title"];
        cell.textLabel.textColor = [UIColor whiteColor];
        cell.textLabel.adjustsFontSizeToFitWidth = YES;
        cell.imageView.image = [UIImage systemImageNamed:data[@"icon"]];
        cell.imageView.tintColor = [data[@"isDestructive"] boolValue] ? [UIColor redColor] : [UIColor colorWithRed:30.0/255.0 green:150.0/255.0 blue:245.0/255.0 alpha:1.0];
        if (YTMUGlass.isEnabled) {
            [YTMUGlass styleCell:cell isHighlighted:NO];
        } else {
            cell.backgroundColor = [[UIColor grayColor] colorWithAlphaComponent:0.25];
        }
    }

    return cell;
}

// In the menu next to the buttons to sort and select, or as rows where there are no songs
- (NSArray<NSDictionary *> *)actions {
    YTMUPlaylistDownloader *playlist = [YTMUPlaylistDownloader sharedInstance];
    NSString *playlistTitle = playlist.isRunning ? [NSString stringWithFormat:LOC(@"PLAYLIST_STOP"), (long)playlist.finishedCount, (long)playlist.totalCount] : LOC(@"DOWNLOAD_PLAYLIST");

    NSMutableArray *actions = [NSMutableArray array];
    [actions addObject:@{@"title": playlistTitle, @"icon": playlist.isRunning ? @"stop.circle" : @"square.and.arrow.down.on.square", @"action": @"downloadPlaylist"}];
    if (self.folder.length > 0) {
        [actions addObject:@{@"title": LOC(@"RENAME_FOLDER"), @"icon": @"pencil", @"action": @"renameFolder"}];
        [actions addObject:@{@"title": LOC(@"DELETE_FOLDER"), @"icon": @"folder.badge.minus", @"action": @"deleteFolder", @"isDestructive": @YES}];
    }
    if (YTMULyrics.isDownloading) {
        [actions addObject:@{@"title": LOC(@"LYRICS_STOP"), @"icon": @"stop.circle", @"action": @"stopLyrics"}];
    } else if (self.songsWithoutLyrics.count > 0) {
        NSString *title = [NSString stringWithFormat:LOC(@"LYRICS_DOWNLOAD"), (long)self.songsWithoutLyrics.count];
        [actions addObject:@{@"title": title, @"icon": @"quote.bubble", @"action": @"downloadLyrics"}];
    }
    if (self.audioFiles.count > 0) {
        [actions addObject:@{@"title": LOC(@"SHARE_ALL"), @"icon": @"square.and.arrow.up.on.square", @"action": @"shareAll:"}];
        [actions addObject:@{@"title": LOC(@"REMOVE_ALL"), @"icon": @"trash", @"action": @"removeAll", @"isDestructive": @YES}];
    }
    return actions;
}

- (void)performAction:(NSDictionary *)action from:(UIView *)sender {
    [[UIApplication sharedApplication] sendAction:NSSelectorFromString(action[@"action"]) to:self from:sender forEvent:nil];
}

- (NSArray<UIMenuElement *> *)actionMenuFrom:(UIView *)sender {
    NSMutableArray<UIAction *> *actions = [NSMutableArray array];
    NSMutableArray<UIAction *> *destructiveActions = [NSMutableArray array];
    for (NSDictionary *data in [self actions]) {
        BOOL isDestructive = [data[@"isDestructive"] boolValue];
        UIAction *action = [UIAction actionWithTitle:data[@"title"] image:[UIImage systemImageNamed:data[@"icon"]] identifier:nil handler:^(UIAction *menuAction) {
            [self performAction:data from:sender];
        }];
        if (isDestructive) action.attributes = UIMenuElementAttributesDestructive;
        [isDestructive ? destructiveActions : actions addObject:action];
    }
    // Apart from the others
    UIMenu *destructiveMenu = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:destructiveActions];
    return destructiveActions.count > 0 ? [actions arrayByAddingObject:(id)destructiveMenu] : actions;
}

// Before iOS 15
- (void)showActions:(UIButton *)sender {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    sheet.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    for (NSDictionary *data in [self actions]) {
        UIAlertActionStyle style = [data[@"isDestructive"] boolValue] ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault;
        [sheet addAction:[UIAlertAction actionWithTitle:data[@"title"] style:style handler:^(UIAlertAction *action) {
            [self performAction:data from:sender];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = sender;
    sheet.popoverPresentationController.sourceRect = sender.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (UIImage *)emptyCover {
    static UIImage *emptyCover;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        CGRect rect = CGRectMake(0, 0, kCoverSize, kCoverSize);
        emptyCover = [[[UIGraphicsImageRenderer alloc] initWithSize:rect.size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
            [[UIColor colorWithWhite:1.0 alpha:0.12] setFill];
            [[UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:6] fill];
            UIImage *note = [[UIImage systemImageNamed:@"music.note"] imageWithTintColor:[UIColor lightGrayColor] renderingMode:UIImageRenderingModeAlwaysOriginal];
            [note drawAtPoint:CGPointMake((kCoverSize - note.size.width) / 2, (kCoverSize - note.size.height) / 2)];
        }];
        emptyCover = [emptyCover imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    });
    return emptyCover;
}

- (UIImage *)roundedImage:(UIImage *)image {
    // The cover may not be there (yet). Drawing it with an invalid size crashes on iOS 17 and newer.
    if (image.size.width <= 0 || image.size.height <= 0) return nil;

    CGFloat scaleFactor = kCoverSize / MAX(image.size.width, image.size.height);
    CGRect rect = CGRectMake(0, 0, image.size.width * scaleFactor, image.size.height * scaleFactor);

    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:rect.size];
    UIImage *roundedImage = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:6] addClip];
        [image drawInRect:rect];
    }];
    return [roundedImage imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        UIContextualAction *shareAction = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"" handler:^(UIContextualAction * _Nonnull action, __kindof UIView * _Nonnull sourceView, void (^ _Nonnull completionHandler)(BOOL)) {
            [self showActivityViewControllerForIndexPath:indexPath];
            completionHandler(YES);
        }];
        shareAction.image = [UIImage systemImageNamed:@"square.and.arrow.up"];
        shareAction.backgroundColor = [UIColor systemBlueColor];

        UIContextualAction *renameAction = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"" handler:^(UIContextualAction * _Nonnull action, __kindof UIView * _Nonnull sourceView, void (^ _Nonnull completionHandler)(BOOL)) {
            [self renameFileForIndexPath:indexPath];
            completionHandler(YES);
        }];
        renameAction.image = [UIImage systemImageNamed:@"pencil"];
        renameAction.backgroundColor = [UIColor systemOrangeColor];

        UIContextualAction *deleteAction = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"" handler:^(UIContextualAction * _Nonnull action, __kindof UIView * _Nonnull sourceView, void (^ _Nonnull completionHandler)(BOOL)) {
            [self deleteFileForIndexPath:indexPath];
            completionHandler(YES);
        }];
        deleteAction.image = [UIImage systemImageNamed:@"trash"];

        YTMUOfflineSong *song = self.audioFiles[indexPath.row];
        UIContextualAction *moveAction = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"" handler:^(UIContextualAction * _Nonnull action, __kindof UIView * _Nonnull sourceView, void (^ _Nonnull completionHandler)(BOOL)) {
            [self moveSongs:@[song]];
            completionHandler(YES);
        }];
        moveAction.image = [UIImage systemImageNamed:@"folder"];
        moveAction.backgroundColor = [UIColor systemIndigoColor];

        UISwipeActionsConfiguration *configuration = [UISwipeActionsConfiguration configurationWithActions:@[deleteAction, moveAction, renameAction, shareAction]];
        configuration.performsFirstActionWithFullSwipe = YES;

        return configuration;
    } else {
        return nil;
    }
}

- (void)showActivityViewControllerForIndexPath:(NSIndexPath *)indexPath {
    NSURL *audioURL = self.audioFiles[indexPath.row].audioURL;

    [self activityControllerWithObjects:@[audioURL] sender:[self.tableView cellForRowAtIndexPath:indexPath]];
}

- (void)renameFileForIndexPath:(NSIndexPath *)indexPath {
    YTMUOfflineSong *song = self.audioFiles[indexPath.row];

    UITextView *textView = [[UITextView alloc] init];
    textView.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.15];
    textView.layer.cornerRadius = 3.0;
    textView.layer.borderWidth = 1.0;
    textView.layer.borderColor = [[UIColor grayColor] colorWithAlphaComponent:0.5].CGColor;
    textView.textColor = [UIColor whiteColor];
    textView.text = song.name;
    textView.editable = YES;
    textView.scrollEnabled = YES;
    textView.textAlignment = NSTextAlignmentNatural;
    textView.font = [UIFont systemFontOfSize:14.0];

    YTAlertView *alertView = [NSClassFromString(@"YTAlertView") confirmationDialogWithAction:^{
        BOOL success = [YTMUOfflineLibrary renameSong:song to:textView.text];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self reloadData];
            [self showToast:success ? LOC(@"DONE") : LOC(@"SOME_FAILED")];
        });
    }
    actionTitle:LOC(@"RENAME")];
    alertView.title = @"YTMusicUltimate";

    UIView *customView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, alertView.frameForDialog.size.width - 50, 75)];
    textView.frame = customView.frame;
    [customView addSubview:textView];

    alertView.customContentView = customView;
    [alertView show];
}

- (void)deleteFileForIndexPath:(NSIndexPath *)indexPath {
    [self confirmDeletingSongs:@[self.audioFiles[indexPath.row]]];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == 0;
}

- (NSIndexPath *)tableView:(UITableView *)tableView willSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    return self.isSelecting && indexPath.section != 0 ? nil : indexPath;
}

- (void)tableView:(UITableView *)tableView didDeselectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!self.isSelecting || indexPath.section != 0) return;
    [self.selectedPaths removeObject:self.audioFiles[indexPath.row].path];
    [self selectionDidChange];
}

- (BOOL)tableView:(UITableView *)tableView shouldHighlightRowAtIndexPath:(NSIndexPath *)indexPath {
    return YES;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.isSelecting) {
        [self.selectedPaths addObject:self.audioFiles[indexPath.row].path];
        [self selectionDidChange];
        return;
    }

    if (indexPath.section == 0) {
        // A found song is followed by the rest of the folder
        [self.searchField resignFirstResponder];
        [self playSongs:self.folderSongs startingAt:[self.folderSongs indexOfObjectIdenticalTo:self.audioFiles[indexPath.row]]];
    }

    if (indexPath.section == 1) {
        [self performAction:[self actions][indexPath.row] from:[tableView cellForRowAtIndexPath:indexPath]];
    }

    [tableView deselectRowAtIndexPath:indexPath animated:YES];
}

- (void)downloadPlaylist {
    if ([YTMUPlaylistDownloader sharedInstance].isRunning) {
        [[YTMUPlaylistDownloader sharedInstance] stop];
        return;
    }

    UITextField *textField = [[UITextField alloc] init];
    textField.placeholder = @"https://music.youtube.com/playlist?list=...";
    NSString *lastBrowseID = [YTMUPlaylistDownloader sharedInstance].lastBrowseID;
    if (lastBrowseID) textField.text = [@"https://music.youtube.com/playlist?list=" stringByAppendingString:[lastBrowseID substringFromIndex:2]];
    textField.borderStyle = UITextBorderStyleRoundedRect;
    textField.keyboardType = UIKeyboardTypeURL;
    textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    textField.autocorrectionType = UITextAutocorrectionTypeNo;
    textField.clearButtonMode = UITextFieldViewModeAlways;
    textField.font = [UIFont systemFontOfSize:14.0];

    YTAlertView *alertView = [NSClassFromString(@"YTAlertView") confirmationDialogWithAction:^{
        NSString *link = textField.text;
        dispatch_async(dispatch_get_main_queue(), ^{
            [[YTMUPlaylistDownloader sharedInstance] startWithLink:link];
        });
    }
    actionTitle:LOC(@"PLAYLIST_LOAD")];
    alertView.title = LOC(@"PLAYLIST_PASTE_LINK");

    UIView *customView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, alertView.frameForDialog.size.width - 50, 40)];
    textField.frame = customView.bounds;
    [customView addSubview:textField];

    alertView.customContentView = customView;
    [alertView show];
}

- (void)downloadLyrics {
    [YTMULyrics downloadForSongs:self.songsWithoutLyrics completion:^(NSUInteger foundCount, BOOL failed) {
        [self reloadData];
        [self showToast:failed ? LOC(@"LYRICS_FAILED") : [NSString stringWithFormat:LOC(@"LYRICS_DONE"), (long)foundCount]];
    }];
    [self reloadData];
}

- (void)stopLyrics {
    [YTMULyrics stopDownloading];
}

- (void)shareAll:(UIView *)sender {
    [self activityControllerWithObjects:[self.audioFiles valueForKey:@"audioURL"] sender:sender];
}

// Only those that are listed
- (void)removeAll {
    [self confirmDeletingSongs:[self.audioFiles copy]];
}

- (void)activityControllerWithObjects:(NSArray<id> *)items sender:(UIView *)sender {
    if (items.count == 0) return;

    UIActivityViewController *activityVC = [[UIActivityViewController alloc] initWithActivityItems:items applicationActivities:nil];
    activityVC.excludedActivityTypes = @[UIActivityTypeAssignToContact, UIActivityTypePrint];

    UIPopoverPresentationController *popover = activityVC.popoverPresentationController;
    if (popover && sender) {
        popover.sourceView = sender;
        popover.sourceRect = CGRectMake(CGRectGetWidth(sender.bounds) - 10.0, CGRectGetMidY(sender.bounds), 1.0, 1.0);
        popover.permittedArrowDirections = UIPopoverArrowDirectionRight;
    }

    [self presentViewController:activityVC animated:YES completion:nil];
}

@end
