#import "YTMUCaptionView.h"
#import "YTMUNowLyrics.h"

@implementation YTMUCaptionView {
    NSString *_shownState;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.fontSize = 17;
    self.minimumFontSize = 9;
    self.color = [UIColor colorWithWhite:1.0 alpha:0.9];
    self.isAccessibilityElement = YES;
    // On covers of any color
    self.layer.shadowColor = [UIColor blackColor].CGColor;
    self.layer.shadowOffset = CGSizeZero;
    self.layer.shadowRadius = 4;
    self.layer.shadowOpacity = 0.8;
    return self;
}

- (CGFloat)rowHeight {
    return [self rowHeightWithFurigana:YTMUNowLyrics.showsFurigana romaji:YTMUNowLyrics.showsRomaji] + 1;
}

- (void)refresh {
    NSString *state = [NSString stringWithFormat:@"%@\n%@\n%d", YTMUNowLyrics.line, YTMUNowLyrics.romaji, YTMUNowLyrics.showsFurigana];
    if ([state isEqualToString:_shownState]) return;
    _shownState = state;
    self.accessibilityLabel = YTMUNowLyrics.line;
    [UIView transitionWithView:self duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
        [YTMUNowLyrics setUpLineView:self];
    } completion:nil];
}

@end
