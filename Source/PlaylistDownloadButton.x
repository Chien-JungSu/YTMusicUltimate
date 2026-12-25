#import <objc/runtime.h>
#import "PlaylistDownloadButton.h"
#import "YTMUPlaylistDownloader.h"
#import "Headers/YTMBrowseViewController.h"
#import "Headers/YTICommand.h"

static BOOL YTMU(NSString *key) {
    NSDictionary *YTMUltimateDict = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"YTMUltimate"];
    return [YTMUltimateDict[key] boolValue];
}

// Id of the playlist (VL...) or album (MPRE...) page, nil for other pages
static NSString *playlistBrowseID(UIViewController *browseVC) {
    for (NSString *name in @[@"_navEndpoint", @"_navigationEndpoint"]) {
        if (class_getInstanceVariable([browseVC class], name.UTF8String) == NULL) continue;

        YTICommand *endpoint = [browseVC valueForKey:name];
        if (![endpoint respondsToSelector:@selector(browseEndpoint)]) continue;

        NSString *browseID = endpoint.browseEndpoint.browseId;
        if ([browseID hasPrefix:@"VL"] || [browseID hasPrefix:@"MPRE"]) return browseID;
    }
    return nil;
}

static BOOL mentionsDownload(NSString *text) {
    if (![text isKindOfClass:[NSString class]]) return NO;
    for (NSString *word in @[@"download", @"offline", @"下載", @"下载"]) {
        if ([text localizedCaseInsensitiveContainsString:word]) return YES;
    }
    return NO;
}

static BOOL isDownloadView(UIView *view, NSInteger depth) {
    if (mentionsDownload(view.accessibilityIdentifier) || mentionsDownload(view.accessibilityLabel)) return YES;
    if (depth == 0) return NO;
    for (UIView *subview in view.subviews) {
        if (isDownloadView(subview, depth - 1)) return YES;
    }
    return NO;
}

BOOL YTMUHandlePlaylistDownloadTap(UIView *view, NSString *nodeKey) {
    if (!view || !YTMU(@"YTMUltimateIsEnabled")) return NO;

    NSString *browseID = nil;
    for (UIResponder *responder = view; responder && !browseID; responder = responder.nextResponder) {
        if ([responder isKindOfClass:%c(YTMBrowseViewController)]) browseID = playlistBrowseID((UIViewController *)responder);
    }
    if (!browseID) return NO;

    // Anything larger is a container that merely has the button in it
    BOOL isButtonSized = view.bounds.size.width < 150 && view.bounds.size.height < 100;
    if (!mentionsDownload(nodeKey) && !(isButtonSized && isDownloadView(view, 3))) return NO;

    [[YTMUPlaylistDownloader sharedInstance] toggleWithBrowseID:browseID];
    return YES;
}

// The button is a regular control in some versions of the page
%hook UIApplication
- (BOOL)sendAction:(SEL)action to:(id)target from:(id)sender forEvent:(UIEvent *)event {
    if ([sender isKindOfClass:[UIControl class]] && event.allTouches.anyObject.phase == UITouchPhaseEnded && YTMUHandlePlaylistDownloadTap(sender, nil)) {
        return YES;
    }
    return %orig;
}
%end

// Lets the Downloads tab suggest the playlist that was opened last
%hook YTMBrowseViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    NSString *browseID = playlistBrowseID((UIViewController *)self);
    if ([browseID hasPrefix:@"VL"]) [YTMUPlaylistDownloader sharedInstance].lastBrowseID = browseID;
}
%end
