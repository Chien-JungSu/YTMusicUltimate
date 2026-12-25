#import <UIKit/UIKit.h>

// Starts downloading the playlist or album if the tapped view is the download button of its page.
// Returns NO if the tap should be handled by the app.
extern BOOL YTMUHandlePlaylistDownloadTap(UIView *view, NSString *nodeKey);
