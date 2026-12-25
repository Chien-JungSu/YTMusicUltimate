#import "YTMUFolderPicker.h"
#import "YTMUOfflineLibrary.h"
#import "Headers/YTMToastController.h"
#import "Headers/Localization.h"

static UIWindow *pickerWindow;
static __weak UIWindow *previousKeyWindow;

@implementation YTMUFolderPicker

+ (void)present:(UIAlertController *)alert {
    if (!pickerWindow) {
        UIWindow *keyWindow = [UIApplication sharedApplication].keyWindow;
        UIWindowScene *scene = keyWindow.windowScene;
        previousKeyWindow = keyWindow;
        pickerWindow = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
        pickerWindow.windowLevel = UIWindowLevelAlert;
        pickerWindow.backgroundColor = [UIColor clearColor];
        pickerWindow.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        pickerWindow.rootViewController = [[UIViewController alloc] init];
        [pickerWindow makeKeyAndVisible];
    }

    UIViewController *root = pickerWindow.rootViewController;
    alert.popoverPresentationController.sourceView = root.view;
    alert.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(root.view.bounds), CGRectGetMidY(root.view.bounds), 1, 1);
    alert.popoverPresentationController.permittedArrowDirections = 0;
    [root presentViewController:alert animated:YES completion:nil];
}

+ (void)close {
    pickerWindow.hidden = YES;
    pickerWindow = nil;
    [previousKeyWindow makeKeyWindow];
}

+ (void)chooseFolderWithTitle:(NSString *)title suggestedName:(NSString *)suggestedName excluding:(NSString *)excludedFolder completion:(void (^)(NSString *))completion {
    if (pickerWindow) return;

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSString *folder in [@[@""] arrayByAddingObjectsFromArray:[YTMUOfflineLibrary folders]]) {
        if ([folder isEqualToString:excludedFolder]) continue;
        [sheet addAction:[UIAlertAction actionWithTitle:[YTMUOfflineLibrary displayNameOfFolder:folder] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [self close];
            completion(folder);
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:[@"+ " stringByAppendingString:LOC(@"NEW_FOLDER")] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self close];
        [self createFolderWithSuggestedName:suggestedName completion:completion];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        [self close];
    }]];
    [self present:sheet];
}

+ (void)chooseFrom:(NSArray<NSString *> *)titles title:(NSString *)title completion:(void (^)(NSUInteger))completion {
    if (pickerWindow) return;

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [titles enumerateObjectsUsingBlock:^(NSString *option, NSUInteger index, BOOL *stop) {
        [sheet addAction:[UIAlertAction actionWithTitle:option style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [self close];
            completion(index);
        }]];
    }];
    [sheet addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        [self close];
    }]];
    [self present:sheet];
}

+ (void)createFolderWithSuggestedName:(NSString *)suggestedName completion:(void (^)(NSString *))completion {
    [self askNameWithTitle:LOC(@"NEW_FOLDER") text:suggestedName completion:^(NSString *name) {
        NSString *folder = [YTMUOfflineLibrary createFolder:name];
        if (folder) {
            completion(folder);
        } else {
            [[[NSClassFromString(@"YTMToastController") alloc] init] showMessage:LOC(@"FOLDER_NAME_INVALID")];
        }
    }];
}

+ (void)askNameWithTitle:(NSString *)title text:(NSString *)text completion:(void (^)(NSString *))completion {
    if (pickerWindow) return;

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
    __weak UIAlertController *weakAlert = alert;
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.text = text;
        textField.placeholder = title;
        textField.clearButtonMode = UITextFieldViewModeAlways;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"CANCEL") style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        [self close];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:LOC(@"DONE") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = weakAlert.textFields.firstObject.text ?: @"";
        [self close];
        completion(name);
    }]];
    [self present:alert];
}

@end
