#import "YTMULyricsView.h"
#import "YTMULyrics.h"
#import "YTMULyricsLineView.h"
#import "YTMULyricsCard.h"
#import "YTMULyricsEditor.h"
#import "YTMULyricsVideo.h"
#import "YTMUKTV.h"
#import "YTMUKTVControls.h"
#import "YTMUBusyView.h"
#import "YTMUDelay.h"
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
static const CGFloat kGlassOptionSpacing = 6; // All of them fit next to each other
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

@interface YTMULyricsView () <UITableViewDataSource, UITableViewDelegate, UIGestureRecognizerDelegate>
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
@property (nonatomic, strong) UIButton *adjustButton;
@property (nonatomic, strong) UIStackView *glassOptions; // The buttons with their own glass each, instead of the options
@property (nonatomic, strong) UIButton *expandButton; // The only one that is always there
@property (nonatomic) BOOL isExpanded;
@property (nonatomic, strong) UIGestureRecognizer *touchObserver; // Of the window
@property (nonatomic) BOOL didCollapseWithTouch; // The current one, which does nothing else then
@property (nonatomic, strong) UIView *toast;
@property (nonatomic, strong) NSLayoutConstraint *glassOptionsBottom;
@property (nonatomic, strong) UIView *fadingView; // Contains the table
@property (nonatomic, strong) CAGradientLayer *fade;
@property (nonatomic, strong) YTMULyrics *nextLyrics; // While they are prepared
@property (nonatomic, strong) YTMULyricsLineView *measuringView;
@property (nonatomic) CGFloat measuredWidth;
@property (nonatomic, strong) NSDate *scrollDate; // When the user last scrolled
@property (nonatomic, strong) NSMutableIndexSet *selectedLines; // For sharing, nil while none are chosen
@property (nonatomic, strong) UIStackView *selectionBar;
@property (nonatomic, strong) UIButton *shareButton;
@property (nonatomic, strong) NSLayoutConstraint *selectionBarBottom;
@property (nonatomic) BOOL isAdjusting; // The times
@property (nonatomic) NSTimeInterval formerOffset; // Before that
@property (nonatomic, strong) UIStackView *adjustBar;
@property (nonatomic, strong) UIStackView *delayBar; // Above it, only for other devices
@property (nonatomic, strong) UILabel *delayLabel;
@property (nonatomic, strong) UIButton *delayButton;
@property (nonatomic, strong) UIButton *offsetButton;
@property (nonatomic, strong) NSLayoutConstraint *adjustBarBottom;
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

    self.measuringView = [[YTMULyricsLineView alloc] init];
    self.furiganaButton = [self optionWithTitle:@"あ" isOn:YTMUJapanese.showsFurigana];
    self.romajiButton = [self optionWithTitle:@"Aa" isOn:YTMUJapanese.showsRomaji];
    self.furiganaButton.accessibilityLabel = LOC(@"FURIGANA");
    self.romajiButton.accessibilityLabel = LOC(@"ROMAJI");
    self.adjustButton = [self optionWithIcon:@"timer" size:14 label:LOC(@"KTV_LYRICS_TIME") action:@selector(startAdjusting)];
    self.singButton = [self optionWithIcon:@"music.mic" size:14 label:LOC(@"KTV") action:@selector(sing)];
    for (UIButton *button in @[self.adjustButton, self.singButton]) {
        button.contentEdgeInsets = self.romajiButton.contentEdgeInsets;
        button.layer.cornerRadius = kOptionsHeight / 2;
        button.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.15];
    }
    self.options = [[UIStackView alloc] initWithArrangedSubviews:@[self.furiganaButton, self.romajiButton, self.adjustButton, self.singButton]];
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
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(lyricsDidMove:) name:YTMULyricsDidMove object:nil];
    return self;
}

