#import "DiscordSettingsController.h"
#import "../YTMUDiscord.h"

@implementation DiscordSettingsController

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"Discord";
    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    [self.view addSubview:self.tableView];

    [[NSNotificationCenter defaultCenter] addObserver:self.tableView selector:@selector(reloadData) name:YTMUDiscordDidChange object:nil];
}

- (void)dealloc {
    if (_tableView) [[NSNotificationCenter defaultCenter] removeObserver:_tableView];
}

#pragma mark - Table view stuff
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return UITableViewAutomaticDimension;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section == 1 ? YTMUDiscord.status : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];

    if (indexPath.section == 0) {
        cell.textLabel.text = LOC(@"DISCORD_ACTIVITY");
        cell.textLabel.adjustsFontSizeToFitWidth = YES;
        cell.detailTextLabel.text = LOC(@"DISCORD_ACTIVITY_DESC");
        cell.detailTextLabel.numberOfLines = 0;
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];

        ABCSwitch *switchControl = [[NSClassFromString(@"ABCSwitch") alloc] init];
        switchControl.onTintColor = [UIColor colorWithRed:30.0/255.0 green:150.0/255.0 blue:245.0/255.0 alpha:1.0];
        [switchControl addTarget:self action:@selector(toggleSwitch:) forControlEvents:UIControlEventValueChanged];
        switchControl.on = YTMUDiscord.isOn && YTMUDiscord.isLoggedIn;
        cell.accessoryView = switchControl;
    } else {
        cell.textLabel.text = YTMUDiscord.isLoggedIn ? LOC(@"DISCORD_LOG_OUT") : LOC(@"DISCORD_LOG_IN");
        cell.textLabel.textColor = YTMUDiscord.isLoggedIn ? [UIColor systemRedColor] : [UIColor systemBlueColor];
    }
    return cell;
}

- (BOOL)tableView:(UITableView *)tableView shouldHighlightRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == 1;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 1) return;
    if (YTMUDiscord.isLoggedIn) {
        [YTMUDiscord logOut];
    } else {
        [YTMUDiscord logIn];
    }
}

- (void)toggleSwitch:(UISwitch *)sender {
    YTMUDiscord.isOn = sender.isOn; // Without an account it logs in first
}

@end
