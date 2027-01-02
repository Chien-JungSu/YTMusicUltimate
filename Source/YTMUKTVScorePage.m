#import "YTMUKTVPages.h"
#import "YTMUKTVControls.h"
#import "YTMUKTVStaff.h"
#import "YTMUGlass.h"
#import "YTMUPlayerIcons.h"
#import "Headers/Localization.h"

static const NSTimeInterval kCounting = 1.3; // Until all of the score is there

@interface YTMUKTVScorePage ()
@property (nonatomic, strong) UILabel *totalLabel, *comparisonLabel, *bestLabel;
@property (nonatomic) NSTimeInterval appearDate;
@property (nonatomic) BOOL isCounted;
@property (nonatomic) float total;
@end

@implementation YTMUKTVScorePage

- (void)viewDidLoad {
    [super viewDidLoad];
    UIImageView *background = [[UIImageView alloc] initWithImage:[YTMUGlass blurredCover:self.song.cover]];
    background.contentMode = UIViewContentModeScaleAspectFill;
    background.clipsToBounds = YES;
    [YTMUKTVControls pin:background to:self.view insets:UIEdgeInsetsZero];
    UIView *shade = [[UIView alloc] init];
    shade.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.6];
    [YTMUKTVControls pin:shade to:self.view insets:UIEdgeInsetsZero];
    [self addTitle:LOC(@"KTV_SCORE") icon:@"chevron.left"];

    YTMUKTVRating rating = self.score.rating;
    self.total = rating.total;
    UILabel *titleLabel = [YTMUKTVControls labelWithText:self.song.title size:18 weight:UIFontWeightBold alpha:1];
    NSString *artist = self.song.artist;
    if (self.song.key != 0) artist = [NSString stringWithFormat:artist.length > 0 ? @"%@ ・ Key %@" : @"%@Key %@", artist, [YTMUKTVControls textOfKey:self.song.key]];
    UILabel *artistLabel = [YTMUKTVControls labelWithText:artist size:13 weight:UIFontWeightMedium alpha:0.75];
    self.totalLabel = [[UILabel alloc] init];
    self.totalLabel.adjustsFontSizeToFitWidth = YES;
    self.comparisonLabel = [YTMUKTVControls labelWithText:[self comparison] size:14 weight:UIFontWeightSemibold alpha:1];
    self.comparisonLabel.textColor = YTMUPlayerIcons.activeColor;
    self.comparisonLabel.alpha = 0;
    self.comparisonLabel.hidden = self.comparisonLabel.text.length == 0;
    self.bestLabel = [[UILabel alloc] init];
    BOOL isWhole = self.score.isOfWholeSong;
    self.bestLabel.attributedText = [self best];
    self.bestLabel.hidden = !isWhole;
    UIView *partCard = isWhole ? [[UIView alloc] init] : [self partCard];
    partCard.hidden = isWhole;
    self.bestLabel.alpha = 0;
    for (UILabel *label in @[titleLabel, artistLabel, self.totalLabel, self.bestLabel, self.comparisonLabel]) label.textAlignment = NSTextAlignmentCenter;
    [self showTotal:0];

    UIStackView *grades = [YTMUKTVControls stackOf:@[[self grade:YTMUKTVGradePerfect], [self grade:YTMUKTVGradeGreat], [self grade:YTMUKTVGradeGood]] axis:UILayoutConstraintAxisHorizontal spacing:8];
    grades.distribution = UIStackViewDistributionFillEqually;

    UIView *line = [[UIView alloc] init];
    line.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.15];
    [line.heightAnchor constraintEqualToConstant:1].active = YES;
    NSString *longNotes = isnan(rating.longNotes) ? @"–" : [NSString stringWithFormat:@"%d%%", (int)lroundf(rating.longNotes)];
    UIStackView *counts = [YTMUKTVControls stackOf:@[
        [self count:[@(rating.vibratos) stringValue] name:LOC(@"KTV_VIBRATO")], [self count:[@(rating.scoops) stringValue] name:LOC(@"KTV_SCOOP")],
        [self count:[@(rating.turns) stringValue] name:LOC(@"KTV_TURN")], [self count:longNotes name:LOC(@"KTV_LONG_NOTES")]
    ] axis:UILayoutConstraintAxisHorizontal spacing:4];
    counts.distribution = UIStackViewDistributionFillEqually;
    UIView *card = [YTMUKTVControls cardAround:[YTMUKTVControls stackOf:@[
        [self row:LOC(@"KTV_PITCH") value:rating.pitch], [self row:LOC(@"KTV_STEADINESS") value:rating.steadiness],
        [self row:LOC(@"KTV_RHYTHM") value:rating.rhythm], [self row:LOC(@"KTV_DYNAMICS") value:rating.dynamics], line, counts
    ] axis:UILayoutConstraintAxisVertical spacing:14]];

    UILabel *adviceLabel = [YTMUKTVControls labelWithText:self.score.advice size:14 weight:UIFontWeightRegular alpha:0.85];
    adviceLabel.numberOfLines = 0;
    adviceLabel.hidden = adviceLabel.text.length == 0;

    UIStackView *stack = [YTMUKTVControls stackOf:@[titleLabel, artistLabel, self.totalLabel, self.bestLabel, self.comparisonLabel, partCard, grades, card, adviceLabel] axis:UILayoutConstraintAxisVertical spacing:4];
    [stack setCustomSpacing:14 afterView:self.comparisonLabel.hidden ? self.bestLabel : self.comparisonLabel];
    [stack setCustomSpacing:14 afterView:partCard];
    [stack setCustomSpacing:14 afterView:grades];
    [stack setCustomSpacing:16 afterView:card];
    UIScrollView *scroller = [[UIScrollView alloc] init];
    scroller.showsVerticalScrollIndicator = NO;
    [YTMUKTVControls pin:stack to:scroller insets:UIEdgeInsetsMake(12, 0, 12, 0)];
    UIStackView *buttons = [YTMUKTVControls stackOf:@[
        [YTMUKTVControls buttonWithTitle:LOC(@"KTV_SING_AGAIN") icon:@"arrow.counterclockwise" size:15 height:52 target:self action:@selector(singAgain)],
        [YTMUKTVControls mainButtonWithTitle:LOC(@"KTV_MAKE_VIDEO") icon:@"film" target:self action:@selector(makeVideo)]
    ] axis:UILayoutConstraintAxisHorizontal spacing:12];
    [buttons.arrangedSubviews.lastObject.widthAnchor constraintEqualToAnchor:buttons.arrangedSubviews.firstObject.widthAnchor multiplier:1.15].active = YES;
    for (UIView *view in @[scroller, buttons]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [scroller.topAnchor constraintEqualToAnchor:self.content.topAnchor],
        [scroller.leadingAnchor constraintEqualToAnchor:self.content.leadingAnchor],
        [scroller.trailingAnchor constraintEqualToAnchor:self.content.trailingAnchor],
        [scroller.bottomAnchor constraintEqualToAnchor:buttons.topAnchor constant:-10],
        [stack.widthAnchor constraintEqualToAnchor:scroller.widthAnchor],
        [buttons.leadingAnchor constraintEqualToAnchor:self.content.leadingAnchor],
        [buttons.trailingAnchor constraintEqualToAnchor:self.content.trailingAnchor],
        [buttons.bottomAnchor constraintEqualToAnchor:self.content.bottomAnchor]
    ]];
    [self.score remember];
}

