#import "YTMDownloads.h"
#import "../YTMUPlaylistDownloader.h"
#import "../YTMUOfflinePlayerPage.h"

static const CGFloat kMiniPlayerHeight = 64;
static const CGFloat kNavigationBarSpace = 64; // See YTMTab.x

@interface YTMDownloads ()
@property (nonatomic, strong) YTMUOfflineMiniPlayer *miniPlayer;
@property (nonatomic, strong) NSLayoutConstraint *miniPlayerBottom;
@property (nonatomic, strong) NSCache<NSString *, UIImage *> *covers;
@end

@implementation YTMDownloads

- (void)viewDidLoad {
    [super viewDidLoad];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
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
    [self maybeShowEmptyState];
    [self refreshAudioFiles];

    self.miniPlayer = [[YTMUOfflineMiniPlayer alloc] init];
    self.miniPlayer.viewController = self;
    self.miniPlayer.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.miniPlayer];
    self.miniPlayerBottom = [self.miniPlayer.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor];
    [NSLayoutConstraint activateConstraints:@[
        [self.miniPlayer.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.miniPlayer.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.miniPlayer.heightAnchor constraintEqualToConstant:kMiniPlayerHeight],
        self.miniPlayerBottom
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(playerDidChange) name:YTMUOfflinePlayerDidChange object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadData) name:@"ReloadDataNotification" object:nil];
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

#pragma mark - Mini player

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self updateMiniPlayerPosition];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateMiniPlayerPosition];
}

- (void)playerDidChange {
    [self updateMiniPlayerPosition];
    [self.tableView reloadData]; // Marks the current song
}

// The app's own bars cover the bottom of this page
- (CGFloat)topOfBarsInView:(UIView *)view {
    CGFloat top = CGRectGetMaxY(self.view.bounds);
    if (view == self.view || view.hidden || view.alpha < 0.01) return top;

    if ([view isKindOfClass:NSClassFromString(@"YTPivotBarView")] || [view isKindOfClass:NSClassFromString(@"YTMMiniPlayerView")]) {
        CGRect frame = [view convertRect:view.bounds toView:self.view];
        BOOL isAtBottom = CGRectGetMinY(frame) > CGRectGetMidY(self.view.bounds) && CGRectGetMinY(frame) < top;
        return isAtBottom && CGRectGetHeight(frame) > 0 ? CGRectGetMinY(frame) : top;
    }
    for (UIView *subview in view.subviews) top = MIN(top, [self topOfBarsInView:subview]);
    return top;
}

- (void)updateMiniPlayerPosition {
    if (!self.view.window) return;

    CGFloat bottom = [self topOfBarsInView:self.view.window] - CGRectGetMaxY(self.view.bounds);
    if (fabs(self.miniPlayerBottom.constant - bottom) > 0.5) self.miniPlayerBottom.constant = bottom;

    UIEdgeInsets insets = self.tableView.contentInset;
    CGFloat inset = self.miniPlayer.hidden ? 0 : kMiniPlayerHeight;
    if (insets.bottom != inset) {
        insets.bottom = inset;
        self.tableView.contentInset = insets;
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)reloadData {
    [self refreshAudioFiles];
    [self.tableView reloadData];
}

- (void)refreshAudioFiles {
    self.audioFiles = [[YTMUOfflinePlayer savedSongs] mutableCopy];

    self.imageView.tintColor = self.audioFiles.count == 0 ? [[UIColor whiteColor] colorWithAlphaComponent:0.8] : [UIColor clearColor];
    self.label.textColor = self.audioFiles.count == 0 ? [[UIColor whiteColor] colorWithAlphaComponent:0.8] : [UIColor clearColor];
}

#pragma mark - Table view stuff
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"\n\n" : nil; //Temporary, see YTMTab.x
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section == 1 ? @"\n\n\n" : nil; //Temporary, see YTMTab.x
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return section == 0 && self.audioFiles.count > 0 ? kNavigationBarSpace + 56 : UITableViewAutomaticDimension;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    if (section != 0 || self.audioFiles.count == 0) return nil;

    UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self buttonWithTitle:LOC(@"PLAY") icon:@"play.fill" action:@selector(playAll)],
        [self buttonWithTitle:LOC(@"SHUFFLE") icon:@"shuffle" action:@selector(shuffleAll)],
        [self buttonWithTitle:LOC(@"SORT") icon:@"arrow.up.arrow.down" action:@selector(chooseSort:)]
    ]];
    buttons.distribution = UIStackViewDistributionFillEqually;
    buttons.spacing = 8;
    buttons.translatesAutoresizingMaskIntoConstraints = NO;

    UIView *header = [[UIView alloc] init];
    [header addSubview:buttons];
    [NSLayoutConstraint activateConstraints:@[
        [buttons.leadingAnchor constraintEqualToAnchor:header.leadingAnchor],
        [buttons.trailingAnchor constraintEqualToAnchor:header.trailingAnchor],
        [buttons.topAnchor constraintEqualToAnchor:header.topAnchor constant:kNavigationBarSpace],
        [buttons.heightAnchor constraintEqualToConstant:40]
    ]];
    return header;
}

