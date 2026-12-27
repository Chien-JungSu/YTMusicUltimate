#import "YTMUPlayerButtons.h"

@interface YTIElementRenderer : NSObject
@property (nonatomic, copy, readwrite) NSData *trackingParams;
- (instancetype)initWithElementData:(NSData *)data;
- (NSData *)elementData;
@end

%group PlayerButtons
%hook YTMNowPlayingView
- (void)setActionBarWithElementRenderer:(YTIElementRenderer *)renderer parentResponder:(id)responder context:(id)context {
    if ([renderer isKindOfClass:%c(YTIElementRenderer)]) {
        NSData *data = [renderer elementData];
        NSData *newData = [data isKindOfClass:[NSData class]] ? [YTMUPlayerButtons changedDescription:data] : nil;
        if (newData) {
            YTIElementRenderer *newRenderer = [[%c(YTIElementRenderer) alloc] initWithElementData:newData];
            newRenderer.trackingParams = renderer.trackingParams;
            if (newRenderer) renderer = newRenderer;
        }
    }
    %orig(renderer, responder, context);
}
%end
%end

%ctor {
    NSDictionary *settings = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    if ([settings[@"YTMUltimateIsEnabled"] boolValue]) %init(PlayerButtons);
}
