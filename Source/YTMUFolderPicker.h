#import <UIKit/UIKit.h>

// Asks for a folder of the saved songs or something else, in a window of its own so that it works from anywhere.
// The completions are not called if the user cancels.
@interface YTMUFolderPicker : NSObject
// suggestedName is filled in when creating a folder, excludedFolder is not offered. Both can be nil.
+ (void)chooseFolderWithTitle:(NSString *)title suggestedName:(NSString *)suggestedName excluding:(NSString *)excludedFolder completion:(void (^)(NSString *folder))completion;
+ (void)createFolderWithSuggestedName:(NSString *)suggestedName completion:(void (^)(NSString *folder))completion;
+ (void)askNameWithTitle:(NSString *)title text:(NSString *)text completion:(void (^)(NSString *name))completion;
+ (void)chooseFrom:(NSArray<NSString *> *)titles title:(NSString *)title completion:(void (^)(NSUInteger index))completion;
@end
