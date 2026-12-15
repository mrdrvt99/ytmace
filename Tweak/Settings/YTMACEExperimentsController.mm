#import "YTMACEExperimentsController.h"
#import "YTMACERootOptionsController.h"
#import "YTMACESettingsPages.h"
#import "../Features/Experiments/ExperimentFlags.h"
#import "../Runtime/Preferences.h"
#import "../Runtime/Localization.h"
#import "../UI/Assets.h"
#import "../UI/Notice.h"

#import <objc/message.h>

typedef NS_ENUM(NSInteger, YTMACEExperimentSection) {
    YTMACEExperimentSectionStatus,
    YTMACEExperimentSectionChanged,
    YTMACEExperimentSectionAll,
    YTMACEExperimentSectionCount
};

@interface YTMACEExperimentsController () <UISearchResultsUpdating>
@property(nonatomic, strong) NSArray<NSDictionary *> *flags;
@property(nonatomic, strong) NSArray<NSDictionary *> *shown;
@property(nonatomic, strong) NSArray<NSDictionary *> *changed;
@property(nonatomic, strong) NSMutableDictionary<NSString *, id> *youtubeValues;
@property(nonatomic, strong) UISearchController *search;
@property(nonatomic) NSUInteger topic;
@property(nonatomic, strong) NSArray<UIButton *> *chips;
@end

// Topic chips over the list. A flag belongs to a topic when its name has one
// of the words.
static NSArray<NSDictionary *> *YTMACEExperimentTopics(void) {
    return @[
        @{@"title": @"All", @"words": @[]},
        @{@"title": @"Library", @"words": @[@"library", @"offline", @"download", @"playlist"]},
        @{@"title": @"Player", @"words": @[@"player", @"playback", @"watch", @"video", @"pip", @"caption",
                                           @"quality", @"miniplayer", @"fullscreen", @"scrub", @"autoplay"]},
        @{@"title": @"Home & Feed", @"words": @[@"home", @"feed", @"browse", @"shelf", @"guide"]},
        @{@"title": @"Search", @"words": @[@"search"]},
        @{@"title": @"Comments", @"words": @[@"comment"]},
        @{@"title": @"Ads", @"words": @[@"ads", @"advert", @"promo", @"sponsor"]},
        @{@"title": @"Glass & Tabs", @"words": @[@"glass", @"floaty", @"pivotbar", @"tabbar", @"navigationbar"]},
    ];
}

static BOOL YTMACENameHasAny(NSString *name, NSArray<NSString *> *words) {
    if (words.count == 0) return YES;
    for (NSString *word in words) {
        if ([name containsString:word]) return YES;
    }
    return NO;
}

@implementation YTMACEExperimentsController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = YTMACELocalized(@"Experiments");
    self.tableView.cellLayoutMarginsFollowReadableWidth = NO;
    self.tableView.estimatedRowHeight = 56.0;
    if (@available(iOS 15.0, *)) self.tableView.sectionHeaderTopPadding = 0.0;
    self.youtubeValues = [NSMutableDictionary dictionary];
    self.flags = YTMACEExperimentFlags();

    self.search = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.search.searchResultsUpdater = self;
    self.search.obscuresBackgroundDuringPresentation = NO;
    self.search.hidesNavigationBarDuringPresentation = NO;
    self.search.searchBar.placeholder = YTMACELocalized(@"Search flags");
    self.search.searchBar.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.search.searchBar.autocorrectionType = UITextAutocorrectionTypeNo;
    self.navigationItem.searchController = self.search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    // In the navigation bar, not the bottom toolbar, so the restart notice
    // at the bottom isn't covered.
    if (@available(iOS 16.0, *)) {
        self.navigationItem.preferredSearchBarPlacement = UINavigationItemSearchBarPlacementStacked;
    }
    SEL toolbar = NSSelectorFromString(@"setSearchBarPlacementAllowsToolbarIntegration:");
    if ([self.navigationItem respondsToSelector:toolbar]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(self.navigationItem, toolbar, NO);
    }
    self.definesPresentationContext = YES;
    [self buildChips];
    [self reload];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setNavigationBarHidden:NO animated:NO];
    YTMACEApplyAppearance(self);
    self.tableView.backgroundColor = YTMACEInterfaceBackgroundColor(self.traitCollection);
    [self.tableView reloadData];
}

- (void)buildChips {
    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, 320, 48)];
    scroll.showsHorizontalScrollIndicator = NO;
    scroll.contentInset = UIEdgeInsetsMake(0, 16, 0, 16);
    NSMutableArray *chips = [NSMutableArray array];
    CGFloat x = 0.0;
    NSArray *topics = YTMACEExperimentTopics();
    for (NSUInteger index = 0; index < topics.count; index++) {
        UIButton *chip = [UIButton buttonWithType:UIButtonTypeCustom];
        [chip setTitle:YTMACELocalized(topics[index][@"title"]) forState:UIControlStateNormal];
        chip.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
        chip.layer.cornerRadius = 15.0;
        chip.tag = (NSInteger)index;
        [chip addTarget:self action:@selector(chipTapped:) forControlEvents:UIControlEventTouchUpInside];
        CGFloat width = ceil([chip.titleLabel.text sizeWithAttributes:@{NSFontAttributeName: chip.titleLabel.font}].width) + 28.0;
        chip.frame = CGRectMake(x, 9.0, width, 30.0);
        x += CGRectGetWidth(chip.bounds) + 8.0;
        [scroll addSubview:chip];
        [chips addObject:chip];
    }
    scroll.contentSize = CGSizeMake(x - 8.0, 48.0);
    self.chips = chips;
    self.tableView.tableHeaderView = scroll;
    [self styleChips];
}

