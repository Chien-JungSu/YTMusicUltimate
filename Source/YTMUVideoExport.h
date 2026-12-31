#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>

// Writes a video that is drawn picture by picture, with the audio of a file. iOS only encodes videos while the app
// is open, so if the user leaves it, it starts over when they come back. Has to be created on the main thread.
@interface YTMUVideoExport : NSObject
@property (nonatomic) CGSize size; // In points, has to be even in pixels
@property (nonatomic) CGFloat scale;
@property (nonatomic) NSInteger bitRate;
@property (nonatomic, strong) AVAsset *asset;
@property (nonatomic) CMTimeRange range; // Of the asset, which is also how long the video is
@property (nonatomic, strong) AVAudioMix *audioMix;
@property (nonatomic, strong) UIImage *background; // Drawn only once, may be nil
@property (nonatomic, copy) void (^drawing)(NSTimeInterval time); // Into the current context, on another thread
@property (nonatomic, copy) void (^progress)(float progress); // On the main thread
@property (nonatomic, strong) NSURL *url;
@property (atomic) BOOL isCancelled;
- (BOOL)run; // Takes a while, not on the main thread
@end
