#import "YTMULyricsView.h"
#import "YTMULyrics.h"
#import "YTMULyricsLineView.h"
#import "YTMULyricsCard.h"
#import "YTMULyricsVideo.h"
#import "YTMUKTV.h"
#import "YTMUOfflinePlayer.h"
#import "YTMUAutoDownloader.h"
#import "YTMUNowLyrics.h"
#import "YTMUFolderPicker.h"
#import "YTMUGlass.h"
#import "Headers/Localization.h"

static const NSUInteger kMaxResults = 12;
static const CGFloat kOptionsHeight = 32;
static const CGFloat kLineMargin = 11;
static const CGFloat kFadeHeight = 28;
static const CGFloat kGlassOptionSize = 44;
static const NSUInteger kMaxSelected = 8; // So that the picture stays readable

@interface YTMUJapaneseLyricsCell : UITableViewCell
@property (nonatomic, strong) YTMULyricsLineView *lineView;
@end

@implementation YTMUJapaneseLyricsCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.backgroundColor = [UIColor clearColor];
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.lineView = [[YTMULyricsLineView alloc] init];
    [self.contentView addSubview:self.lineView];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.lineView.frame = CGRectInset(self.contentView.bounds, 16, kLineMargin);
}

@end

// Of lines that are chosen for sharing
@interface YTMUSelectedLineBackground : UIView
@end

@implementation YTMUSelectedLineBackground

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    UIView *box = [[UIView alloc] init];
    box.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.22];
    box.layer.cornerRadius = 10;
    [self addSubview:box];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.subviews.firstObject.frame = CGRectInset(self.bounds, 4, 2);
}

@end