// With this one, if it is better
- (NSAttributedString *)best {
    float best = self.score.previousBest;
    best = fmaxf(best, self.total); // Not NAN
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:[LOC(@"KTV_BEST") stringByAppendingString:@"  "] attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold], NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.75]
    }];
    [text appendAttributedString:[YTMUKTVStaff textOfTotal:best size:22 alpha:1]];
    return text;
}

// nil if there is nothing to compare it with
- (NSString *)comparison {
    float best = self.score.previousBest;
    if (isnan(best) || !self.score.isOfWholeSong) return nil;
    return [NSString stringWithFormat:LOC(self.total > best ? @"KTV_BETTER" : @"KTV_WORSE"), fabsf(self.total - best)];
}

// What was sung, if it isn't the whole song
- (UIView *)partCard {
    // Without the music before and after it
    NSRange lines = self.song.linesInPart;
    NSTimeInterval first = lines.length > 0 ? MAX(self.song.start, [self.song startOfLine:lines.location]) : self.song.start, last = MIN(self.song.recordedEnd, self.score.lastEnd);
    NSString *start = [YTMUKTVControls textOfTime:first hasTenths:NO], *end = [YTMUKTVControls textOfTime:MAX(first, last) hasTenths:NO];
    UILabel *partLabel = [YTMUKTVControls labelWithText:[NSString stringWithFormat:LOC(@"KTV_ONLY_PART"), start, end] size:18 weight:UIFontWeightBold alpha:1];
    partLabel.textColor = YTMUPlayerIcons.activeColor;
    UILabel *hintLabel = [YTMUKTVControls labelWithText:LOC(@"KTV_ONLY_PART_DESC") size:13 weight:UIFontWeightMedium alpha:0.75];
    for (UILabel *label in @[partLabel, hintLabel]) {
        label.textAlignment = NSTextAlignmentCenter;
        label.numberOfLines = 0;
    }
    return [YTMUKTVControls cardAround:[YTMUKTVControls stackOf:@[partLabel, hintLabel] axis:UILayoutConstraintAxisVertical spacing:4]];
}