- (void)styleChips {
    for (UIButton *chip in self.chips) {
        BOOL on = (NSUInteger)chip.tag == self.topic;
        chip.backgroundColor = on ? UIColor.labelColor : UIColor.tertiarySystemFillColor;
        [chip setTitleColor:on ? UIColor.systemBackgroundColor : UIColor.labelColor forState:UIControlStateNormal];
    }
}

- (void)chipTapped:(UIButton *)chip {
    self.topic = (NSUInteger)chip.tag;
    [self styleChips];
    [self reload];
}

- (void)reload {
    NSDictionary *overrides = YTMACEExperimentOverrides();
    NSMutableArray *changed = [NSMutableArray array];
    for (NSDictionary *flag in self.flags) {
        if (overrides[flag[@"key"]] != nil) [changed addObject:flag];
    }
    // An override whose flag YouTube no longer has still shows, so it can be removed.
    for (NSString *key in overrides) {
        if ([[changed valueForKey:@"key"] containsObject:key]) continue;
        NSRange dot = [key rangeOfString:@"."];
        NSString *name = dot.location == NSNotFound ? key : [key substringFromIndex:dot.location + 1];
        [changed addObject:@{@"key": key, @"name": name, @"source": @"", @"locked": @NO, @"missing": @YES}];
    }
    self.changed = changed;
    NSString *query = [self.search.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    // Words in any order, so "tab glass" finds ...LiquidGlass...Tab...
    NSArray *words = [query.lowercaseString componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSArray *topicWords = YTMACEExperimentTopics()[self.topic][@"words"];
    NSMutableArray *matches = [NSMutableArray array];
    for (NSDictionary *flag in self.flags) {
        NSString *name = [flag[@"name"] lowercaseString];
        // Android-only flags do nothing on iPhone; ones that also name iOS stay.
        NSString *original = flag[@"name"];
        if ([name containsString:@"android"] && ![original containsString:@"Ios"] &&
            ![original containsString:@"IOS"] && ![original hasPrefix:@"ios"]) {
            continue;
        }
        if (!YTMACENameHasAny(name, topicWords)) continue;
        BOOL all = YES;
        for (NSString *word in words) {
            if (word.length && ![name containsString:word]) { all = NO; break; }
        }
        if (all) [matches addObject:flag];
    }
    self.shown = matches;
    [self.tableView reloadData];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    (void)searchController;
    [self reload];
}

- (NSNumber *)youtubeValueFor:(NSString *)key {
    id cached = self.youtubeValues[key];
    if (cached == nil) {
        cached = YTMACEExperimentYouTubeValue(key) ?: (id)NSNull.null;
        self.youtubeValues[key] = cached;
    }
    return [cached isKindOfClass:NSNumber.class] ? cached : nil;
}

- (NSString *)onOff:(NSNumber *)value {
    return YTMACELocalized(value.boolValue ? @"On" : @"Off");
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    (void)tableView;
    return YTMACEExperimentSectionCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    switch (section) {
        case YTMACEExperimentSectionStatus:
            return YTMACEExperimentsPaused() && YTMACEExperimentOverrides().count ? 1 : 0;
        case YTMACEExperimentSectionChanged: return self.changed.count ? (NSInteger)self.changed.count + 1 : 0;
        default: return (NSInteger)self.shown.count;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    (void)tableView;
    if (section == YTMACEExperimentSectionChanged && self.changed.count) {
        return YTMACELocalized(@"Changed");
    }
    if (section == YTMACEExperimentSectionAll) {
        NSString *title = self.topic == 0 ? @"All Flags" : YTMACEExperimentTopics()[self.topic][@"title"];
        return [NSString stringWithFormat:@"%@ (%lu)", YTMACELocalized(title), (unsigned long)self.shown.count];
    }
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    (void)tableView;
    if (section == YTMACEExperimentSectionStatus) {
        return YTMACELocalized(@"YouTube Music's test features. Changes apply after YouTube Music restarts. Flags YTMACE uses are locked.");
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"flag"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"flag"];
        cell.textLabel.numberOfLines = 2;
        cell.textLabel.lineBreakMode = NSLineBreakByCharWrapping;
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
    }
    cell.backgroundColor = YTMACEInterfaceBackgroundColor(self.traitCollection);
    cell.textLabel.font = [UIFont systemFontOfSize:14.0];
    cell.textLabel.lineBreakMode = NSLineBreakByCharWrapping;
    cell.textLabel.numberOfLines = 2;
    cell.textLabel.textColor = UIColor.labelColor;
    cell.textLabel.textAlignment = NSTextAlignmentNatural;
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.detailTextLabel.text = nil;
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;

    if (indexPath.section == YTMACEExperimentSectionStatus) {
        cell.textLabel.text = YTMACELocalized(@"Turned off because YouTube Music didn't open. Tap to turn back on.");
        cell.textLabel.textColor = UIColor.systemOrangeColor;
        cell.textLabel.lineBreakMode = NSLineBreakByWordWrapping;
        cell.textLabel.numberOfLines = 0;
        return cell;
    }
    if (indexPath.section == YTMACEExperimentSectionChanged && indexPath.row == (NSInteger)self.changed.count) {
        cell.textLabel.text = YTMACELocalized(@"Reset All");
        cell.textLabel.font = [UIFont systemFontOfSize:17.0];
        cell.textLabel.textColor = UIColor.systemRedColor;
        return cell;
    }
    NSDictionary *flag = indexPath.section == YTMACEExperimentSectionChanged
        ? self.changed[(NSUInteger)indexPath.row] : self.shown[(NSUInteger)indexPath.row];
    NSString *key = flag[@"key"];
    NSNumber *override = YTMACEExperimentOverrides()[key];
    BOOL locked = [flag[@"locked"] boolValue];
    cell.textLabel.text = flag[@"name"];

    NSMutableArray *details = [NSMutableArray array];
    if ([flag[@"source"] length]) [details addObject:flag[@"source"]];
    if ([flag[@"missing"] boolValue]) {
        [details addObject:YTMACELocalized(@"Not in this YouTube Music version")];
    } else if (locked) {
        [details addObject:YTMACELocalized(@"Used by YTMACE")];
    } else {
        NSNumber *youtube = [self youtubeValueFor:key];
        if (youtube != nil) {
            [details addObject:[NSString stringWithFormat:@"%@: %@", YTMACELocalized(@"YouTube Music"), [self onOff:youtube]]];
        }
    }
    cell.detailTextLabel.text = [details componentsJoinedByString:@" · "];

    UILabel *value = [UILabel new];
    value.font = [UIFont systemFontOfSize:15.0];
    if (locked) {
        value.text = YTMACELocalized(@"Locked");
        value.textColor = UIColor.tertiaryLabelColor;
        cell.textLabel.textColor = UIColor.secondaryLabelColor;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (override != nil) {
        value.text = [self onOff:override];
        value.textColor = YTMACEAccentColor();
    } else {
        value.text = YTMACELocalized(@"Default");
        value.textColor = UIColor.secondaryLabelColor;
    }
    [value sizeToFit];
    cell.accessoryView = value;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    if (indexPath.section == YTMACEExperimentSectionStatus) {
        YTMACEResumeExperiments();
        [self reload];
        YTMACEShowRestartNotice(self);
        return;
    }
    if (indexPath.section == YTMACEExperimentSectionChanged && indexPath.row == (NSInteger)self.changed.count) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:YTMACELocalized(@"Reset All")
                             message:YTMACELocalized(@"All flags go back to YouTube Music's values after a restart.")
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:YTMACELocalized(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        __weak __typeof__(self) weakSelf = self;
        [alert addAction:[UIAlertAction actionWithTitle:YTMACELocalized(@"Reset All") style:UIAlertActionStyleDestructive
                                                handler:^(__unused UIAlertAction *action) {
            YTMACEResetExperimentOverrides();
            YTMACEResumeExperiments();
            [weakSelf reload];
            if (weakSelf) YTMACEShowRestartNotice(weakSelf);
        }]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    NSDictionary *flag = indexPath.section == YTMACEExperimentSectionChanged
        ? self.changed[(NSUInteger)indexPath.row] : self.shown[(NSUInteger)indexPath.row];
    if ([flag[@"locked"] boolValue]) {
        YTMACEShowNotice(YTMACELocalized(@"YTMACE uses this flag, so it can't be changed here."));
        return;
    }
    NSString *key = flag[@"key"];
    NSNumber *override = YTMACEExperimentOverrides()[key];
    NSNumber *youtube = [self youtubeValueFor:key];
    NSString *defaultTitle = youtube != nil
        ? [NSString stringWithFormat:@"%@ (%@)", YTMACELocalized(@"Default"), [self onOff:youtube]]
        : YTMACELocalized(@"Default");
    NSUInteger selected = override == nil ? 0 : (override.boolValue ? 1 : 2);
    __weak __typeof__(self) weakSelf = self;
    YTMACEPresentSelectionMenu(self, cell ?: self.view, flag[@"name"],
        @[defaultTitle, YTMACELocalized(@"On"), YTMACELocalized(@"Off")], selected, ^(NSUInteger index) {
            if (index == selected) return;
            YTMACESetExperimentOverride(key, index == 0 ? nil : @(index == 1));
            [weakSelf reload];
            if (weakSelf) YTMACEShowRestartNotice(weakSelf);
        });
}

@end