@interface YTMULyricsView () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *searchButton;
@property (nonatomic, strong) UIButton *changeButton;
@property (nonatomic, strong) YTMULyrics *lyrics;
@property (nonatomic) NSInteger currentLine;
@property (nonatomic, strong) UIStackView *options;
@property (nonatomic, strong) UIButton *furiganaButton;
@property (nonatomic, strong) UIButton *romajiButton;
@property (nonatomic, strong) NSLayoutConstraint *tableTop;
@property (nonatomic, strong) NSLayoutConstraint *statusCenter;
@property (nonatomic, strong) UIButton *singButton;
@property (nonatomic, strong) UIStackView *glassOptions; // The buttons with their own glass each, instead of the options
@property (nonatomic, copy) NSArray<UIView *> *japaneseGlassOptions; // The others are there for all lyrics
@property (nonatomic, strong) UIView *toast;
@property (nonatomic, strong) NSLayoutConstraint *glassOptionsBottom;
@property (nonatomic, strong) UIView *fadingView; // Contains the table
@property (nonatomic, strong) CAGradientLayer *fade;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSArray<YTMUJapaneseWord *> *> *words; // By line
@property (nonatomic, strong) YTMULyricsLineView *measuringView;
@property (nonatomic) CGFloat measuredWidth;
@property (nonatomic, strong) NSDate *scrollDate; // When the user last scrolled
@property (nonatomic, strong) NSMutableIndexSet *selectedLines; // For sharing, nil while none are chosen
@property (nonatomic, strong) UIStackView *selectionBar;
@property (nonatomic, strong) UIButton *shareButton;
@property (nonatomic, strong) NSLayoutConstraint *selectionBarBottom;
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

    self.words = [NSMutableDictionary dictionary];
    self.measuringView = [[YTMULyricsLineView alloc] init];
    self.furiganaButton = [self optionWithTitle:@"あ" isOn:YTMUJapanese.showsFurigana];
    self.romajiButton = [self optionWithTitle:@"Aa" isOn:YTMUJapanese.showsRomaji];
    self.furiganaButton.accessibilityLabel = LOC(@"FURIGANA");
    self.romajiButton.accessibilityLabel = LOC(@"ROMAJI");
    self.singButton = [self optionWithTitle:nil isOn:NO];
    [self.singButton removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
    [self.singButton addTarget:self action:@selector(sing) forControlEvents:UIControlEventTouchUpInside];
    [self.singButton setImage:[UIImage systemImageNamed:@"music.mic" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    self.singButton.tintColor = [UIColor whiteColor];
    self.singButton.accessibilityLabel = LOC(@"KTV");
    self.options = [[UIStackView alloc] initWithArrangedSubviews:@[self.furiganaButton, self.romajiButton, self.singButton]];
    self.options.spacing = 8;
    self.options.distribution = UIStackViewDistributionFillEqually;
    self.options.hidden = YES;
    [self.tableView addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(didHoldLine:)]];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[self.statusLabel, self.searchButton]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;

    for (UIView *view in @[self.tableView, stack, self.options]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:view];
    }
    self.statusCenter = [stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor];
    self.tableTop = [self.tableView.topAnchor constraintEqualToAnchor:self.topAnchor];
    [NSLayoutConstraint activateConstraints:@[
        self.tableTop,
        [self.options.topAnchor constraintEqualToAnchor:self.topAnchor],
        [self.options.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [self.options.heightAnchor constraintEqualToConstant:kOptionsHeight],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        self.statusCenter,
        [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [self.searchButton.heightAnchor constraintEqualToConstant:44]
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(didSaveLyrics:) name:YTMULyricsDidSave object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(japaneseDidChange) name:YTMUJapaneseDidChange object:nil];
    return self;
}

- (UIScrollView *)scrollView {
    return self.tableView;
}

- (BOOL)isAtTop {
    return self.tableView.hidden || self.tableView.contentOffset.y <= 1 - self.tableView.contentInset.top;
}

#pragma mark - Liquid Glass

// The lines fade out at the top and continue below the panel of the page, the options are above it
- (void)useGlass {
    if (!YTMUGlass.isEnabled || self.fadingView) return;

    self.fadingView = [[UIView alloc] initWithFrame:self.bounds];
    self.fadingView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.fade = [CAGradientLayer layer];
    self.fade.colors = @[(id)[UIColor clearColor].CGColor, (id)[UIColor blackColor].CGColor];
    self.fadingView.layer.mask = self.fade;
    [self insertSubview:self.fadingView atIndex:0];

    [self.tableView removeFromSuperview];
    self.tableView.translatesAutoresizingMaskIntoConstraints = YES;
    self.tableView.frame = self.fadingView.bounds;
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [self.fadingView addSubview:self.tableView];

    [self.options removeFromSuperview];
    self.glassOptions = [[UIStackView alloc] init];
    self.glassOptions.spacing = 12;
    self.glassOptions.translatesAutoresizingMaskIntoConstraints = NO;
    // Next to them instead of below the last line, where it ends up behind them
    UIButton *shareButton = [self glassOptionWithIcon:@"square.and.arrow.up" label:LOC(@"SHARE_LYRICS") action:@selector(chooseLinesToShare)];
    UIButton *searchButton = [self glassOptionWithIcon:@"magnifyingglass" label:LOC(@"CHOOSE_LYRICS") action:@selector(chooseLyrics)];
    self.singButton = [self glassOptionWithIcon:@"music.mic" label:LOC(@"KTV") action:@selector(sing)];
    self.changeButton = nil;
    self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, kGlassOptionSize + 20)]; // The last line can be scrolled above them

    for (UIButton *button in @[self.singButton, shareButton, searchButton, self.furiganaButton, self.romajiButton]) {
        button.layer.cornerRadius = kGlassOptionSize / 2;
        button.contentEdgeInsets = UIEdgeInsetsZero;
        button.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        [button.widthAnchor constraintEqualToConstant:kGlassOptionSize].active = YES;
        [button.heightAnchor constraintEqualToConstant:kGlassOptionSize].active = YES;
        [self.glassOptions addArrangedSubview:[YTMUGlass viewAround:button insets:UIEdgeInsetsZero]];
    }
    self.japaneseGlassOptions = [self.glassOptions.arrangedSubviews subarrayWithRange:NSMakeRange(3, 2)];
    [self updateGlassOptions];
    [self addSubview:self.glassOptions];
    self.glassOptionsBottom = [self.glassOptions.bottomAnchor constraintEqualToAnchor:self.bottomAnchor];
    [NSLayoutConstraint activateConstraints:@[
        // The page of the offline player has its own margin
        [self.glassOptions.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:self.isForApp ? -16 : -4],
        self.glassOptionsBottom
    ]];
    [self updateOption:self.furiganaButton isOn:YTMUJapanese.showsFurigana];
    [self updateOption:self.romajiButton isOn:YTMUJapanese.showsRomaji];
}

- (UIButton *)glassOptionWithIcon:(NSString *)icon label:(NSString *)label action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setImage:[UIImage systemImageNamed:icon withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    button.tintColor = [UIColor whiteColor];
    button.accessibilityLabel = label;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)updateGlassOptions {
    self.glassOptions.hidden = !self.lyrics || self.tableView.hidden || self.selectedLines;
    self.glassOptions.arrangedSubviews.firstObject.hidden = !self.canSing;
    for (UIView *view in self.japaneseGlassOptions) view.hidden = !self.lyrics.isJapanese;
}

- (void)setBottomInset:(CGFloat)bottomInset {
    if (fabs(_bottomInset - bottomInset) < 0.5) return;
    _bottomInset = bottomInset;
    self.tableView.contentInset = UIEdgeInsetsMake(kFadeHeight, 0, bottomInset, 0);
    self.statusCenter.constant = -bottomInset / 2;
    self.glassOptionsBottom.constant = -bottomInset - 10;
    self.selectionBarBottom.constant = -bottomInset - 10;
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

#pragma mark - Japanese

- (UIButton *)optionWithTitle:(NSString *)title isOn:(BOOL)isOn {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    button.contentEdgeInsets = UIEdgeInsetsMake(0, 14, 0, 14);
    button.layer.cornerRadius = kOptionsHeight / 2;
    [button addTarget:self action:@selector(toggleOption:) forControlEvents:UIControlEventTouchUpInside];
    [self updateOption:button isOn:isOn];
    return button;
}

- (void)updateOption:(UIButton *)button isOn:(BOOL)isOn {
    [button setTitleColor:isOn ? [UIColor blackColor] : [UIColor whiteColor] forState:UIControlStateNormal];
    button.backgroundColor = [UIColor colorWithWhite:1.0 alpha:isOn ? 1.0 : self.glassOptions ? 0.0 : 0.15];
    button.accessibilityTraits = UIAccessibilityTraitButton | (isOn ? UIAccessibilityTraitSelected : 0);
}

- (void)toggleOption:(UIButton *)button {
    BOOL isFurigana = button == self.furiganaButton;
    BOOL isOn = isFurigana ? !YTMUJapanese.showsFurigana : !YTMUJapanese.showsRomaji;
    if (isFurigana) YTMUJapanese.showsFurigana = isOn;
    else YTMUJapanese.showsRomaji = isOn;
    if (isOn) [self showToast:LOC(@"READING_HINT")];
}

// An option, maybe on the page of the other player, or a reading
- (void)japaneseDidChange {
    [self updateOption:self.furiganaButton isOn:YTMUJapanese.showsFurigana];
    [self updateOption:self.romajiButton isOn:YTMUJapanese.showsRomaji];
    if (!self.lyrics) return;
    self.lyrics = [self.lyrics reloaded];
    [self.words removeAllObjects];
    [self reloadLines];
}

- (BOOL)showsFurigana {
    return self.lyrics.isJapanese && YTMUJapanese.showsFurigana;
}

- (BOOL)showsRomaji {
    return self.lyrics.isJapanese && YTMUJapanese.showsRomaji;
}

- (NSArray<YTMUJapaneseWord *> *)wordsOfLine:(NSInteger)line {
    NSArray *words = self.words[@(line)];
    if (!words) {
        words = [YTMUJapanese wordsOfLine:self.lyrics.lines[line].text readings:self.lyrics.readings];
        self.words[@(line)] = words;
    }
    return words;
}

- (void)setUpLineView:(YTMULyricsLineView *)view line:(NSInteger)line {
    view.words = [self wordsOfLine:line];
    view.showsFurigana = [self showsFurigana];
    view.romaji = [self showsRomaji] ? [YTMUJapanese romajiOfWords:view.words line:self.lyrics.lines[line].text] : nil;
}

// Stays at the same line
- (void)reloadLines {
    NSInteger line = self.currentLine;
    if (!self.lyrics.isSynced) {
        CGPoint middle = CGPointMake(0, self.tableView.contentOffset.y + CGRectGetHeight(self.tableView.bounds) / 2);
        NSIndexPath *indexPath = [self.tableView indexPathForRowAtPoint:middle];
        line = indexPath ? indexPath.row : -1;
    }
    [self.tableView reloadData];
    [self.tableView layoutIfNeeded];
    if (line < 0 || line >= (NSInteger)self.lyrics.lines.count) return;
    [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:line inSection:0] atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
}

// The heights depend on it
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat height = CGRectGetHeight(self.bounds);
    if (self.fade && height > 0) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.fade.frame = self.bounds;
        self.fade.locations = @[@0, @(MIN(kFadeHeight / height, 1.0))];
        [CATransaction commit];
    }

    CGFloat width = CGRectGetWidth(self.bounds);
    if (width == self.measuredWidth) return;
    self.measuredWidth = width;
    if ([self showsFurigana] || [self showsRomaji]) [self.tableView reloadData];
}

