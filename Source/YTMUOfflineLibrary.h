#import <UIKit/UIKit.h>

// A saved file named "Artist - Title.m4a"
@interface YTMUOfflineSong : NSObject
@property (nonatomic, copy) NSString *path; // Relative to the downloads, "Folder/Artist - Title.m4a"
@property (nonatomic, copy) NSDate *date;
@property (nonatomic) long long size; // With its cover and lyrics, only set by songsInFolder:
@property (nonatomic, readonly) NSString *name; // "Artist - Title"
@property (nonatomic, readonly) NSString *title;
@property (nonatomic, readonly) NSString *artist; // Empty if unknown
@property (nonatomic, readonly) NSString *folder; // Empty for the default folder
@property (nonatomic, readonly) NSURL *audioURL;
@property (nonatomic, readonly) NSURL *coverURL;
@property (nonatomic, readonly) NSURL *lyricsURL; // See YTMULyrics
- (UIImage *)loadCover;
- (BOOL)matchesSearch:(NSString *)text;
@end

typedef NS_ENUM(NSInteger, YTMUOfflineSort) {
    YTMUOfflineSortNewest,
    YTMUOfflineSortOldest,
    YTMUOfflineSortTitle,
    YTMUOfflineSortArtist
};

// The files in Documents/YTMusicUltimate. Songs directly in it belong to the default folder, whose
// name is an empty string, and its subdirectories are the other folders.
@interface YTMUOfflineLibrary : NSObject
@property (class, nonatomic) YTMUOfflineSort sort;

// Sorted, nil for the songs of all folders
+ (NSArray<YTMUOfflineSong *> *)songsInFolder:(NSString *)folder;

// "12.3 MB"
+ (NSString *)sizeOfSongs:(NSArray<YTMUOfflineSong *> *)songs;
// "1 hr, 5 min". The files of new songs have to be read for it, the completion is called immediately without them.
+ (void)durationOfSongs:(NSArray<YTMUOfflineSong *> *)songs completion:(void (^)(NSString *duration))completion;

// Without the default folder
+ (NSArray<NSString *> *)folders;
+ (NSString *)displayNameOfFolder:(NSString *)folder;
+ (NSURL *)URLOfFolder:(NSString *)folder;

// Returns the existing folder if there is one with that name, or nil if the name can't be used
+ (NSString *)createFolder:(NSString *)name;
// Returns the new name, or nil if it can't be used
+ (NSString *)renameFolder:(NSString *)folder to:(NSString *)name;
// Its songs are moved to the default folder. NO if something had to stay.
+ (BOOL)deleteFolder:(NSString *)folder;

// These also tell the player. Return NO if some file couldn't be changed.
+ (BOOL)moveSongs:(NSArray<YTMUOfflineSong *> *)songs toFolder:(NSString *)folder;
+ (BOOL)renameSong:(YTMUOfflineSong *)song to:(NSString *)name;
+ (BOOL)removeSongs:(NSArray<YTMUOfflineSong *> *)songs;

// Looks for "Artist - Title" in every folder, nil if it isn't saved
+ (NSURL *)audioURLForName:(NSString *)name;
+ (YTMUOfflineSong *)songForName:(NSString *)name;

// Without case, accents and the difference between traditional and simplified Chinese
+ (NSString *)searchableText:(NSString *)text;

// The chosen picture is a hidden file in the folder. Without one it is made of the covers of the songs.
+ (BOOL)hasCustomCoverOfFolder:(NSString *)folder;
+ (UIImage *)coverOfFolder:(NSString *)folder songs:(NSArray<YTMUOfflineSong *> *)songs;
+ (BOOL)setCover:(UIImage *)cover ofFolder:(NSString *)folder; // nil removes it
@end
