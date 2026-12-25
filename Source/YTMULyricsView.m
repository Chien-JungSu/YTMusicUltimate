#import "YTMULyricsView.h"
#import "YTMULyrics.h"
#import "YTMUOfflinePlayer.h"
#import "YTMUFolderPicker.h"
#import "Headers/YTMToastController.h"
#import "Headers/Localization.h"

static const NSUInteger kMaxResults = 12;

@interface YTMULyricsView () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *searchButton;
@property (nonatomic, strong) UIButton *changeButton;
@property (nonatomic, strong) YTMULyrics *lyrics;
@property (nonatomic) NSInteger currentLine;
@property (nonatomic, strong) NSDate *scrollDate; // When the user last scrolled
@end

@implementation YTMULyricsView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.currentLine = -1;

    self.tableView = [[UITableView alloc] init];
    self.tableView.backgroundColor = [UIColor clearColor];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.showsVerticalScrollIndicator = NO;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.changeButton = [self buttonWithFrame:CGRectMake(0, 0, 0, 60)];
    self.tableView.tableFooterView = self.changeButton;

    self.statusLabel = [[UILabel alloc] init];
    self.statusLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.7];
    self.statusLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.numberOfLines = 0;
    self.searchButton = [self buttonWithFrame:CGRectZero];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[self.statusLabel, self.searchButton]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;

    for (UIView *view in @[self.tableView, stack]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [self.tableView.topAnchor constraintEqualToAnchor:self.topAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [self.searchButton.heightAnchor constraintEqualToConstant:44]
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(didSaveLyrics:) name:YTMULyricsDidSave object:nil];
    return self;
}

- (UIButton *)buttonWithFrame:(CGRect)frame {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.frame = frame;
    button.tintColor = [UIColor whiteColor];
    button.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [button setTitle:LOC(@"CHOOSE_LYRICS") forState:UIControlStateNormal];
    [button addTarget:self action:@selector(chooseLyrics) forControlEvents:UIControlEventTouchUpInside];
    return button;
}

#pragma mark - Lyrics

- (void)setSong:(YTMUOfflineSong *)song {
    if (song == _song) return;
    _song = song;
    [self showLyrics:song ? [YTMULyrics savedForSong:song] : nil];
    if (!song || self.lyrics) return;

    [self showStatus:LOC(@"LYRICS_SEARCHING")];
    __weak YTMULyricsView *weakSelf = self;
    [YTMULyrics fetchForSong:song completion:^(YTMULyricsResult result) {
        if (weakSelf.song != song || weakSelf.lyrics) return; // Found ones are shown by didSaveLyrics:
        [weakSelf showStatus:LOC(result == YTMULyricsFailed ? @"LYRICS_FAILED" : @"LYRICS_NOT_FOUND")];
    }];
}

- (void)didSaveLyrics:(NSNotification *)notification {
    if (self.song && [notification.object isEqual:self.song.name]) [self showLyrics:[YTMULyrics savedForSong:self.song]];
}

- (void)showStatus:(NSString *)status {
    self.statusLabel.text = status;
    self.statusLabel.superview.hidden = NO;
    self.tableView.hidden = YES;
}

- (void)showLyrics:(YTMULyrics *)lyrics {
    self.lyrics = lyrics;
    self.currentLine = -1;
    self.scrollDate = nil;
    self.statusLabel.superview.hidden = YES;
    self.tableView.hidden = NO;
    self.changeButton.hidden = !lyrics;
    [self.tableView reloadData];
    [self.tableView setContentOffset:CGPointZero animated:NO];
    [self refreshTime];
}

- (void)refreshTime {
    if (!self.lyrics.isSynced || self.hidden || !self.window) return;

    // The time is only refreshed a few times per second, being early looks better than being late
    NSInteger line = [self.lyrics lineIndexAtTime:[YTMUOfflinePlayer sharedInstance].currentTime + 0.25];
    if (line == self.currentLine) return;
    self.currentLine = line;

    for (NSIndexPath *indexPath in self.tableView.indexPathsForVisibleRows) {
        UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];
        [UIView transitionWithView:cell.textLabel duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
            cell.textLabel.textColor = [self colorOfLine:indexPath.row];
        } completion:nil];
    }

    BOOL isUserScrolling = self.tableView.isTracking || (self.scrollDate && -self.scrollDate.timeIntervalSinceNow < 3);
    if (line >= 0 && !isUserScrolling) {
        [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:line inSection:0] atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
    }
}

- (UIColor *)colorOfLine:(NSInteger)line {
    if (!self.lyrics.isSynced || line == self.currentLine) return [UIColor whiteColor];
    return [UIColor colorWithWhite:1.0 alpha:line < self.currentLine ? 0.6 : 0.35];
}

#pragma mark - Choosing others

- (void)chooseLyrics {
    YTMUOfflineSong *song = self.song;
    if (!song) return;

    [YTMUFolderPicker askNameWithTitle:LOC(@"CHOOSE_LYRICS") text:[NSString stringWithFormat:@"%@ %@", song.artist, song.title] completion:^(NSString *query) {
        if ([query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].length == 0) return;

        [YTMULyrics search:query completion:^(NSArray<NSDictionary *> *results) {
            if (results.count == 0) {
                [self showToast:LOC(results ? @"LYRICS_NOT_FOUND" : @"LYRICS_FAILED")];
                return;
            }

            results = [results subarrayWithRange:NSMakeRange(0, MIN(results.count, kMaxResults))];
            NSMutableArray *titles = [NSMutableArray array];
            for (NSDictionary *result in results) [titles addObject:[YTMULyrics descriptionOfResult:result]];
            [YTMUFolderPicker chooseFrom:titles title:song.title completion:^(NSUInteger index) {
                if (![YTMULyrics saveResult:results[index] forSong:song]) [self showToast:LOC(@"SOME_FAILED")];
            }];
        }];
    }];
}

- (void)showToast:(NSString *)message {
    [[[NSClassFromString(@"YTMToastController") alloc] init] showMessage:message];
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.lyrics.lines.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"line"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"line"];
        cell.backgroundColor = [UIColor clearColor];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
        cell.textLabel.numberOfLines = 0;
    }
    NSString *text = self.lyrics.lines[indexPath.row].text;
    cell.textLabel.text = text.length > 0 ? text : self.lyrics.isSynced ? @"♪" : @" ";
    cell.textLabel.textColor = [self colorOfLine:indexPath.row];
    return cell;
}

// Cells are prepared before they are visible, the line may have changed since
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    cell.textLabel.textColor = [self colorOfLine:indexPath.row];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!self.lyrics.isSynced) return;
    self.scrollDate = nil;
    [[YTMUOfflinePlayer sharedInstance] seekToTime:self.lyrics.lines[indexPath.row].time];
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    self.scrollDate = [NSDate date];
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    self.scrollDate = [NSDate date];
}

@end