// Corrects the readings of a Japanese line, or chooses it for sharing
- (void)didHoldLine:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan || self.selectedLines) return;
    NSIndexPath *indexPath = [self.tableView indexPathForRowAtPoint:[recognizer locationInView:self.tableView]];
    if (!indexPath) return;

    NSMutableArray<YTMUJapaneseWord *> *words = [NSMutableArray array];
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (YTMUJapaneseWord *word in self.lyrics.isJapanese ? [self wordsOfLine:indexPath.row] : @[]) {
        if (!word.hasKanji) continue;
        [words addObject:word];
        [titles addObject:[NSString stringWithFormat:@"%@（%@）", word.text, word.reading ?: @"?"]];
    }
    if (words.count == 0) return [self startSelectionAtLine:indexPath.row];

    YTMULyrics *lyrics = self.lyrics;
    [titles addObject:LOC(@"SHARE_LYRICS")];
    [YTMUFolderPicker chooseFrom:titles title:LOC(@"EDIT_READING") completion:^(NSUInteger index) {
        if (index < words.count) [self editReadingOfWord:words[index]];
        else if (self.lyrics == lyrics) [self startSelectionAtLine:indexPath.row];
    }];
}

- (void)editReadingOfWord:(YTMUJapaneseWord *)word {
    YTMULyrics *lyrics = self.lyrics;
    NSString *title = [NSString stringWithFormat:@"%@: %@", LOC(@"EDIT_READING"), word.text];
    [YTMUFolderPicker askNameWithTitle:title text:word.reading completion:^(NSString *text) {
        if ([text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].length == 0) {
            [self didSetReading:[lyrics setReading:nil forWord:word.text]];
            return;
        }

        NSString *reading = [YTMUJapanese hiraganaFrom:text];
        if (!reading) {
            [self showToast:LOC(@"READING_INVALID")];
            return;
        }
        [YTMUFolderPicker chooseFrom:@[LOC(@"READING_THIS_SONG"), LOC(@"READING_ALL_SONGS")] title:[NSString stringWithFormat:@"%@（%@）", word.text, reading] completion:^(NSUInteger index) {
            [self didSetReading:index == 0 ? [lyrics setReading:reading forWord:word.text] : [lyrics setReadingInAllSongs:reading forWord:word.text]];
        }];
    }];
}