- (void)dealloc {
    [_touchObserver.view removeGestureRecognizer:_touchObserver];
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
    self.glassOptions.spacing = kGlassOptionSpacing;
    self.glassOptions.translatesAutoresizingMaskIntoConstraints = NO;
    // Next to them instead of below the last line, where it ends up behind them
    UIButton *shareButton = [self optionWithIcon:@"square.and.arrow.up" size:16 label:LOC(@"SHARE_LYRICS") action:@selector(chooseLinesToShare)];
    UIButton *searchButton = [self optionWithIcon:@"magnifyingglass" size:16 label:LOC(@"CHOOSE_LYRICS") action:@selector(chooseLyrics)];
    self.singButton = [self optionWithIcon:@"music.mic" size:16 label:LOC(@"KTV") action:@selector(sing)];
    self.adjustButton = [self optionWithIcon:@"timer" size:16 label:LOC(@"KTV_LYRICS_TIME") action:@selector(startAdjusting)];
    self.expandButton = [self optionWithIcon:@"chevron.left" size:16 label:LOC(@"MORE") action:@selector(toggleExpanded)];
    self.changeButton = nil;
    self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, kGlassOptionSize + 20)]; // The last line can be scrolled above them

    for (UIButton *button in @[self.singButton, self.adjustButton, shareButton, searchButton, self.furiganaButton, self.romajiButton, self.expandButton]) {
        button.layer.cornerRadius = kGlassOptionSize / 2;
        button.contentEdgeInsets = UIEdgeInsetsZero;
        button.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        NSLayoutConstraint *width = [button.widthAnchor constraintEqualToConstant:kGlassOptionSize];
        width.priority = UILayoutPriorityRequired - 1; // Hidden ones have none
        width.active = YES;
        [button.heightAnchor constraintEqualToConstant:kGlassOptionSize].active = YES;
        [self.glassOptions addArrangedSubview:[YTMUGlass viewAround:button insets:UIEdgeInsetsZero]];
    }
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
    [self observeTouches];
}

- (UIButton *)optionWithIcon:(NSString *)icon size:(CGFloat)size label:(NSString *)label action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setImage:[UIImage systemImageNamed:icon withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    button.tintColor = [UIColor whiteColor];
    button.accessibilityLabel = label;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)updateGlassOptions {
    if (!self.glassOptions) return;
    self.glassOptions.hidden = !self.lyrics || self.tableView.hidden || self.selectedLines || self.isAdjusting;
    BOOL isSynced = self.lyrics.isSynced, isJapanese = self.lyrics.isJapanese;
    NSArray<NSNumber *> *areAvailable = @[@(self.canSing), @(isSynced), @YES, @YES, @(isJapanese), @(isJapanese)]; // In the same order
    [areAvailable enumerateObjectsUsingBlock:^(NSNumber *isAvailable, NSUInteger index, BOOL *stop) {
        UIView *view = self.glassOptions.arrangedSubviews[index];
        BOOL isHidden = !self.isExpanded || !isAvailable.boolValue;
        if (view.hidden != isHidden) view.hidden = isHidden; // Stacks count how often it is set
        // Glass can't be faded, but what is on it
        ((UIVisualEffectView *)view).contentView.subviews.firstObject.alpha = isHidden ? 0 : 1;
    }];
}

- (void)toggleExpanded {
    self.isExpanded = !self.isExpanded;
}

- (void)setIsExpanded:(BOOL)isExpanded {
    if (isExpanded == _isExpanded || !self.glassOptions) return;
    _isExpanded = isExpanded;
    [self.expandButton setImage:[UIImage systemImageNamed:isExpanded ? @"chevron.right" : @"chevron.left" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    [self layoutIfNeeded];
    [UIView animateWithDuration:0.4 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
        [self updateGlassOptions];
        [self layoutIfNeeded];
    } completion:nil];
}

// Any touch next to the options closes them, also one that scrolls or that is for the controls of the player
- (void)observeTouches {
    [self.touchObserver.view removeGestureRecognizer:self.touchObserver];
    if (!self.glassOptions || !self.window) return;
    if (!self.touchObserver) {
        self.touchObserver = [[UITapGestureRecognizer alloc] init];
        self.touchObserver.delegate = self;
    }
    [self.window addGestureRecognizer:self.touchObserver];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self observeTouches];
    if (!self.window) self.isExpanded = NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
    if (recognizer != self.touchObserver) return YES;
    self.didCollapseWithTouch = self.isExpanded && !CGRectContainsPoint(self.glassOptions.bounds, [touch locationInView:self.glassOptions]);
    if (self.didCollapseWithTouch) self.isExpanded = NO;
    return NO; // It only watches
}

