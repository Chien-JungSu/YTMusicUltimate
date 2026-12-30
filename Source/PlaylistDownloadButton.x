#import <objc/runtime.h>
#import "PlaylistDownloadButton.h"
#import "YTMUPlaylistDownloader.h"
#import "YTMUSongDownloader.h"
#import "YTMUMenuDownload.h"
#import "Headers/YTMBrowseViewController.h"
#import "Headers/YTICommand.h"

@interface GPBMessage : NSObject
- (NSArray *)extensionsCurrentlySet;
- (id)getExtension:(id)extension;
@end

@interface YTIYPCGetOfflineUpsellEndpoint : GPBMessage
@property (nonatomic, copy, readwrite) NSString *params;
@end

@interface YTIOfflineVideoEndpoint : GPBMessage
@property (nonatomic, copy, readwrite) NSString *videoId;
@property (nonatomic, readwrite) int action;
@end

@interface YTIElementRenderer : NSObject
@property (nonatomic, copy, readwrite) NSData *trackingParams;
- (instancetype)initWithElementData:(NSData *)data;
- (NSData *)elementData;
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
        // A menu over the page may be the one of a song
        if ([responder isKindOfClass:%c(YTActionSheetDialogViewController)]) return nil;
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

// Songs have their own switch in the settings
static CFTimeInterval appDownloadTime = -INFINITY;

void YTMUUseDownloadOfApp(void) {
    appDownloadTime = CACurrentMediaTime();
}

static BOOL downloadsSongs(void) {
    return YTMU(@"YTMUltimateIsEnabled") && YTMU(@"downloadAudio") && CACurrentMediaTime() - appDownloadTime > 2;
}

// Accounts without Premium get this command from the button instead, also from the menus. The id is inside
// of its parameters. That of a playlist is in field 2 or 3 of a message in there.
static NSString *playlistIDFromUpsellParams(NSString *params) {
    NSData *data = [YTMUMenuDownload messageOfParams:params];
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

        NSString *videoID = [YTMUMenuDownload videoIDOfParams:endpoint.params];
        if (videoID) {
            if (!downloadsSongs()) return NO;
            [YTMUSongDownloader downloadVideoID:videoID];
            return YES;
        }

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

// Other menus have this command for songs. 1 is to add one, others remove it or try it again.
static BOOL handleOfflineVideoCommand(GPBMessage *command) {
    if (!downloadsSongs() || ![command respondsToSelector:@selector(extensionsCurrentlySet)]) return NO;

    for (id extension in [command extensionsCurrentlySet]) {
        YTIOfflineVideoEndpoint *endpoint = [command getExtension:extension];
        if (![endpoint isKindOfClass:%c(YTIOfflineVideoEndpoint)]) continue;
        if (endpoint.action != 1 || endpoint.videoId.length == 0) return NO;
        [YTMUSongDownloader downloadVideoID:endpoint.videoId];
        return YES;
    }
    return NO;
}

%hook YTMOfflineVideoEndpointCommandImpl
- (void)executeWithCommand:(id)command entry:(id)entry fromView:(id)fromView sender:(id)sender completionBlock:(void (^)(id, id))completion {
    if (!handleOfflineVideoCommand(command)) return %orig;
    if (completion) completion(nil, nil);
}
%end

// The row in the menus is ours then, so it doesn't need Premium
%hook YTMMenuController
- (void)menuItemWithElementRenderer:(YTIElementRenderer *)renderer entry:(id)entry firstResponder:(id)firstResponder {
    if (downloadsSongs() && [renderer isKindOfClass:%c(YTIElementRenderer)]) {
        NSData *data = [renderer elementData];
        NSData *newData = [data isKindOfClass:[NSData class]] ? [YTMUMenuDownload ownRow:data] : nil;
        YTIElementRenderer *newRenderer = newData ? [[%c(YTIElementRenderer) alloc] initWithElementData:newData] : nil;
        if (newRenderer) {
            newRenderer.trackingParams = renderer.trackingParams;
            renderer = newRenderer;
        }
    }
    %orig(renderer, entry, firstResponder);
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