- (void)didSetReading:(BOOL)success {
    if (!success) [self showToast:LOC(@"SOME_FAILED")];
    [[NSNotificationCenter defaultCenter] postNotificationName:YTMUJapaneseDidChange object:nil];
}

#pragma mark - Sharing

- (void)chooseLinesToShare {
    [self startSelectionAtLine:self.lyrics.isSynced ? self.currentLine : -1];
    if (self.selectedLines.count == 0) [self showToast:LOC(@"SHARE_LYRICS_HINT")];
}

- (BOOL)canSelectLine:(NSInteger)line {
    if (line < 0 || line >= (NSInteger)self.lyrics.lines.count) return NO;
    return [self.lyrics.lines[line].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].length > 0;
}

- (void)startSelectionAtLine:(NSInteger)line {
    if (!self.lyrics || self.tableView.hidden) return;
    self.selectedLines = [NSMutableIndexSet indexSet];
    if ([self canSelectLine:line]) [self.selectedLines addIndex:line];
    [self setUpSelectionBar];
    [self updateSelection];
}

- (void)endSelection {
    if (!self.selectedLines) return;
    self.selectedLines = nil;
    self.scrollDate = nil;
    self.currentLine = -1; // Scrolls back to it
    [self updateSelection];
    [self refreshTime];
}

- (void)setHidden:(BOOL)hidden {
    [super setHidden:hidden];
    if (hidden) [self endSelection];
}

// Without the empty ones
- (NSMutableIndexSet *)linesFrom:(NSUInteger)first to:(NSUInteger)last {
    NSMutableIndexSet *lines = [NSMutableIndexSet indexSet];
    for (NSUInteger line = first; line <= last; line++) {
        if ([self canSelectLine:line]) [lines addIndex:line];
    }
    return lines;
}