- (UIButton *)buttonWithTitle:(NSString *)title icon:(NSString *)icon action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightSemibold];
    [button setPreferredSymbolConfiguration:configuration forImageInState:UIControlStateNormal];
    [button setImage:[UIImage systemImageNamed:icon] forState:UIControlStateNormal];
    [button setTitle:[@" " stringByAppendingString:title] forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    button.titleLabel.adjustsFontSizeToFitWidth = YES;
    button.tintColor = [UIColor whiteColor];
    button.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    button.layer.cornerRadius = 20;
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
    if (index >= self.audioFiles.count) return;
    [[YTMUOfflinePlayer sharedInstance] playSongs:[self.audioFiles copy] startingAt:index];
    [YTMUOfflinePlayerPage presentFrom:self];
}

- (void)chooseSort:(UIButton *)sender {
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    NSArray *titles = @[LOC(@"SORT_NEWEST"), LOC(@"SORT_OLDEST"), LOC(@"SORT_TITLE"), LOC(@"SORT_ARTIST")]; // Same order as YTMUOfflineSort

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:LOC(@"SORT") message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    sheet.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    for (NSUInteger i = 0; i < titles.count; i++) {
        NSString *title = player.sort == (YTMUOfflineSort)i ? [@"✓ " stringByAppendingString:titles[i]] : titles[i];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            player.sort = i;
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
        return self.audioFiles.count == 0 ? 1 : 3; // Nothing to share or remove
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
        BOOL isCurrent = player.isActive && [player.currentSong.fileName isEqualToString:song.fileName];

        cell.textLabel.text = song.title;
        cell.textLabel.numberOfLines = 2;
        cell.textLabel.textColor = [UIColor whiteColor];
        cell.detailTextLabel.text = song.artist;
        cell.detailTextLabel.textColor = [UIColor lightGrayColor];
        cell.backgroundColor = [[UIColor grayColor] colorWithAlphaComponent:isCurrent ? 0.5 : 0.25];

        UIImageView *playingView = isCurrent ? [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:player.isPlaying ? @"speaker.2.fill" : @"speaker.fill"]] : nil;
        playingView.tintColor = [UIColor whiteColor];
        cell.accessoryView = playingView;

        UIImage *cover = [self.covers objectForKey:song.fileName];
        if (!cover) {
            cover = [self roundedImage:[song loadCover]];
            if (cover) [self.covers setObject:cover forKey:song.fileName];
        }
        cell.imageView.image = cover;
    }

    else if (indexPath.section == 1) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"cell0"];
        YTMUPlaylistDownloader *playlist = [YTMUPlaylistDownloader sharedInstance];
        NSString *playlistTitle = playlist.isRunning ? [NSString stringWithFormat:LOC(@"PLAYLIST_STOP"), (long)playlist.finishedCount, (long)playlist.totalCount] : LOC(@"DOWNLOAD_PLAYLIST");
        NSArray *settingsData = @[
            @{@"title": playlistTitle, @"icon": playlist.isRunning ? @"stop.circle" : @"square.and.arrow.down.on.square"},
            @{@"title": LOC(@"SHARE_ALL"), @"icon": @"square.and.arrow.up.on.square"},
            @{@"title": LOC(@"REMOVE_ALL"), @"icon": @"trash"},
        ];

        NSDictionary *data = settingsData[indexPath.row];

        cell.textLabel.text = data[@"title"];
        cell.textLabel.textColor = [UIColor whiteColor];
        cell.textLabel.adjustsFontSizeToFitWidth = YES;
        cell.imageView.image = [UIImage systemImageNamed:data[@"icon"]];
        cell.imageView.tintColor = indexPath.row == 2 ? [UIColor redColor] : [UIColor colorWithRed:30.0/255.0 green:150.0/255.0 blue:245.0/255.0 alpha:1.0];
        cell.backgroundColor = [[UIColor grayColor] colorWithAlphaComponent:0.25];
    }

    return cell;
}

