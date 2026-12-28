#import <UIKit/UIKit.h>
#import "YTMULyricsDesign.h"
#import "YTMULyricsLineView.h"
#import "YTMUSongClip.h"

// 30 seconds of a song with its synced lyrics: the current line is at the top with a marker over it, and the
// next ones move up when they are sung. All methods must be called on the main thread.
@interface YTMULyricsVideo : NSObject
// All lines of the song, which are only used for this. The clip is that of the whole song.
- (instancetype)initWithLines:(NSArray<YTMULyricsLineView *> *)lines times:(NSArray<NSNumber *> *)times startLine:(NSUInteger)startLine clip:(YTMUSongClip *)clip;
// Changing one of these cancels an export
@property (nonatomic) NSUInteger startLine;
- (void)setDesign:(YTMULyricsDesign *)design;

// The completion gets nil if it failed or was cancelled. The file is kept until this object is released.
- (void)exportWithProgress:(void (^)(float progress))progress completion:(void (^)(NSURL *url, BOOL wasCancelled))completion;
- (void)cancelExport;
@end

// Plays it over and over, the lyrics can be dragged to choose the start. Pauses what the app or the offline
// player play, until stop.
@interface YTMULyricsVideoView : UIView
- (instancetype)initWithVideo:(YTMULyricsVideo *)video;
@property (nonatomic, copy) void (^didChooseStart)(void);
- (void)refresh; // Before it is shown and after the design changed
- (void)play; // Loads the song first
- (void)pause;
- (void)stop;
@end