// The chosen lines always follow each other
- (void)toggleLine:(NSInteger)line {
    if (![self canSelectLine:line]) return;
    NSUInteger tapped = line;
    if ([self.selectedLines containsIndex:tapped]) {
        // The first one alone, or this one and all after it
        if (tapped == self.selectedLines.firstIndex) [self.selectedLines removeIndex:tapped];
        else [self.selectedLines removeIndexesInRange:NSMakeRange(tapped, self.selectedLines.lastIndex - tapped + 1)];
    } else if (self.selectedLines.count == 0) {
        [self.selectedLines addIndex:tapped];
    } else {
        // With those in between
        NSMutableIndexSet *lines = [self linesFrom:MIN(tapped, self.selectedLines.firstIndex) to:MAX(tapped, self.selectedLines.lastIndex)];
        if (lines.count <= kMaxSelected) {
            self.selectedLines = lines;
        } else if (self.selectedLines.count == 1) {
            self.selectedLines = [NSMutableIndexSet indexSetWithIndex:tapped]; // Starts there instead
        } else {
            [self showToast:[NSString stringWithFormat:LOC(@"SHARE_LYRICS_LIMIT"), (long)kMaxSelected]];
            return;
        }
    }
    [[[UISelectionFeedbackGenerator alloc] init] selectionChanged];
    [self updateSelection];
}

- (void)updateSelection {
    for (NSIndexPath *indexPath in self.tableView.indexPathsForVisibleRows) {
        [self setColorOfCell:[self.tableView cellForRowAtIndexPath:indexPath] line:indexPath.row];
    }
    [self updateGlassOptions];
    self.selectionBar.hidden = !self.selectedLines;

    NSUInteger count = self.selectedLines.count;
    NSString *title = count > 0 ? [NSString stringWithFormat:@"%@ (%ld)", LOC(@"SHARE_LYRICS"), (long)count] : LOC(@"SHARE_LYRICS");
    if (YTMUGlass.isEnabled) [YTMUGlass setTitle:title icon:@"square.and.arrow.up" ofButton:self.shareButton];
    else [self.shareButton setTitle:title forState:UIControlStateNormal];
    self.shareButton.enabled = count > 0;
}

- (void)setUpSelectionBar {
    if (self.selectionBar) return;
    UIButton *closeButton = [YTMUGlass buttonWithTitle:nil icon:@"xmark" size:16 isProminent:NO] ?: [self selectionButtonWithIcon:@"xmark" isProminent:NO];
    closeButton.accessibilityLabel = LOC(@"CANCEL");
    [closeButton addTarget:self action:@selector(endSelection) forControlEvents:UIControlEventTouchUpInside];
    self.shareButton = [YTMUGlass buttonWithTitle:LOC(@"SHARE_LYRICS") icon:@"square.and.arrow.up" size:16 isProminent:YES] ?: [self selectionButtonWithIcon:nil isProminent:YES];
    [self.shareButton addTarget:self action:@selector(shareSelectedLines) forControlEvents:UIControlEventTouchUpInside];

    self.selectionBar = [[UIStackView alloc] initWithArrangedSubviews:@[closeButton, self.shareButton]];
    self.selectionBar.spacing = 12;
    self.selectionBar.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:self.selectionBar];
    self.selectionBarBottom = [self.selectionBar.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-self.bottomInset - 10];
    [NSLayoutConstraint activateConstraints:@[
        [closeButton.widthAnchor constraintEqualToConstant:kGlassOptionSize],
        [self.selectionBar.heightAnchor constraintEqualToConstant:kGlassOptionSize],
        [self.selectionBar.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        self.selectionBarBottom
    ]];
}

// Without Liquid Glass
- (UIButton *)selectionButtonWithIcon:(NSString *)icon isProminent:(BOOL)isProminent {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.backgroundColor = isProminent ? [UIColor whiteColor] : [UIColor colorWithWhite:0.2 alpha:0.95];
    button.tintColor = isProminent ? [UIColor blackColor] : [UIColor whiteColor];
    button.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    button.layer.cornerRadius = kGlassOptionSize / 2;
    if (icon) [button setImage:[UIImage systemImageNamed:icon] forState:UIControlStateNormal];
    else button.contentEdgeInsets = UIEdgeInsetsMake(0, 20, 0, 20);
    return button;
}

- (YTMULyricsLineView *)newViewOfLine:(NSUInteger)index {
    YTMULyricsLineView *line = [[YTMULyricsLineView alloc] init];
    NSString *text = self.lyrics.lines[index].text;
    if ([self showsReadingsOfLine:index]) [self setUpLineView:line line:index];
    else [line setText:text.length > 0 ? text : @"♪"];
    return line;
}

