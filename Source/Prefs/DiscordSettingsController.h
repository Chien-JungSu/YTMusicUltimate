#import <UIKit/UIKit.h>
#import "../Headers/Localization.h"

@interface DiscordSettingsController : UIViewController <UITableViewDelegate, UITableViewDataSource>
@property (nonatomic, strong) UITableView *tableView;
@end