- (void)setBottomInset:(CGFloat)bottomInset {
    if (fabs(_bottomInset - bottomInset) < 0.5) return;
    _bottomInset = bottomInset;
    self.tableView.contentInset = UIEdgeInsetsMake(kFadeHeight, 0, bottomInset, 0);
    self.statusCenter.constant = -bottomInset / 2;
    self.glassOptionsBottom.constant = -bottomInset - 10;
    self.selectionBarBottom.constant = -bottomInset - 10;
    self.adjustBarBottom.constant = -bottomInset - 10;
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
    YTMULyrics *lyrics = [self.lyrics reloaded];
    __weak YTMULyricsView *weakSelf = self;
    [self prepareLyrics:lyrics completion:^{
        weakSelf.lyrics = lyrics;
        [weakSelf reloadLines];
    }];
}

// The ones before stay until then
- (void)prepareLyrics:(YTMULyrics *)lyrics completion:(void (^)(void))completion {
    self.nextLyrics = lyrics;
    __weak YTMULyricsView *weakSelf = self;
    void (^finish)(void) = ^{
        if (weakSelf.nextLyrics != lyrics) return;
        weakSelf.nextLyrics = nil;
        completion();
    };
    if (lyrics) [lyrics prepare:finish];
    else finish();
}

- (BOOL)showsFurigana {
    return self.lyrics.isJapanese && YTMUJapanese.showsFurigana;
}

- (BOOL)showsRomaji {
    return self.lyrics.isJapanese && YTMUJapanese.showsRomaji;
}

- (void)setUpLineView:(YTMULyricsLineView *)view line:(NSInteger)line {
    view.words = [self.lyrics wordsOfLine:line];
    view.showsFurigana = [self showsFurigana];
    view.romaji = [self showsRomaji] ? [self.lyrics romajiOfLine:line] : nil;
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
    if (recognizer.state != UIGestureRecognizerStateBegan || self.selectedLines || self.isAdjusting) return;
    NSIndexPath *indexPath = [self.tableView indexPathForRowAtPoint:[recognizer locationInView:self.tableView]];
    if (!indexPath) return;

    NSMutableArray<YTMUJapaneseWord *> *words = [NSMutableArray array];
    NSMutableArray<NSNumber *> *locations = [NSMutableArray array];
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    NSUInteger location = 0;
    for (YTMUJapaneseWord *word in self.lyrics.isJapanese ? [self.lyrics wordsOfLine:indexPath.row] : @[]) {
        location += word.text.length;
        if (!word.hasKanji) continue;
        [words addObject:word];
        [locations addObject:@(location - word.text.length)];
        [titles addObject:[NSString stringWithFormat:@"%@（%@）", word.text, word.reading ?: @"?"]];
    }
    if (words.count == 0) return [self startSelectionAtLine:indexPath.row];
    // The same word may be there twice
    NSCountedSet<NSString *> *all = [NSCountedSet setWithArray:titles], *passed = [NSCountedSet set];
    for (NSUInteger i = 0; i < titles.count; i++) {
        NSString *title = titles[i];
        [passed addObject:title];
        if ([all countForObject:title] > 1) titles[i] = [NSString stringWithFormat:@"%@ %lu/%lu", title, (unsigned long)[passed countForObject:title], (unsigned long)[all countForObject:title]];
    }

    YTMULyrics *lyrics = self.lyrics;
    [titles addObject:LOC(@"SHARE_LYRICS")];
    [YTMUFolderPicker chooseFrom:titles title:LOC(@"EDIT_READING") completion:^(NSUInteger index) {
        if (index < words.count) [self editReadingOfWord:words[index] at:locations[index].unsignedIntegerValue ofLine:indexPath.row inLyrics:lyrics];
        else if (self.lyrics == lyrics) [self startSelectionAtLine:indexPath.row];
    }];
}