// Has the whole song, but starts with the first selected line. nil without times.
- (YTMULyricsVideo *)videoOfSelectedLines:(YTMULyricsSource *)source {
    if (!self.lyrics.isSynced) return nil;
    NSMutableArray<YTMULyricsLineView *> *lines = [NSMutableArray array];
    NSMutableArray<NSNumber *> *times = [NSMutableArray array];
    NSUInteger start = 0;
    BOOL wasEmpty = NO;
    for (NSUInteger index = 0; index < self.lyrics.lines.count; index++) {
        BOOL isEmpty = self.lyrics.lines[index].text.length == 0;
        if (index == self.selectedLines.firstIndex) start = lines.count;
        if (!isEmpty || !wasEmpty) {
            [lines addObject:[self newViewOfLine:index]];
            [times addObject:@(self.lyrics.lines[index].time)];
        }
        wasEmpty = isEmpty;
    }

    return [[YTMULyricsVideo alloc] initWithLines:lines times:times startLine:start clip:[self clipOfSource:source]];
}

- (YTMUSongClip *)clipOfSource:(YTMULyricsSource *)source {
    YTMUOfflineSong *song = self.song;
    YTMUAutoDownloader *app = [YTMUAutoDownloader sharedInstance];
    if (self.isForApp) song = [app savedSongForVideoID:app.openVideoID title:source.title artist:source.artist];
    YTMUSongClip *clip = song ? [YTMUSongClip clipOfSong:song] : [YTMUSongClip clipOfManifestURL:app.manifestURLOfOpenVideo];
    return clip;
}

- (YTMULyricsSource *)source {
    return self.isForApp ? YTMUNowLyrics.sourceOfApp : self.song ? [YTMULyricsSource sourceForSong:self.song] : nil;
}

- (UIViewController *)topController {
    UIViewController *controller = self.window.rootViewController;
    while (controller.presentedViewController && !controller.presentedViewController.isBeingDismissed) controller = controller.presentedViewController;
    return controller;
}

// Calls the handler later, or not at all
- (void)findCoverURLOfSource:(YTMULyricsSource *)source handler:(void (^)(NSURL *url))handler {
    if (source.coverURL) return handler(source.coverURL);
    if (!self.isForApp) return;
    [[YTMUAutoDownloader sharedInstance] getOpenSong:^(NSString *title, NSString *artist, NSString *coverURL, NSTimeInterval time, NSTimeInterval duration) {
        if (coverURL) handler([NSURL URLWithString:coverURL]);
    }];
}

// With the readings that are shown
- (void)shareSelectedLines {
    YTMULyricsSource *source = [self source];
    if (!source || self.selectedLines.count == 0) return;

    NSMutableArray<YTMULyricsLineView *> *lines = [NSMutableArray array];
    [self.selectedLines enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *stop) {
        [lines addObject:[self newViewOfLine:index]];
    }];

    YTMULyricsCard *card = [[YTMULyricsCard alloc] initWithLines:lines title:source.title artist:source.artist];
    card.video = [self videoOfSelectedLines:source];
    __weak YTMULyricsView *weakSelf = self;
    card.didShare = ^{
        [weakSelf endSelection];
    };
    [self findCoverURLOfSource:source handler:^(NSURL *url) {
        [card loadCoverFromURL:url];
    }];
    [[self topController] presentViewController:card animated:YES completion:nil];
}

#pragma mark - KTV

- (BOOL)canSing {
    return self.lyrics.isSynced && YTMUKTV.isAvailable;
}

- (void)sing {
    YTMULyricsSource *source = [self source];
    if (!source || !self.canSing) return;
    NSMutableArray<YTMUKTVLine *> *lines = [NSMutableArray array];
    [self.lyrics.lines enumerateObjectsUsingBlock:^(YTMULyricsLine *lyricsLine, NSUInteger index, BOOL *stop) {
        // Lines without text are where the one before ends
        if (lines.lastObject && lines.lastObject.endTime == 0) lines.lastObject.endTime = lyricsLine.time;
        if (![self canSelectLine:index]) return;
        YTMUKTVLine *line = [[YTMUKTVLine alloc] init];
        line.view = [self newViewOfLine:index];
        line.time = lyricsLine.time;
        line.text = lyricsLine.text;
        [lines addObject:line];
    }];
    if (lines.count == 0) return;

    YTMUKTVSong *song = [[YTMUKTVSong alloc] initWithTitle:source.title artist:source.artist lines:lines clip:[self clipOfSource:source]];
    [self findCoverURLOfSource:source handler:^(NSURL *url) {
        [[[NSURLSession sharedSession] dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            UIImage *cover = data ? [UIImage imageWithData:data] : nil;
            if (!cover.CGImage) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                song.cover = cover;
            });
        }] resume];
    }];
    [[self topController] presentViewController:[[YTMUKTV alloc] initWithSong:song] animated:YES completion:nil];
}

