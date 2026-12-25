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

static NSString *browseIDForResponder(UIResponder *responder) {
    for (; responder; responder = responder.nextResponder) {
        if (![responder isKindOfClass:%c(YTMBrowseViewController)]) continue;
        NSString *browseID = playlistBrowseID((UIViewController *)responder);
        if (browseID) return browseID;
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

    NSString *browseID = browseIDForResponder(view);
    if (!browseID) return NO;

    // Anything larger is a container that merely has the button in it
    BOOL isButtonSized = view.bounds.size.width < 150 && view.bounds.size.height < 100;
    if (!mentionsDownload(nodeKey) && !(isButtonSized && isDownloadView(view, 3))) return NO;

    [[YTMUPlaylistDownloader sharedInstance] toggleWithBrowseID:browseID];
    return YES;
}

// Every "download this playlist or album" button and menu item ends up here
%hook YTMOfflinePlaylistActionControllerImpl
- (void)performAction:(long long)action withPlaylistID:(NSString *)playlistID offlineabilityRenderer:(id)renderer hideViewButton:(BOOL)hideViewButton firstResponder:(id)firstResponder entry:(id)entry {
    BOOL isAdd = action == 0; // Others remove, resync or refresh a playlist
    if (!isAdd || playlistID.length == 0 || !YTMU(@"YTMUltimateIsEnabled")) return %orig;

    NSString *browseID = [playlistID hasPrefix:@"VL"] ? playlistID : [@"VL" stringByAppendingString:playlistID];
    [[YTMUPlaylistDownloader sharedInstance] toggleWithBrowseID:browseID];
}
%end

// Accounts without Premium can get this instead. It downloads a song if there is one, and does nothing for a playlist.
static BOOL didSendSongCommand = NO;

%hook YTMYPCGetOfflineUpsellEndpointCommandHandlerImpl
- (void)executeWithCommand:(id)command entry:(id)entry fromView:(id)fromView sender:(id)sender {
    didSendSongCommand = NO;
    %orig;
    if (didSendSongCommand || !YTMU(@"YTMUltimateIsEnabled")) return;

    NSString *browseID = [fromView isKindOfClass:[UIResponder class]] ? browseIDForResponder(fromView) : nil;
    if (browseID) [[YTMUPlaylistDownloader sharedInstance] toggleWithBrowseID:browseID];
}

- (void)sendOfflineVideoCommandForEntry:(id)entry videoID:(id)videoID sender:(id)sender {
    didSendSongCommand = YES;
    %orig;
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
