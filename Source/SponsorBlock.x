#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import "Headers/Localization.h"
#import "Headers/YTMToastController.h"
#import "Headers/YTPlayerViewController.h"

#define ytmuBool(key) [[[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"][key] boolValue]
#define ytmuInt(key) [[[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"][key] integerValue]

// The toast API changed: YT Music 9.51 takes another action class, and calling the old selector crashes
static BOOL hasNewToastAPI() {
    return [%c(YTMToastController) instancesRespondToSelector:@selector(showMessage:action:infoType:duration:)];
}

static id toastAction(NSString *title, void (^handler)(void)) {
    Class actionClass = hasNewToastAPI() ? %c(MDCSnackbarMessageAction) : %c(GOOHUDMessageAction);
    GOOHUDMessageAction *action = [[actionClass alloc] init];
    action.title = title;
    [action setHandler:handler];
    return action;
}

static void showToast(NSString *message, id action) {
    YTMToastController *toastController = [[%c(YTMToastController) alloc] init];
    CGFloat duration = ytmuInt(@"sbDuration");

    if (hasNewToastAPI()) {
        [toastController showMessage:message action:action infoType:0 duration:duration];
    } else if ([toastController respondsToSelector:@selector(showMessage:HUDMessageAction:infoType:duration:)]) {
        [toastController showMessage:message HUDMessageAction:action infoType:0 duration:duration];
    }
}

%hook YTPlayerViewController
%property (nonatomic, strong) NSMutableDictionary *sponsorBlockValues;

- (void)playbackController:(id)arg1 didActivateVideo:(id)arg2 withPlaybackData:(id)arg3 {
    %orig;

    if (!ytmuBool(@"sponsorBlock")) return;

    self.sponsorBlockValues = [NSMutableDictionary dictionary];

    NSURLRequest *request = [NSURLRequest requestWithURL:[NSURL URLWithString:[NSString stringWithFormat:@"https://sponsor.ajay.app/api/skipSegments?videoID=%@&categories=%@", self.currentVideoID, @"%5B%22music_offtopic%22%5D"]]];

    [[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (!error) {
            NSDictionary *jsonResponse = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([NSJSONSerialization isValidJSONObject:jsonResponse]) {
                NSMutableDictionary *segments = [NSMutableDictionary dictionary];
                for (NSDictionary *segmentDict in jsonResponse) {
                    NSString *uuid = segmentDict[@"UUID"];
                    [segments setObject:@(1) forKey:uuid];
                }

                [self.sponsorBlockValues setObject:jsonResponse forKey:self.currentVideoID];
                [self.sponsorBlockValues setObject:segments forKey:@"segments"];
            }
        }
    }] resume];
}

- (void)singleVideo:(id)video currentVideoTimeDidChange:(id)time {
    %orig;

    [self skipSegment];
}

- (void)potentiallyMutatedSingleVideo:(id)video currentVideoTimeDidChange:(id)time {
    %orig;

    [self skipSegment];
}

%new
- (void)skipSegment {
    if (ytmuBool(@"sponsorBlock") && [NSJSONSerialization isValidJSONObject:self.sponsorBlockValues]) {
        NSDictionary *sponsorBlockValues = [self.sponsorBlockValues objectForKey:self.currentVideoID];
        NSMutableDictionary *segmentSkipValues = [self.sponsorBlockValues objectForKey:@"segments"];

        for (NSDictionary *jsonDictionary in sponsorBlockValues) {
            NSString *uuid = [jsonDictionary objectForKey:@"UUID"];
            NSNumber *segmentSkipValue = [segmentSkipValues objectForKey:uuid];

            // Going back to it later, for example to the start of the song, is on purpose
            if (segmentSkipValue && self.currentVideoMediaTime > [[jsonDictionary objectForKey:@"segment"][1] floatValue]) {
                [segmentSkipValues setObject:@(0) forKey:uuid];
                continue;
            }

            if (segmentSkipValue && [segmentSkipValue isEqual:@(1)]
                && [[jsonDictionary objectForKey:@"category"] isEqual:@"music_offtopic"]
                && self.currentVideoMediaTime >= [[jsonDictionary objectForKey:@"segment"][0] floatValue]
                && self.currentVideoMediaTime <= ([[jsonDictionary objectForKey:@"segment"][1] floatValue] - 1)) {

                [segmentSkipValues setObject:@(0) forKey:uuid];
                [self.sponsorBlockValues setObject:segmentSkipValues forKey:@"segments"];

                id unskipAction = toastAction(LOC(@"UNSKIP"), ^{
                    [self seekToTime:[[jsonDictionary objectForKey:@"segment"][0] floatValue]];
                });
                
                id skipAction = toastAction(LOC(@"SKIP"), ^{
                    [self seekToTime:[[jsonDictionary objectForKey:@"segment"][1] floatValue]];

                    showToast(LOC(@"SEGMENT_SKIPPED"), unskipAction);
                });

                if (ytmuInt(@"sbSkipMode") == 0) {
                    [self seekToTime:[[jsonDictionary objectForKey:@"segment"][1] floatValue]];

                    showToast(LOC(@"SEGMENT_SKIPPED"), unskipAction);
                }

                else {
                    showToast(LOC(@"FOUND_SEGMENT"), skipAction);
                }
            }
        }
    }
}
%end

%ctor {
    NSMutableDictionary *mutableDict = [NSMutableDictionary dictionaryWithDictionary:[[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"]];

    if (mutableDict[@"sbSkipMode"] == nil) {
        [mutableDict setObject:@(0) forKey:@"sbSkipMode"];
    }

    if (mutableDict[@"sbDuration"] == nil) {
        [mutableDict setObject:@(10) forKey:@"sbDuration"];
    }

    [[NSUserDefaults standardUserDefaults] setObject:mutableDict forKey:@"YTMUltimate"];
}