#pragma mark - Lyrics

- (void)setSong:(YTMUOfflineSong *)song {
    if (song == _song) return;
    _song = song;
    [self showLyrics:song ? [YTMULyrics savedForSong:song] : nil];
    if (!song || ![YTMULyrics shouldFetchForSong:song]) return;

    if (!self.lyrics) [self showStatus:LOC(@"LYRICS_SEARCHING")];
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
    [self endSelection];
    self.statusLabel.text = status;
    self.statusLabel.superview.hidden = NO;
    self.tableView.hidden = YES;
    self.options.hidden = YES;
    [self updateGlassOptions];
}

- (void)showLyrics:(YTMULyrics *)lyrics {
    [self endSelection]; // Of the former lyrics
    self.lyrics = lyrics;
    self.currentLine = -1;
    self.scrollDate = nil;
    self.statusLabel.superview.hidden = YES;
    self.tableView.hidden = NO;
    self.changeButton.hidden = !lyrics;
    [self.words removeAllObjects];
    self.furiganaButton.hidden = self.romajiButton.hidden = !lyrics.isJapanese;
    if (!self.glassOptions) self.singButton.hidden = !self.canSing;
    self.options.hidden = !lyrics.isJapanese && !self.canSing;
    [self updateGlassOptions];
    self.tableTop.constant = self.options.hidden ? 0 : kOptionsHeight + 8;
    [self.tableView reloadData];
    [self.tableView setContentOffset:CGPointMake(0, -self.tableView.contentInset.top) animated:NO];
    [self refreshTime];
}

- (void)refreshTime {
    if (!self.lyrics.isSynced || self.hidden || !self.window) return;

    // The time is only refreshed a few times per second, being early looks better than being late
    NSTimeInterval time = self.isForApp ? [YTMUAutoDownloader sharedInstance].openTime : [YTMUOfflinePlayer sharedInstance].currentTime;
    NSInteger line = [self.lyrics lineIndexAtTime:time + 0.25];
    if (line == self.currentLine) return;
    self.currentLine = line;
    if (self.selectedLines) return;

    for (NSIndexPath *indexPath in self.tableView.indexPathsForVisibleRows) {
        UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];
        [UIView transitionWithView:cell.contentView duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
            [self setColorOfCell:cell line:indexPath.row];
        } completion:nil];
    }

    BOOL isUserScrolling = self.tableView.isTracking || (self.scrollDate && -self.scrollDate.timeIntervalSinceNow < 3);
    if (line >= 0 && !isUserScrolling) {
        [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:line inSection:0] atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
    }
}

- (void)setColorOfCell:(UITableViewCell *)cell line:(NSInteger)line {
    BOOL isSelected = [self.selectedLines containsIndex:line];
    if (isSelected != (cell.backgroundView != nil)) cell.backgroundView = isSelected ? [[YTMUSelectedLineBackground alloc] init] : nil;
    cell.accessibilityTraits = isSelected ? UIAccessibilityTraitSelected : UIAccessibilityTraitNone;
    if ([cell isKindOfClass:[YTMUJapaneseLyricsCell class]]) {
        ((YTMUJapaneseLyricsCell *)cell).lineView.color = [self colorOfLine:line];
    } else {
        cell.textLabel.textColor = [self colorOfLine:line];
    }
}

- (UIColor *)colorOfLine:(NSInteger)line {
    if (self.selectedLines) return [UIColor colorWithWhite:1.0 alpha:[self.selectedLines containsIndex:line] ? 1.0 : 0.45];
    if (!self.lyrics.isSynced || line == self.currentLine) return [UIColor whiteColor];
    return [UIColor colorWithWhite:1.0 alpha:line < self.currentLine ? 0.6 : 0.35];
}

#pragma mark - Choosing others

- (void)chooseLyrics {
    YTMULyricsSource *song = [self source];
    if (!song) return;

    [YTMUFolderPicker askNameWithTitle:LOC(@"CHOOSE_LYRICS") text:[NSString stringWithFormat:@"%@ %@", song.artist, song.title] completion:^(NSString *query) {
        if ([query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].length == 0) return;

        [YTMULyrics search:query forSource:song completion:^(NSArray<NSDictionary *> *results) {
            if (results.count == 0) {
                [self showToast:LOC(results ? @"LYRICS_NOT_FOUND" : @"LYRICS_FAILED")];
                return;
            }

            results = [results subarrayWithRange:NSMakeRange(0, MIN(results.count, kMaxResults))];
            NSMutableArray *titles = [NSMutableArray array];
            for (NSDictionary *result in results) [titles addObject:[YTMULyrics descriptionOfResult:result]];
            [YTMUFolderPicker chooseFrom:titles title:song.title completion:^(NSUInteger index) {
                if (![YTMULyrics saveResult:results[index] forSource:song]) [self showToast:LOC(@"SOME_FAILED")];
            }];
        }];
    }];
}

