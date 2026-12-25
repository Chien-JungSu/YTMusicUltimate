#import <objc/runtime.h>
#import "PlaylistDownloadButton.h"
#import "YTMUPlaylistDownloader.h"
#import "Headers/YTMBrowseViewController.h"
#import "Headers/YTICommand.h"

@interface GPBMessage : NSObject
- (NSArray *)extensionsCurrentlySet;
- (id)getExtension:(id)extension;
@end

@interface YTIYPCGetOfflineUpsellEndpoint : GPBMessage
@property (nonatomic, copy, readwrite) NSString *params;
@end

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

// Accounts without Premium get this command from the button instead. The playlist id is inside of its
// parameters: a URL encoded Base64 string of a protobuf message, with the id in field 2 or 3.
// The parameters of a song only have a video id, which is shorter.
static NSString *playlistIDFromUpsellParams(NSString *params) {
    NSString *base64 = [params stringByRemovingPercentEncoding];
    base64 = [[base64 stringByReplacingOccurrencesOfString:@"-" withString:@"+"] stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    base64 = [base64 stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"="]];
    if (base64.length == 0) return nil;
    base64 = [base64 stringByPaddingToLength:(base64.length + 3) / 4 * 4 withString:@"=" startingAtIndex:0];

    NSData *data = [[NSData alloc] initWithBase64EncodedString:base64 options:0];
    const uint8_t *bytes = data.bytes;
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"] invertedSet];

    for (NSUInteger i = 0; i + 2 < data.length; i++) {
        BOOL isStringField = bytes[i] == 0x12 || bytes[i] == 0x1a;
        NSUInteger length = bytes[i + 1];
        if (!isStringField || length < 13 || length > 100 || i + 2 + length > data.length) continue;

        NSString *playlistID = [[NSString alloc] initWithBytes:bytes + i + 2 length:length encoding:NSASCIIStringEncoding];
        if (playlistID && [playlistID rangeOfCharacterFromSet:invalid].location == NSNotFound) return playlistID;
    }
    return nil;
}

static BOOL handleUpsellCommand(GPBMessage *command) {
    if (!YTMU(@"YTMUltimateIsEnabled") || ![command respondsToSelector:@selector(extensionsCurrentlySet)]) return NO;

    for (id extension in [command extensionsCurrentlySet]) {
        YTIYPCGetOfflineUpsellEndpoint *endpoint = [command getExtension:extension];
        if (![endpoint isKindOfClass:%c(YTIYPCGetOfflineUpsellEndpoint)]) continue;

        NSString *playlistID = playlistIDFromUpsellParams(endpoint.params);
        if (!playlistID) return NO;

        [[YTMUPlaylistDownloader sharedInstance] toggleWithBrowseID:[@"VL" stringByAppendingString:playlistID]];
        return YES;
    }
    return NO;
}

%hook YTMYPCGetOfflineUpsellEndpointCommandHandlerImpl
- (void)executeWithCommand:(id)command entry:(id)entry fromView:(id)fromView sender:(id)sender {
    if (!handleUpsellCommand(command)) %orig;
}
%end

%hook YTYPCGetOfflineUpsellEndpointCommandHandlerImpl
- (void)executeWithCommand:(id)command entry:(id)entry fromView:(id)fromView sender:(id)sender {
    if (!handleUpsellCommand(command)) %orig;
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