- (void)editReadingOfWord:(YTMUJapaneseWord *)word at:(NSUInteger)location ofLine:(NSInteger)line inLyrics:(YTMULyrics *)lyrics {
    BOOL isSingle = NO;
    for (NSArray *reading in lyrics.lines[line].readings) if ([reading[0] unsignedIntegerValue] == location) isSingle = YES;
    NSString *title = [NSString stringWithFormat:@"%@: %@", LOC(@"EDIT_READING"), word.text];
    [YTMUFolderPicker askNameWithTitle:title text:word.reading completion:^(NSString *text) {
        if ([text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].length == 0) {
            // Back to the one of the song first
            [self didSetReading:isSingle ? [lyrics setReading:nil forWord:word.text at:location ofLine:line] : [lyrics setReading:nil forWord:word.text]];
            return;
        }

        NSString *reading = [YTMUJapanese hiraganaFrom:text];
        if (!reading) {
            [self showToast:LOC(@"READING_INVALID")];
            return;
        }
        [YTMUFolderPicker chooseFrom:@[LOC(@"READING_HERE"), LOC(@"READING_THIS_SONG"), LOC(@"READING_ALL_SONGS")] title:[NSString stringWithFormat:@"%@（%@）", word.text, reading] completion:^(NSUInteger index) {
            if (index == 0) return [self didSetReading:[lyrics setReading:reading forWord:word.text at:location ofLine:line]];
            BOOL success = !isSingle || [lyrics setReading:nil forWord:word.text at:location ofLine:line];
            [self didSetReading:success && (index == 1 ? [lyrics setReading:reading forWord:word.text] : [lyrics setReadingInAllSongs:reading forWord:word.text])];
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
    [self endAdjusting];
    self.isExpanded = NO;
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
    if (!hidden) return;
    self.isExpanded = NO;
    [self endSelection];
    [self endAdjusting];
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
    UIButton *closeButton = [self barButtonWithTitle:nil icon:@"xmark" isProminent:NO action:@selector(endSelection)];
    closeButton.accessibilityLabel = LOC(@"CANCEL");
    self.shareButton = [self barButtonWithTitle:LOC(@"SHARE_LYRICS") icon:@"square.and.arrow.up" isProminent:YES action:@selector(shareSelectedLines)];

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

// Without Liquid Glass, either the title or the icon
- (UIButton *)barButtonWithTitle:(NSString *)title icon:(NSString *)icon isProminent:(BOOL)isProminent action:(SEL)action {
    UIButton *button = [YTMUGlass buttonWithTitle:title icon:icon size:16 isProminent:isProminent];
    if (!button) {
        button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.backgroundColor = isProminent ? [UIColor whiteColor] : [UIColor colorWithWhite:0.2 alpha:0.95];
        button.tintColor = isProminent ? [UIColor blackColor] : [UIColor whiteColor];
        button.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        button.layer.cornerRadius = kGlassOptionSize / 2;
        if (title) {
            [button setTitle:title forState:UIControlStateNormal];
            button.contentEdgeInsets = UIEdgeInsetsMake(0, 20, 0, 20);
        } else {
            [button setImage:[UIImage systemImageNamed:icon] forState:UIControlStateNormal];
        }
    }
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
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

#pragma mark - Times

// Then a tap on a line means that it is heard now
- (void)startAdjusting {
    if (!self.lyrics.isSynced || self.tableView.hidden) return;
    [self endSelection];
    self.isExpanded = NO;
    self.isAdjusting = YES;
    self.formerOffset = self.lyrics.offset;
    [self setUpAdjustBar];
    [self updateAdjustBar];
    [self updateGlassOptions];
    [self showToast:LOC(@"LYRICS_TIME_HINT")];
}

- (void)cancelAdjusting {
    self.lyrics.offset = self.formerOffset;
    [self endAdjusting];
}

- (void)endAdjusting {
    if (!self.isAdjusting) return;
    self.isAdjusting = NO;
    self.scrollDate = nil;
    self.currentLine = -1; // Scrolls back to it
    [self updateAdjustBar];
    [self updateGlassOptions];
    [self refreshTime];
}

- (void)updateAdjustBar {
    self.adjustBar.hidden = !self.isAdjusting;
    [self updateDelayBar];
    if (!self.isAdjusting) return;
    NSString *title = [YTMUKTVControls textOfDelay:self.lyrics.offset];
    if (YTMUGlass.isEnabled) [YTMUGlass setTitle:title icon:nil ofButton:self.offsetButton];
    else [self.offsetButton setTitle:title forState:UIControlStateNormal];
}

- (void)setUpAdjustBar {
    if (self.adjustBar) return;
    UIButton *cancelButton = [self barButtonWithTitle:nil icon:@"xmark" isProminent:NO action:@selector(cancelAdjusting)];
    UIButton *earlierButton = [self barButtonWithTitle:nil icon:@"minus" isProminent:NO action:@selector(makeLyricsEarlier)];
    UIButton *laterButton = [self barButtonWithTitle:nil icon:@"plus" isProminent:NO action:@selector(makeLyricsLater)];
    UIButton *doneButton = [self barButtonWithTitle:nil icon:@"checkmark" isProminent:YES action:@selector(endAdjusting)];
    self.offsetButton = [self barButtonWithTitle:LOC(@"KTV_ON_TIME") icon:nil isProminent:NO action:@selector(resetOffset)];
    self.offsetButton.accessibilityHint = LOC(@"RESET");
    cancelButton.accessibilityLabel = LOC(@"CANCEL");
    earlierButton.accessibilityLabel = [YTMUKTVControls textOfDelay:-0.1];
    laterButton.accessibilityLabel = [YTMUKTVControls textOfDelay:0.1];
    doneButton.accessibilityLabel = LOC(@"DONE");
    [YTMUKTVControls repeatButton:earlierButton];
    [YTMUKTVControls repeatButton:laterButton];

    self.adjustBar = [[UIStackView alloc] initWithArrangedSubviews:@[cancelButton, earlierButton, self.offsetButton, laterButton, doneButton]];
    self.adjustBar.spacing = 8;
    self.adjustBar.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:self.adjustBar];
    self.adjustBarBottom = [self.adjustBar.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-self.bottomInset - 10];
    [NSLayoutConstraint activateConstraints:@[
        [cancelButton.widthAnchor constraintEqualToConstant:kGlassOptionSize],
        [earlierButton.widthAnchor constraintEqualToConstant:kGlassOptionSize],
        [laterButton.widthAnchor constraintEqualToConstant:kGlassOptionSize],
        [doneButton.widthAnchor constraintEqualToConstant:kGlassOptionSize],
        [self.offsetButton.widthAnchor constraintEqualToConstant:130], // Doesn't move the others
        [self.adjustBar.heightAnchor constraintEqualToConstant:kGlassOptionSize],
        [self.adjustBar.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        self.adjustBarBottom
    ]];
    [self setUpDelayBar];
}

#pragma mark Device

// Of a TV or a wireless speaker, for all songs
- (void)setUpDelayBar {
    UIButton *earlierButton = [self barButtonWithTitle:nil icon:@"minus" isProminent:NO action:@selector(makeDelayShorter)];
    UIButton *laterButton = [self barButtonWithTitle:nil icon:@"plus" isProminent:NO action:@selector(makeDelayLonger)];
    UIButton *measureButton = [self barButtonWithTitle:nil icon:@"waveform.and.mic" isProminent:NO action:@selector(askToMeasure)];
    self.delayButton = [self barButtonWithTitle:LOC(@"KTV_ON_TIME") icon:nil isProminent:NO action:@selector(resetDelay)];
    self.delayButton.accessibilityHint = LOC(@"RESET");
    earlierButton.accessibilityLabel = [YTMUKTVControls textOfDelay:-0.1];
    laterButton.accessibilityLabel = [YTMUKTVControls textOfDelay:0.1];
    measureButton.accessibilityLabel = LOC(@"DEVICE_DELAY_MEASURE");
    [YTMUKTVControls repeatButton:earlierButton];
    [YTMUKTVControls repeatButton:laterButton];
    UIStackView *buttons = [YTMUKTVControls stackOf:@[earlierButton, self.delayButton, laterButton, measureButton] axis:UILayoutConstraintAxisHorizontal spacing:8];

    self.delayLabel = [YTMUKTVControls labelWithText:nil size:13 weight:UIFontWeightSemibold alpha:0.9];
    self.delayLabel.textAlignment = NSTextAlignmentCenter;
    self.delayLabel.numberOfLines = 2;
    self.delayLabel.layer.shadowOpacity = 0.8; // It is over the lyrics
    self.delayLabel.layer.shadowRadius = 4;
    self.delayLabel.layer.shadowOffset = CGSizeZero;
    self.delayBar = [YTMUKTVControls stackOf:@[self.delayLabel, buttons] axis:UILayoutConstraintAxisVertical spacing:8];
    self.delayBar.alignment = UIStackViewAlignmentCenter;
    self.delayBar.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:self.delayBar];
    [NSLayoutConstraint activateConstraints:@[
        [earlierButton.widthAnchor constraintEqualToConstant:kGlassOptionSize],
        [laterButton.widthAnchor constraintEqualToConstant:kGlassOptionSize],
        [measureButton.widthAnchor constraintEqualToConstant:kGlassOptionSize],
        [self.delayButton.widthAnchor constraintEqualToConstant:130],
        [buttons.heightAnchor constraintEqualToConstant:kGlassOptionSize],
        [self.delayBar.widthAnchor constraintLessThanOrEqualToAnchor:self.widthAnchor constant:-40],
        [self.delayBar.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [self.delayBar.bottomAnchor constraintEqualToAnchor:self.adjustBar.topAnchor constant:-18]
    ]];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(delayDidChange) name:YTMUDelayDidChange object:nil];
}

- (void)updateDelayBar {
    NSString *device = self.isAdjusting ? YTMUDelay.deviceName : nil;
    self.delayBar.hidden = !device;
    if (!device) return;
    self.delayLabel.text = [NSString stringWithFormat:LOC(@"DEVICE_DELAY"), device];
    NSString *title = [YTMUKTVControls textOfDelay:YTMUDelay.delay];
    if (YTMUGlass.isEnabled) [YTMUGlass setTitle:title icon:nil ofButton:self.delayButton];
    else [self.delayButton setTitle:title forState:UIControlStateNormal];
}

- (void)delayDidChange {
    if (self.isAdjusting) [self didMove];
}

- (void)makeDelayShorter {
    YTMUDelay.delay = round((YTMUDelay.delay - 0.1) * 10) / 10;
}

- (void)makeDelayLonger {
    YTMUDelay.delay = round((YTMUDelay.delay + 0.1) * 10) / 10;
}

- (void)resetDelay {
    YTMUDelay.delay = 0;
}

- (void)askToMeasure {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(@"DEVICE_DELAY_MEASURE") message:LOC(@"DEVICE_DELAY_MEASURE_DESC") preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:nil]];
    UIAlertAction *action = [UIAlertAction actionWithTitle:LOC(@"DEVICE_DELAY_START") style:UIAlertActionStyleDefault handler:^(UIAlertAction *sender) {
        [self measureDelay];
    }];
    [alert addAction:action];
    alert.preferredAction = action;
    [[self topController] presentViewController:alert animated:YES completion:nil];
}

- (void)measureDelay {
    YTMUBusyView *busyView = [YTMUBusyView showOn:[self topController] hint:LOC(@"DEVICE_DELAY_MEASURE_DESC") cancel:^{
        [YTMUDelay cancel];
    }];
    [busyView showTitle:LOC(@"DEVICE_DELAY_MEASURING") progress:0];
    [YTMUDelay measureWithProgress:^(float progress) {
        [busyView showTitle:LOC(@"DEVICE_DELAY_MEASURING") progress:progress];
    } completion:^(YTMUDelayResult result, NSTimeInterval delay) {
        [busyView close];
        if (result == YTMUDelayMeasured) {
            YTMUDelay.delay = delay;
            return [self showToast:[NSString stringWithFormat:LOC(@"DEVICE_DELAY_RESULT"), [YTMUKTVControls textOfDelay:YTMUDelay.delay]]];
        }
        BOOL isMicrophone = result == YTMUDelayNoMicrophone;
        NSString *text = LOC(isMicrophone ? @"KTV_NO_MICROPHONE_DESC" : result == YTMUDelayNotHeard ? @"DEVICE_DELAY_NOT_HEARD" : @"DEVICE_DELAY_FAILED");
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:LOC(isMicrophone ? @"KTV_NO_MICROPHONE" : @"DEVICE_DELAY_MEASURE") message:text preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [[self topController] presentViewController:alert animated:YES completion:nil];
    }];
}

- (void)makeLyricsEarlier {
    self.lyrics.offset = round((self.lyrics.offset - 0.1) * 10) / 10;
}

- (void)makeLyricsLater {
    self.lyrics.offset = round((self.lyrics.offset + 0.1) * 10) / 10;
}

- (void)resetOffset {
    self.lyrics.offset = 0;
}

// That is heard, a TV may be late
- (NSTimeInterval)currentTime {
    return (self.isForApp ? [YTMUAutoDownloader sharedInstance].openTime : [YTMUOfflinePlayer sharedInstance].currentTime) - YTMUDelay.delay;
}

- (void)moveLineToNow:(NSInteger)line {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    self.lyrics.offset = [self currentTime] - self.lyrics.lines[line].savedTime;
}

// Here or on another page
- (void)lyricsDidMove:(NSNotification *)notification {
    if (!self.lyrics) return;
    if (notification.object != self.lyrics) return [self reloadLyrics];
    [self didMove];
}

- (void)reloadLyrics {
    YTMULyrics *lyrics = [self.lyrics reloaded];
    __weak YTMULyricsView *weakSelf = self;
    [self prepareLyrics:lyrics completion:^{
        [weakSelf replaceLyrics:lyrics];
    }];
}

- (void)replaceLyrics:(YTMULyrics *)lyrics {
    self.nextLyrics = nil;
    self.lyrics = lyrics;
    [self didMove];
}

- (void)didMove {
    [self updateAdjustBar];
    self.scrollDate = nil;
    self.currentLine = -1; // Scrolls to it
    [self refreshTime];
}

#pragma mark - Karaoke

- (BOOL)canSing {
    return self.lyrics.isSynced && YTMUKTV.isAvailable;
}

- (void)sing {
    YTMULyricsSource *source = [self source];
    if (!source || !self.canSing) return;
    self.isExpanded = NO;
    NSMutableArray<YTMUKTVLine *> *lines = [NSMutableArray array];
    [self.lyrics.lines enumerateObjectsUsingBlock:^(YTMULyricsLine *lyricsLine, NSUInteger index, BOOL *stop) {
        // Lines without text, or only with signs like ♪, are where the one before ends
        if (lines.lastObject && lines.lastObject.endTime == 0) lines.lastObject.endTime = lyricsLine.savedTime;
        if (![self canSelectLine:index] || [lyricsLine.text rangeOfCharacterFromSet:[NSCharacterSet alphanumericCharacterSet]].location == NSNotFound) return;
        YTMUKTVLine *line = [[YTMUKTVLine alloc] init];
        line.view = [self newViewOfLine:index];
        line.time = lyricsLine.savedTime;
        line.text = lyricsLine.text;
        [lines addObject:line];
    }];
    if (lines.count == 0) return;

    YTMUKTVSong *song = [[YTMUKTVSong alloc] initWithTitle:source.title artist:source.artist lines:lines clip:[self clipOfSource:source]];
    YTMULyrics *lyrics = self.lyrics;
    song.lyricsDelay = lyrics.offset;
    song.didMoveLyrics = ^(NSTimeInterval delay) {
        lyrics.offset = delay;
    };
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
    [self loadLyrics:song ? [YTMULyrics savedForSong:song] : nil];
    if (!song || ![YTMULyrics shouldFetchForSong:song]) return;

    if (!self.lyrics && !self.nextLyrics) [self showStatus:LOC(@"LYRICS_SEARCHING")];
    __weak YTMULyricsView *weakSelf = self;
    [YTMULyrics fetchForSong:song completion:^(YTMULyricsResult result) {
        if (weakSelf.song != song || weakSelf.lyrics || weakSelf.nextLyrics) return; // Found ones are shown by didSaveLyrics:
        [weakSelf showStatus:LOC(result == YTMULyricsFailed ? @"LYRICS_FAILED" : @"LYRICS_NOT_FOUND")];
    }];
}

- (void)didSaveLyrics:(NSNotification *)notification {
    if (self.song && [notification.object isEqual:self.song.name]) [self loadLyrics:[YTMULyrics savedForSong:self.song]];
}

- (void)loadLyrics:(YTMULyrics *)lyrics {
    __weak YTMULyricsView *weakSelf = self;
    [self prepareLyrics:lyrics completion:^{
        [weakSelf showLyrics:lyrics];
    }];
}

- (void)showStatus:(NSString *)status {
    self.isExpanded = NO;
    [self endSelection];
    [self endAdjusting];
    self.statusLabel.text = status;
    self.statusLabel.superview.hidden = NO;
    self.tableView.hidden = YES;
    self.options.hidden = YES;
    [self updateGlassOptions];
}

- (void)showLyrics:(YTMULyrics *)lyrics {
    self.isExpanded = NO;
    [self endSelection]; // Of the former lyrics
    [self endAdjusting];
    self.nextLyrics = nil;
    self.lyrics = lyrics;
    self.currentLine = -1;
    self.scrollDate = nil;
    self.statusLabel.superview.hidden = YES;
    self.tableView.hidden = NO;
    self.changeButton.hidden = !lyrics;
    self.furiganaButton.hidden = self.romajiButton.hidden = !lyrics.isJapanese;
    if (!self.glassOptions) {
        self.singButton.hidden = !self.canSing;
        self.adjustButton.hidden = !lyrics.isSynced;
    }
    self.options.hidden = !lyrics.isJapanese && !lyrics.isSynced;
    [self updateGlassOptions];
    self.tableTop.constant = self.options.hidden ? 0 : kOptionsHeight + 8;
    [self.tableView reloadData];
    [self.tableView setContentOffset:CGPointMake(0, -self.tableView.contentInset.top) animated:NO];
    [self refreshTime];
}

- (void)refreshTime {
    if (!self.lyrics.isSynced || self.nextLyrics || self.hidden || !self.window) return;

    // The time is only refreshed a few times per second, being early looks better than being late
    NSInteger line = [self.lyrics lineIndexAtTime:[self currentTime] + 0.25];
    if (line == self.currentLine) return;
    self.currentLine = line;
    if (self.selectedLines) return;

    for (NSIndexPath *indexPath in self.tableView.indexPathsForVisibleRows) {
        UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];
        [UIView transitionWithView:cell.contentView duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
            [self setColorOfCell:cell line:indexPath.row];
        } completion:nil];
    }

    // While the times are changed, the user may be waiting for a line that isn't the current one
    BOOL isUserScrolling = self.tableView.isTracking || (self.scrollDate && (self.isAdjusting || -self.scrollDate.timeIntervalSinceNow < 3));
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
    self.isExpanded = NO;

    [YTMUFolderPicker askNameWithTitle:LOC(@"CHOOSE_LYRICS") text:[NSString stringWithFormat:@"%@ %@", song.artist, song.title] completion:^(NSString *query) {
        if ([query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].length == 0) return;

        [YTMULyrics search:query forSource:song completion:^(NSArray<NSDictionary *> *results) {
            NSString *title = results.count > 0 ? song.title : LOC(results ? @"LYRICS_NOT_FOUND" : @"LYRICS_FAILED");
            results = [results subarrayWithRange:NSMakeRange(0, MIN(results.count, kMaxResults))];
            NSMutableArray *titles = [NSMutableArray arrayWithObject:[@"✎ " stringByAppendingString:LOC(@"EDIT_LYRICS")]];
            for (NSDictionary *result in results) [titles addObject:[YTMULyrics descriptionOfResult:result]];
            [YTMUFolderPicker chooseFrom:titles title:title completion:^(NSUInteger index) {
                if (index == 0) [self editLyricsOfSource:song];
                else if (![YTMULyrics saveResult:results[index - 1] forSource:song]) [self showToast:LOC(@"SOME_FAILED")];
            }];
        }];
    }];
}

- (void)editLyricsOfSource:(YTMULyricsSource *)source {
    // The song may have changed while they were searched
    YTMULyricsSource *current = [self source];
    BOOL isSame = [current.title isEqualToString:source.title] && [current.artist isEqualToString:source.artist];
    if (!isSame) return [self showToast:LOC(@"EDIT_LYRICS_OTHER_SONG")];
    YTMULyricsEditor *editor = [[YTMULyricsEditor alloc] initWithSource:source lyrics:self.lyrics clip:[self clipOfSource:source]];
    [[self topController] presentViewController:editor animated:YES completion:nil];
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
    if (self.didCollapseWithTouch) return;
    if (self.selectedLines) return [self toggleLine:indexPath.row];
    if (!self.lyrics.isSynced || self.nextLyrics) return;
    if (self.isAdjusting) return [self moveLineToNow:indexPath.row];
    self.scrollDate = nil;
    NSTimeInterval time = MAX(0, self.lyrics.lines[indexPath.row].time);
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