// The app's own ones would cover the buttons and the controls below. The current line is in the middle.
- (void)showToast:(NSString *)message {
    [self.toast removeFromSuperview];

    UILabel *label = [[UILabel alloc] init];
    label.text = message;
    label.textColor = [UIColor whiteColor];
    label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;

    UIEdgeInsets insets = UIEdgeInsetsMake(10, 18, 10, 18);
    UIView *toast = self.glassOptions ? [YTMUGlass viewAround:label insets:insets] : nil;
    if (!toast) {
        toast = [[UIView alloc] init];
        toast.backgroundColor = [UIColor colorWithWhite:0.2 alpha:0.95];
        toast.layer.cornerRadius = 18;
        toast.translatesAutoresizingMaskIntoConstraints = NO;
        label.translatesAutoresizingMaskIntoConstraints = NO;
        [toast addSubview:label];
        [NSLayoutConstraint activateConstraints:@[
            [label.topAnchor constraintEqualToAnchor:toast.topAnchor constant:insets.top],
            [label.bottomAnchor constraintEqualToAnchor:toast.bottomAnchor constant:-insets.bottom],
            [label.leadingAnchor constraintEqualToAnchor:toast.leadingAnchor constant:insets.left],
            [label.trailingAnchor constraintEqualToAnchor:toast.trailingAnchor constant:-insets.right]
        ]];
    }
    toast.userInteractionEnabled = NO;
    [self addSubview:toast];
    // Without glass, the buttons are at the top
    CGFloat top = self.glassOptions ? 8 : kOptionsHeight + 12;
    [NSLayoutConstraint activateConstraints:@[
        [toast.topAnchor constraintEqualToAnchor:self.topAnchor constant:top],
        [toast.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [toast.widthAnchor constraintLessThanOrEqualToAnchor:self.widthAnchor constant:-16]
    ]];
    self.toast = toast;
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, message);

    // Glass can't be faded with its alpha
    toast.transform = CGAffineTransformMakeScale(0.9, 0.9);
    [UIView animateWithDuration:0.25 animations:^{
        toast.transform = CGAffineTransformIdentity;
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:0.25 animations:^{
            if ([toast isKindOfClass:[UIVisualEffectView class]]) ((UIVisualEffectView *)toast).effect = nil;
            label.alpha = 0;
            if (toast.backgroundColor) toast.backgroundColor = [UIColor clearColor];
        } completion:^(BOOL finished) {
            [toast removeFromSuperview];
        }];
    });
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.lyrics.lines.count;
}

- (BOOL)showsReadingsOfLine:(NSInteger)line {
    return ([self showsFurigana] || [self showsRomaji]) && self.lyrics.lines[line].text.length > 0;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    CGFloat width = CGRectGetWidth(tableView.bounds) - 32;
    if (![self showsReadingsOfLine:indexPath.row] || width <= 0) return UITableViewAutomaticDimension;
    [self setUpLineView:self.measuringView line:indexPath.row];
    return ceil([self.measuringView heightForWidth:width]) + 2 * kLineMargin;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self showsReadingsOfLine:indexPath.row]) {
        YTMUJapaneseLyricsCell *cell = [tableView dequeueReusableCellWithIdentifier:@"japanese"] ?: [[YTMUJapaneseLyricsCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"japanese"];
        [self setUpLineView:cell.lineView line:indexPath.row];
        cell.lineView.color = [self colorOfLine:indexPath.row];
        cell.isAccessibilityElement = YES;
        cell.accessibilityLabel = self.lyrics.lines[indexPath.row].text;
        return cell;
    }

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
    [self setColorOfCell:cell line:indexPath.row];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (self.selectedLines) return [self toggleLine:indexPath.row];
    if (!self.lyrics.isSynced) return;
    self.scrollDate = nil;
    NSTimeInterval time = self.lyrics.lines[indexPath.row].time;
    if (self.isForApp) [[YTMUAutoDownloader sharedInstance] seekAppToTime:time];
    else [[YTMUOfflinePlayer sharedInstance] seekToTime:time];
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    self.scrollDate = [NSDate date];
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    self.scrollDate = [NSDate date];
}

@end