- (UIImage *)roundedImage:(UIImage *)image {
    // The cover may not be there (yet). Drawing it with an invalid size crashes on iOS 17 and newer.
    if (image.size.width <= 0 || image.size.height <= 0) return nil;

    CGFloat scaleFactor = 37.5 / MAX(image.size.width, image.size.height);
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

        UISwipeActionsConfiguration *configuration = [UISwipeActionsConfiguration configurationWithActions:@[deleteAction, renameAction, shareAction]];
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
    NSURL *documentsURL = [[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] lastObject];
    YTMUOfflineSong *song = self.audioFiles[indexPath.row];
    NSURL *audioURL = song.audioURL;
    NSURL *coverURL = song.coverURL;

    UITextView *textView = [[UITextView alloc] init];
    textView.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.15];
    textView.layer.cornerRadius = 3.0;
    textView.layer.borderWidth = 1.0;
    textView.layer.borderColor = [[UIColor grayColor] colorWithAlphaComponent:0.5].CGColor;
    textView.textColor = [UIColor whiteColor];
    textView.text = song.fileName.stringByDeletingPathExtension;
    textView.editable = YES;
    textView.scrollEnabled = YES;
    textView.textAlignment = NSTextAlignmentNatural;
    textView.font = [UIFont systemFontOfSize:14.0];

    YTAlertView *alertView = [NSClassFromString(@"YTAlertView") confirmationDialogWithAction:^{
        NSString *newName = [textView.text stringByReplacingOccurrencesOfString:@"/" withString:@""];
        NSString *extension = [audioURL pathExtension];

        NSURL *newAudioURL = [documentsURL URLByAppendingPathComponent:[NSString stringWithFormat:@"YTMusicUltimate/%@.%@", newName, extension]];
        NSURL *newCoverURL = [documentsURL URLByAppendingPathComponent:[NSString stringWithFormat:@"YTMusicUltimate/%@.png", newName]];

        NSError *error = nil;
        [[NSFileManager defaultManager] moveItemAtURL:audioURL toURL:newAudioURL error:&error];
        [[NSFileManager defaultManager] moveItemAtURL:coverURL toURL:newCoverURL error:nil];

        if (!error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [[YTMUOfflinePlayer sharedInstance] didRenameFile:audioURL.lastPathComponent to:newAudioURL.lastPathComponent];
                [self reloadData];
                [[[NSClassFromString(@"YTMToastController") alloc] init] showMessage:LOC(@"DONE")];
            });
        }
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
    YTMUOfflineSong *song = self.audioFiles[indexPath.row];
    NSURL *audioURL = song.audioURL;
    NSURL *coverURL = song.coverURL;

    YTAlertView *alertView = [NSClassFromString(@"YTAlertView") confirmationDialogWithAction:^{
        BOOL audioRemoved = [[NSFileManager defaultManager] removeItemAtURL:audioURL error:nil];
        [[NSFileManager defaultManager] removeItemAtURL:coverURL error:nil]; // Not every song has one

        if (audioRemoved) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [[YTMUOfflinePlayer sharedInstance] didRemoveFile:audioURL.lastPathComponent];
                [self reloadData]; // The list may have changed since the row was swiped
            });
        }
    }
    actionTitle:LOC(@"DELETE")];
    alertView.title = @"YTMusicUltimate";
    alertView.subtitle = [NSString stringWithFormat:LOC(@"DELETE_MESSAGE"), song.fileName.stringByDeletingPathExtension];
    [alertView show];
}

- (BOOL)tableView:(UITableView *)tableView shouldHighlightRowAtIndexPath:(NSIndexPath *)indexPath {
    return YES;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        [self playIndex:indexPath.row];
    }

    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            [self downloadPlaylist];
        }

        if (indexPath.row == 1) {
            [self shareAll:indexPath];
        }

        if (indexPath.row == 2) {
            [self removeAll];
        }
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

- (void)shareAll:(NSIndexPath *)indexPath {
    NSURL *documentsURL = [[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] lastObject];
    NSURL *audiosFolder = [documentsURL URLByAppendingPathComponent:@"YTMusicUltimate"];

    NSArray<NSURL *> *files = [[NSFileManager defaultManager] contentsOfDirectoryAtURL:audiosFolder
                                                               includingPropertiesForKeys:@[NSURLNameKey, NSURLIsDirectoryKey]
                                                                                  options:NSDirectoryEnumerationSkipsHiddenFiles
                                                                                    error:nil];

    NSPredicate *predicate = [NSPredicate predicateWithFormat:@"pathExtension.lowercaseString == 'm4a' || pathExtension.lowercaseString == 'mp3'"];
    files = [files filteredArrayUsingPredicate:predicate];

    [self activityControllerWithObjects:files sender:[self.tableView cellForRowAtIndexPath:indexPath]];
}

- (void)removeAll {
    NSURL *documentsURL = [[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] lastObject];
    NSURL *audiosFolder = [documentsURL URLByAppendingPathComponent:@"YTMusicUltimate"];

    YTAlertView *alertView = [NSClassFromString(@"YTAlertView") confirmationDialogWithAction:^{
        BOOL audiosRemoved = [[NSFileManager defaultManager] removeItemAtURL:audiosFolder error:nil];

        if (audiosRemoved) {
            [self.audioFiles removeAllObjects];
            self.imageView.tintColor = [[UIColor whiteColor] colorWithAlphaComponent:0.8];
            self.label.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.8];
            dispatch_async(dispatch_get_main_queue(), ^{
                [[YTMUOfflinePlayer sharedInstance] didRemoveFile:nil];
                [self.tableView reloadData];
            });
        }
    }
    actionTitle:LOC(@"DELETE")];
    alertView.title = @"YTMusicUltimate";
    alertView.subtitle = [NSString stringWithFormat:LOC(@"DELETE_MESSAGE"), LOC(@"ALL_DOWNLOADS")];
    [alertView show];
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