- (UIView *)grade:(YTMUKTVGrade)grade {
    UILabel *nameLabel = [YTMUKTVControls labelWithText:[YTMUKTVStaff nameOfGrade:grade] size:12 weight:UIFontWeightBlack alpha:1];
    nameLabel.textColor = [YTMUKTVStaff colorOfGrade:grade];
    UILabel *countLabel = [YTMUKTVControls labelWithText:[NSString stringWithFormat:@"%lu", (unsigned long)[self.score countOfGrade:grade]] size:20 weight:UIFontWeightBold alpha:1];
    nameLabel.textAlignment = countLabel.textAlignment = NSTextAlignmentCenter;
    return [YTMUKTVControls stackOf:@[nameLabel, countLabel] axis:UILayoutConstraintAxisVertical spacing:0];
}

- (UIView *)count:(NSString *)count name:(NSString *)name {
    UILabel *nameLabel = [YTMUKTVControls labelWithText:name size:12 weight:UIFontWeightMedium alpha:0.7];
    UILabel *countLabel = [YTMUKTVControls labelWithText:count size:17 weight:UIFontWeightBold alpha:1];
    nameLabel.textAlignment = countLabel.textAlignment = NSTextAlignmentCenter;
    nameLabel.adjustsFontSizeToFitWidth = YES;
    return [YTMUKTVControls stackOf:@[nameLabel, countLabel] axis:UILayoutConstraintAxisVertical spacing:3];
}

- (UIView *)row:(NSString *)name value:(float)value {
    UILabel *nameLabel = [YTMUKTVControls labelWithText:name size:14 weight:UIFontWeightMedium alpha:0.85];
    nameLabel.adjustsFontSizeToFitWidth = YES;
    [nameLabel.widthAnchor constraintEqualToConstant:78].active = YES;
    UILabel *valueLabel = [YTMUKTVControls labelWithText:[NSString stringWithFormat:@"%d", (int)lroundf(value)] size:15 weight:UIFontWeightBold alpha:1];
    valueLabel.textAlignment = NSTextAlignmentRight;
    [valueLabel.widthAnchor constraintEqualToConstant:32].active = YES;

    UIView *track = [[UIView alloc] init], *fill = [[UIView alloc] init];
    track.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.2];
    fill.backgroundColor = YTMUPlayerIcons.activeColor;
    track.layer.cornerRadius = fill.layer.cornerRadius = 3;
    fill.translatesAutoresizingMaskIntoConstraints = NO;
    [track addSubview:fill];
    NSLayoutConstraint *width = [fill.widthAnchor constraintEqualToAnchor:track.widthAnchor multiplier:MAX(0.001, MIN(1, value / 100))];
    [NSLayoutConstraint activateConstraints:@[
        [track.heightAnchor constraintEqualToConstant:6], [fill.topAnchor constraintEqualToAnchor:track.topAnchor], [fill.bottomAnchor constraintEqualToAnchor:track.bottomAnchor],
        [fill.leadingAnchor constraintEqualToAnchor:track.leadingAnchor], width
    ]];
    UIStackView *row = [YTMUKTVControls stackOf:@[nameLabel, track, valueLabel] axis:UILayoutConstraintAxisHorizontal spacing:12];
    row.alignment = UIStackViewAlignmentCenter;
    return row;
}

- (void)showTotal:(float)total {
    NSMutableAttributedString *text = [[YTMUKTVStaff textOfTotal:total size:84 alpha:1] mutableCopy];
    [text appendAttributedString:[[NSAttributedString alloc] initWithString:[@" " stringByAppendingString:LOC(@"KTV_POINTS")] attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:20 weight:UIFontWeightBold], NSForegroundColorAttributeName: [UIColor whiteColor]
    }]];
    self.totalLabel.attributedText = text;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.appearDate == 0) self.appearDate = CACurrentMediaTime();
}

// Counts up, slower at the end
- (void)tick {
    if (self.isCounted || self.appearDate == 0) return;
    CGFloat progress = MIN(1, (CACurrentMediaTime() - self.appearDate) / kCounting);
    [self showTotal:self.total * (1 - pow(1 - progress, 4))];
    if (progress < 1) return;
    self.isCounted = YES;
    [self showTotal:self.total];
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
    [UIView animateWithDuration:0.3 animations:^{
        self.bestLabel.alpha = self.comparisonLabel.alpha = 1;
    }];
}

- (void)singAgain {
    if (self.didChooseAgain) self.didChooseAgain();
    [self goBack];
}

- (void)makeVideo {
    YTMUKTVMixPage *page = [[YTMUKTVMixPage alloc] initWithSong:self.song engine:self.engine];
    page.score = self.score;
    [self.navigationController pushViewController:page animated:YES];
}

@end
