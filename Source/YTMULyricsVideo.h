#import <UIKit/UIKit.h>
#import "YTMULyricsDesign.h"
#import "YTMULyricsLineView.h"
#import "YTMUSongClip.h"

// A few lines of synced lyrics with the song, each line lights up when it is sung. All methods must be called
// on the main thread.
@interface YTMULyricsVideo : NSObject
// The end is that of the last line, or 0 if it is the last one of the song
- (instancetype)initWithTimes:(NSArray<NSNumber *> *)times end:(NSTimeInterval)end clip:(YTMUSongClip *)clip;
@property (nonatomic, copy) NSArray<YTMULyricsLineView *> *lines; // As many as times
- (void)setDesign:(YTMULyricsDesign *)design; // Draws everything again, and cancels an export

// The completion gets nil if it failed or was cancelled. The file is kept until the design changes or this
// object is released.
- (void)exportWithProgress:(void (^)(float progress))progress completion:(void (^)(NSURL *url, BOOL wasCancelled))completion;
- (void)cancelExport;
@end

// Plays it over and over. Pauses what the app or the offline player play, until stop.
@interface YTMULyricsVideoView : UIView
- (instancetype)initWithVideo:(YTMULyricsVideo *)video;
- (void)refresh; // After the design changed
- (void)play; // Loads the song first
- (void)pause;
- (void)stop;
@end
