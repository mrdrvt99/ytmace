#import "YTMACESettingsPages.h"
#import "../UI/OverlayButtonHost.h"
#import "../Features/Downloads/DownloadLog.h"
#import "YTMACESettingsSearch.h"
#import "../Features/Downloads/SABRDownloader.h"
#import "YTMACERootOptionsController.h"
#import "YTMACETabEditorController.h"
#import "YTMACEExperimentsController.h"
#import "YTMACEAppIconController.h"
#import "YTMACEActionBarLayoutView.h"
#import "YTMACEButtonLayoutView.h"
#import "../Runtime/Preferences.h"
#import "../YTMACE.h"
#import "DuoKit.h"
#import "../Runtime/Localization.h"
#import "../UI/Assets.h"
#import "../UI/Notice.h"
#import "../Features/Downloads/YTMACEBackupManager.h"
#import "../Features/Downloads/YTMACEMediaImporter.h"
#import "../Features/SponsorBlock/SponsorPreferences.h"

#import <objc/runtime.h>
#import <objc/message.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <math.h>

typedef UIViewController * _Nonnull (^YTMACEControllerBuilder)(void);
typedef void (^YTMACEAction)(UIViewController *controller);

static const void *YTMACEItemAssociation = &YTMACEItemAssociation;
static const void *YTMACEValueLabelAssociation = &YTMACEValueLabelAssociation;

static NSArray<NSString *> *YTMACELocalizedList(NSArray<NSString *> *titles) {
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:titles.count];
    for (NSString *title in titles) {
        [out addObject:YTMACELocalized(title)];
    }
    return out;
}

static NSDictionary *YTMACEToggle(NSString *title,
                                   NSString *key,
                                   NSString *asset,
                                   NSString *symbol) {
    return @{
        @"type": @"toggle",
        @"title": YTMACELocalized(title),
        @"en": title,
        @"key": key,
        @"asset": asset ?: @"",
        @"symbol": symbol ?: @""
    };
}

static NSDictionary *YTMACEWithFooter(NSDictionary *item, NSString *footer) {
    NSMutableDictionary *copy = [item mutableCopy];
    copy[@"footer"] = YTMACELocalized(footer);
    return copy;
}

static NSDictionary *YTMACEInput(NSString *title, NSString *subtitle, NSString *key, NSString *placeholder) {
    return @{
        @"type": @"input",
        @"title": YTMACELocalized(title),
        @"en": title,
        @"subtitle": YTMACELocalized(subtitle ?: @""),
        @"key": key,
        @"placeholder": YTMACELocalized(placeholder ?: @""),
        @"asset": @"",
        @"symbol": @""
    };
}

static NSDictionary *YTMACEToggleDetail(NSString *title,
                                         NSString *subtitle,
                                         NSString *key) {
    return @{
        @"type": @"toggle",
        @"title": YTMACELocalized(title),
        @"en": title,
        @"subtitle": YTMACELocalized(subtitle ?: @""),
        @"key": key,
        @"asset": @"",
        @"symbol": @""
    };
}

static NSDictionary *YTMACEPickerDetail(NSString *title,
                                        NSString *subtitle,
                                        NSString *key,
                                        NSArray<NSString *> *titles,
                                        NSArray *values,
                                        NSUInteger defaultIndex) {
    return @{
        @"type": @"picker",
        @"title": YTMACELocalized(title),
        @"en": title,
        @"subtitle": YTMACELocalized(subtitle ?: @""),
        @"key": key,
        @"titles": YTMACELocalizedList(titles),
        @"values": values,
        @"default": @(defaultIndex),
        @"asset": @"",
        @"symbol": @""
    };
}

static NSDictionary *YTMACEPicker(NSString *title,
                                   NSString *key,
                                   NSArray<NSString *> *titles,
                                   NSArray *values,
                                   NSUInteger defaultIndex,
                                   NSString *asset,
                                   NSString *symbol) {
    return @{
        @"type": @"picker",
        @"title": YTMACELocalized(title),
        @"en": title,
        @"key": key,
        @"titles": YTMACELocalizedList(titles),
        @"values": values,
        @"default": @(defaultIndex),
        @"asset": asset ?: @"",
        @"symbol": symbol ?: @""
    };
}

static NSString *YTMACEStepperText(NSDictionary *item, double value) {
    NSString *number = [NSString stringWithFormat:@"%.0f", value];
    if ([item[@"unit"] isEqualToString:@"count"]) {
        return [NSString stringWithFormat:@"%@: %@",
                item[@"title"] ?: YTMACELocalized(@"Limit"), number];
    }
    return [NSString stringWithFormat:YTMACELocalized(@"Seconds: %@"), number];
}

static NSDictionary *YTMACEStepper(NSString *title,
                                    NSString *key,
                                    double minimum,
                                    double maximum,
                                    double step,
                                    double fallback) {
    return @{
        @"type": @"stepper",
        @"title": YTMACELocalized(title),
        @"en": title,
        @"key": key,
        @"minimum": @(minimum),
        @"maximum": @(maximum),
        @"step": @(step),
        @"fallback": @(fallback)
    };
}

static NSDictionary *YTMACECountStepper(NSString *title,
                                        NSString *key,
                                        double minimum,
                                        double maximum,
                                        double step,
                                        double fallback) {
    NSMutableDictionary *row =
        [YTMACEStepper(title, key, minimum, maximum, step, fallback) mutableCopy];
    row[@"unit"] = @"count";
    return row;
}

static NSDictionary *YTMACESegmentedStacked(NSString *title,
                                            NSString *key,
                                            NSArray<NSString *> *titles,
                                            NSArray *values,
                                            NSUInteger defaultIndex) {
    return @{
        @"type": @"segmented",
        @"stacked": @YES,
        @"title": YTMACELocalized(title),
        @"en": title,
        @"key": key,
        @"titles": YTMACELocalizedList(titles),
        @"values": values,
        @"default": @(defaultIndex)
    };
}

static NSDictionary *YTMACESlider(NSString *title,
                                   NSString *key,
                                   double minimum,
                                   double maximum,
                                   double step,
                                   double fallback) {
    return @{
        @"type": @"slider",
        @"title": YTMACELocalized(title),
        @"en": title,
        @"key": key,
        @"minimum": @(minimum),
        @"maximum": @(maximum),
        @"step": @(step),
        @"fallback": @(fallback)
    };
}

static const void *YTMACEStepTargetAssociation = &YTMACEStepTargetAssociation;

static NSDictionary *YTMACEStackedSlider(NSString *title,
                                         NSString *key,
                                         double minimum,
                                         double maximum,
                                         double step,
                                         double fallback,
                                         NSString *unit) {
    NSMutableDictionary *row =
        [YTMACESlider(title, key, minimum, maximum, step, fallback) mutableCopy];
    row[@"unit"] = unit ?: @"";
    row[@"stacked"] = @YES;
    return row;
}

static NSDictionary *YTMACEPercentSlider(NSString *title,
                                         NSString *key,
                                         double minimum,
                                         double maximum,
                                         double step,
                                         double fallback) {
    NSMutableDictionary *item =
        [YTMACESlider(title, key, minimum, maximum, step, fallback) mutableCopy];
    item[@"unit"] = @"percent";
    item[@"stacked"] = @YES;
    return item;
}

static UIButton *YTMACEStepControl(BOOL increment,
                                   UISlider *slider,
                                   id target,
                                   SEL action) {
    UIImageSymbolConfiguration *glyph =
        [UIImageSymbolConfiguration configurationWithPointSize:14.0
                                                        weight:UIImageSymbolWeightSemibold];
    UIButton *control = [UIButton buttonWithType:UIButtonTypeSystem];
    control.tag = increment ? 1 : -1;
    control.tintColor = YTMACEAccentColor();
    [control setImage:[UIImage systemImageNamed:increment ? @"plus" : @"minus"
                              withConfiguration:glyph]
             forState:UIControlStateNormal];
    [control.widthAnchor constraintEqualToConstant:30.0].active = YES;
    objc_setAssociatedObject(control, YTMACEStepTargetAssociation, slider,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [control addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return control;
}

static NSString *YTMACETrimmedNumber(double value) {
    NSString *text = [NSString stringWithFormat:@"%.2f", value];
    while ([text containsString:@"."] && [text hasSuffix:@"0"]) {
        text = [text substringToIndex:text.length - 1];
    }
    if ([text hasSuffix:@"."]) text = [text substringToIndex:text.length - 1];
    return text;
}

static NSString *YTMACESliderValueText(NSDictionary *item, double value) {
    NSString *unit = item[@"unit"];
    if ([unit isEqualToString:@"percent"]) {
        return [NSString stringWithFormat:@"%.0f%%", value];
    }
    if ([unit isEqualToString:@"speed"]) {
        return [YTMACETrimmedNumber(value) stringByAppendingString:@"x"];
    }
    return [NSString stringWithFormat:YTMACELocalized(@"%@ seconds"),
            [NSString stringWithFormat:@"%.0f", value]];
}

static NSDictionary *YTMACEColor(NSString *title,
                                 NSString *key,
                                 NSString *fallback) {
    return @{
        @"type": @"color",
        @"title": YTMACELocalized(title),
        @"en": title,
        @"key": key,
        @"fallback": fallback
    };
}

static NSDictionary *YTMACEColorDetail(NSString *title, NSString *subtitle, NSString *key, NSString *fallback) {
    NSMutableDictionary *item = [YTMACEColor(title, key, fallback) mutableCopy];
    item[@"subtitle"] = YTMACELocalized(subtitle ?: @"");
    return item;
}

static NSString *YTMACEHexFromColor(UIColor *color) {
    CGFloat red = 0.0, green = 0.0, blue = 0.0, alpha = 0.0;
    if (![color getRed:&red green:&green blue:&blue alpha:&alpha]) return @"#00D400";
    return [NSString stringWithFormat:@"#%02X%02X%02X",
            (int)lround(red * 255.0), (int)lround(green * 255.0),
            (int)lround(blue * 255.0)];
}

static UIColor *YTMACEColorFromHex(NSString *hex) {
    NSString *value = [[hex ?: @"" stringByReplacingOccurrencesOfString:@"#"
                                                                withString:@""] uppercaseString];
    if (value.length != 6) return UIColor.systemGreenColor;
    unsigned int rgb = 0;
    [[NSScanner scannerWithString:value] scanHexInt:&rgb];
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0
                           alpha:1.0];
}

static NSDictionary *YTMACEActionDetail(NSString *title,
                                         NSString *subtitle,
                                         YTMACEAction action) {
    return @{
        @"type": @"action",
        @"title": YTMACELocalized(title),
        @"en": title,
        @"subtitle": YTMACELocalized(subtitle ?: @""),
        @"asset": @"",
        @"symbol": @"",
        @"action": [action copy]
    };
}

typedef NSString *_Nonnull (^YTMACEInfoProvider)(void);

// A read-only row: title with a value under it that's worked out each time
// the page shows.
static NSDictionary *YTMACEInfo(NSString *title, YTMACEInfoProvider provider) {
    return @{
        @"type": @"info",
        @"title": YTMACELocalized(title),
        @"en": title,
        @"subtitle": @" ",
        @"asset": @"",
        @"symbol": @"",
        @"provider": [provider copy]
    };
}

static NSString *const YTMACELastBackupDateKey = @"YTMACE.Backup.LastDate";
static NSString *const YTMACELastBackupSizeKey = @"YTMACE.Backup.LastSize";

static UIColor *YTMACESettingsBackground(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return YTMACEInterfaceBackgroundColor(traits);
    }];
}

static UIColor *YTMACESettingsCellBackground(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return YTMACEInterfaceBackgroundColor(traits);
    }];
}

BOOL YTMACEPreferenceNeedsRestart(NSString *key) {
    return [@[
        YTMACEOLEDKey,
        @"YTMACE.Preference.Music.Theme",
        @"YTMACE.Preference.Music.PiP",
        @"YTMACE.Preference.Navigation.PremiumLogo",
        @"YTMACE.Preference.Navigation.LogoHidden",
        @"YTMACE.Preference.App.LayoutIdiom",
        @"YTMACE.Preference.App.RTLDisabled",
        @"YTMACE.Preference.App.ProMotion",
        @"YTMACE.Preference.Playback.LegacyQualityMenu",
        @"YTMACE.Preference.Navigation.StatusBarHidden",
        @"YTMACE.Preference.Tabs.Glass",
        @"YTMACE.Preference.Tabs.GlassMode",
        @"YTMACE.Preference.Glass.TopBar",
        @"YTMACE.Preference.Glass.Menus",
        @"YTMACE.Preference.Glass.Notices",
        @"YTMACE.Preference.Glass.Player",
        @"YTMACE.Preference.Tabs.Startup",
        @"YTMACE.Preference.Playback.CaptionsAlwaysOn",
        @"YTMACE.Preference.Playback.CaptionsMode",
        @"YTMACE.Preference.Feed.HomeTabsHidden",
        @"YTMACE.Preference.Shorts.LiveHidden",
        @"YTMACE.Preference.Shorts.PostsHidden",
        @"YTMACE.Preference.Language",
        @"YTMACE.Preference.Navigation.NotificationsHidden"
    ] containsObject:key];
}

void YTMACEShowRestartNotice(UIViewController *controller) {
    UIView *host = controller.navigationController.view ?: controller.view;
    UIView *old = [host viewWithTag:0x594B524E];
    [old removeFromSuperview];
    UIView *notice = [UIView new];
    notice.tag = 0x594B524E;
    notice.backgroundColor = [UIColor colorWithWhite:0.72 alpha:0.96];
    notice.layer.cornerRadius = 8.0;
    notice.layer.masksToBounds = YES;
    notice.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *label = [UILabel new];
    label.text = YTMACELocalized(@"Your changes take effect once YouTube Music restarts.");
    label.textColor = UIColor.labelColor;
    label.font = [UIFont systemFontOfSize:13.0];
    label.numberOfLines = 2;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [notice addSubview:label];
    if (YTMACEApplyGlassBackground(notice, NO)) notice.layer.cornerRadius = 16.0;
    [host addSubview:notice];
    UILayoutGuide *safe = host.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [notice.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:8.0],
        [notice.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-8.0],
        [notice.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8.0],
        [notice.heightAnchor constraintEqualToConstant:48.0],
        [label.leadingAnchor constraintEqualToAnchor:notice.leadingAnchor constant:14.0],
        [label.trailingAnchor constraintEqualToAnchor:notice.trailingAnchor constant:-14.0],
        [label.centerYAnchor constraintEqualToAnchor:notice.centerYAnchor]
    ]];
    notice.alpha = 0.0;
    [UIView animateWithDuration:0.2 animations:^{ notice.alpha = 1.0; }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:0.2 animations:^{ notice.alpha = 0.0; }
                         completion:^(__unused BOOL finished) { [notice removeFromSuperview]; }];
    });
}

static void YTMACEStorePickerValue(NSString *key, id value,
                                   __unused NSUInteger index) {
    YTMACESetPreferenceObject(key, value);
}

static UIImage *YTMACEBlankChoiceIcon(void) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(24.0, 24.0), NO, 0.0);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

void YTMACEPresentSelectionMenu(UIViewController *presenter,
                                UIView *sourceView,
                                NSString *title,
                                NSArray<NSString *> *titles,
                                NSUInteger selectedIndex,
                                YTMACEChoiceHandler handler) {
    (void)title;
    (void)sourceView;
    if (titles.count == 0) {
        return;
    }
    selectedIndex = MIN(selectedIndex, titles.count - 1);
    Class actionClass = NSClassFromString(@"YTActionSheetAction");
    SEL makeAction = NSSelectorFromString(@"actionWithTitle:iconImage:style:handler:");
    id sheet = [actionClass respondsToSelector:makeAction] ? YTMACEMakeSheet(nil, nil) : nil;
    if (sheet != nil) {
        UIImage *check = [[UIImage systemImageNamed:@"checkmark"]
            imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        UIImage *blank = YTMACEBlankChoiceIcon();
        [titles enumerateObjectsUsingBlock:^(NSString *choice, NSUInteger index, BOOL *stop) {
            (void)stop;
            dispatch_block_t selection = ^{
                if (handler != nil) {
                    handler(index);
                }
            };
            id action = ((id (*)(id, SEL, id, id, NSInteger, id))objc_msgSend)(
                actionClass, makeAction, choice,
                index == selectedIndex ? check : blank, 0, selection);
            SEL addAction = NSSelectorFromString(@"addAction:");
            if ([sheet respondsToSelector:addAction]) {
                ((void (*)(id, SEL, id))objc_msgSend)(sheet, addAction, action);
            }
        }];
        YTMACEShowSheet(sheet, presenter);
        return;
    }
    YTMACEShowNotice(YTMACELocalized(@"YouTube menu unavailable"));
}

void YTMACEPresentChoiceMenu(UIViewController *presenter,
                             UIView *sourceView,
                             NSString *title,
                             NSArray<NSString *> *titles,
                             NSArray *values,
                             NSString *key,
                             NSUInteger defaultIndex,
                             YTMACEChoiceHandler handler) {
    id selected = YTMACEPreferenceObject(key);
    NSUInteger selectedIndex = [values indexOfObject:selected];
    if (selectedIndex == NSNotFound) {
        selectedIndex = MIN(defaultIndex, values.count - 1);
    }
    YTMACEPresentSelectionMenu(presenter, sourceView, title, titles, selectedIndex,
        ^(NSUInteger index) {
            YTMACEStorePickerValue(key, values[index], index);
            if (([key isEqualToString:@"YTMACE.Preference.Gestures.BrightnessSide"] ||
                 [key isEqualToString:@"YTMACE.Preference.Gestures.VolumeSide"]) && index < 2) {
                NSString *otherKey = [key isEqualToString:@"YTMACE.Preference.Gestures.BrightnessSide"]
                    ? @"YTMACE.Preference.Gestures.VolumeSide" : @"YTMACE.Preference.Gestures.BrightnessSide";
                id otherValue = YTMACEPreferenceObject(otherKey);
                NSInteger otherSide = otherValue == nil
                    ? ([otherKey isEqualToString:@"YTMACE.Preference.Gestures.BrightnessSide"] ? 1 : 0)
                    : [otherValue integerValue];
                if (otherSide == [values[index] integerValue] || otherSide == 3) {
                    YTMACEStorePickerValue(otherKey, @([values[index] integerValue] == 0),
                                           [values[index] integerValue] == 0 ? 1 : 0);
                }
            }
            if ([key isEqualToString:@"YTMACE.Preference.Gestures.VolumeSide"] &&
                [values[index] integerValue] == 3) {
                YTMACEStorePickerValue(@"YTMACE.Preference.Gestures.BrightnessSide", @2, 2);
            }
            if (handler != nil) handler(index);
        });
}

NSString *YTMACEPickerSummary(NSString *key,
                              NSArray<NSString *> *titles,
                              NSArray *values,
                              NSUInteger defaultIndex) {
    if ([key isEqualToString:YTMACEAppIconKey]) return YTMACECurrentAppIconTitle();
    id selected = YTMACEPreferenceObject(key);
    NSUInteger index = [values indexOfObject:selected];
    if (index == NSNotFound || index >= titles.count) {
        index = MIN(defaultIndex, titles.count - 1);
    }
    return titles.count == 0 ? @"" : titles[index];
}

@interface YTMACEPickerController : UITableViewController
- (instancetype)initWithTitle:(NSString *)title
                           key:(NSString *)key
                        titles:(NSArray<NSString *> *)titles
                        values:(NSArray *)values
                  defaultIndex:(NSUInteger)defaultIndex;
@end

@implementation YTMACEPickerController {
    NSString *_preferenceKey;
    NSArray<NSString *> *_titles;
    NSArray *_values;
    NSUInteger _defaultIndex;
}

- (instancetype)initWithTitle:(NSString *)title
                           key:(NSString *)key
                        titles:(NSArray<NSString *> *)titles
                        values:(NSArray *)values
                  defaultIndex:(NSUInteger)defaultIndex {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self != nil) {
        self.title = title;
        _preferenceKey = [key copy];
        _titles = [titles copy];
        _values = [values copy];
        _defaultIndex = defaultIndex;
    }
    return self;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (YTMACEOwnsNavigationController(self.navigationController)) {
        [self.navigationController setNavigationBarHidden:NO animated:NO];
    }
    YTMACEApplyAppearance(self);
    self.tableView.backgroundColor = YTMACESettingsBackground();
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    (void)section;
    return (NSInteger)_titles.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"YTMACEPickerCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:identifier];
    }
    id selected = YTMACEPreferenceObject(_preferenceKey);
    NSUInteger selectedIndex = [_values indexOfObject:selected];
    if (selectedIndex == NSNotFound) {
        selectedIndex = MIN(_defaultIndex, _values.count - 1);
    }
    cell.textLabel.text = _titles[(NSUInteger)indexPath.row];
    cell.textLabel.font = [UIFont systemFontOfSize:17.0];
    cell.textLabel.textColor = UIColor.labelColor;
    cell.backgroundColor = YTMACESettingsCellBackground();
    cell.accessoryType = (NSUInteger)indexPath.row == selectedIndex
        ? UITableViewCellAccessoryCheckmark
        : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    id value = _values[(NSUInteger)indexPath.row];
    YTMACEStorePickerValue(_preferenceKey, value, (NSUInteger)indexPath.row);
    [tableView reloadData];
    if (YTMACEPreferenceNeedsRestart(_preferenceKey)) YTMACEShowRestartNotice(self);
}

@end

// Quick Setup's More Options switch, which adds its second set of rows.
static NSString * const YTMACESetupMoreKey = @"YTMACE.Preference.Setup.MoreOptions";
static NSDictionary *YTMACESetupDefinition(void);

static const void *YTMACEClearPageKey = &YTMACEClearPageKey;

void YTMACESetSettingsPageClear(UIViewController *controller) {
    objc_setAssociatedObject(controller, YTMACEClearPageKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL YTMACESettingsPageIsClear(UIViewController *controller) {
    return [objc_getAssociatedObject(controller, YTMACEClearPageKey) boolValue];
}

@interface YTMACEOptionsController : UITableViewController
    <UIDocumentPickerDelegate, UIColorPickerViewControllerDelegate>
- (instancetype)initWithTitle:(NSString *)title
                      sections:(NSArray<NSArray<NSDictionary *> *> *)sections
                sectionTitles:(NSArray<NSString *> *)sectionTitles;
- (void)replaceSections:(NSArray<NSArray<NSDictionary *> *> *)sections
          sectionTitles:(NSArray<NSString *> *)sectionTitles;
// A paragraph shown above the first row.
@property(nonatomic, copy) NSString *intro;
@end

@implementation YTMACEOptionsController {
    NSArray<NSArray<NSDictionary *> *> *_sections;
    NSArray<NSString *> *_sectionTitles;
    NSInteger _pickerMode;
    NSString *_importCategory;
    NSString *_colorKey;
    NSIndexPath *_colorPath;
    UIView *_backupOverlay;
    UILabel *_backupOverlayLabel;
    NSURL *_pendingBackupURL;
    BOOL _backupRunning;
    BOOL _restoreRunning;
    YTMACEButtonLayoutView *_layoutView;
    YTMACEActionBarLayoutView *_actionLayoutView;
    UIView *_introView;
    UILabel *_introLabel;
}

- (instancetype)initWithTitle:(NSString *)title
                      sections:(NSArray<NSArray<NSDictionary *> *> *)sections
                sectionTitles:(NSArray<NSString *> *)sectionTitles {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self != nil) {
        self.title = title;
        _sections = [sections copy];
        _sectionTitles = [sectionTitles copy];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.cellLayoutMarginsFollowReadableWidth = NO;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = 50.0;
    if (@available(iOS 15.0, *)) {
        self.tableView.sectionHeaderTopPadding = 0.0;
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (YTMACEOwnsNavigationController(self.navigationController)) {
        [self.navigationController setNavigationBarHidden:NO animated:NO];
    }
    YTMACEApplyAppearance(self);
    self.tableView.backgroundColor = YTMACESettingsPageIsClear(self) ?
        UIColor.clearColor : YTMACESettingsBackground();
    [self.tableView reloadData];
}

// Quick Setup on first launch sits over the welcome glow.
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell
    forRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    (void)indexPath;
    if (YTMACESettingsPageIsClear(self)) cell.backgroundColor = UIColor.clearColor;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutIntro];
}

// A table header keeps the height it was given, so it's measured again
// whenever the width changes.
- (void)layoutIntro {
    if (self.intro.length == 0) return;
    const CGFloat width = CGRectGetWidth(self.tableView.bounds);
    if (width <= 0.0) return;
    if (_introView == nil) {
        _introLabel = [UILabel new];
        _introLabel.text = self.intro;
        _introLabel.font = [UIFont systemFontOfSize:15.0];
        _introLabel.textColor = UIColor.secondaryLabelColor;
        _introLabel.numberOfLines = 0;
        _introView = [UIView new];
        [_introView addSubview:_introLabel];
    }
    const UIEdgeInsets margins = self.tableView.layoutMargins;
    const CGFloat textWidth = MAX(0.0, width - margins.left - margins.right);
    const CGFloat textHeight = ceil([_introLabel sizeThatFits:
        CGSizeMake(textWidth, CGFLOAT_MAX)].height);
    _introLabel.frame = CGRectMake(margins.left, 12.0, textWidth, textHeight);
    const CGRect frame = CGRectMake(0.0, 0.0, width, textHeight + 16.0);
    if (self.tableView.tableHeaderView == _introView &&
        CGRectEqualToRect(_introView.frame, frame)) return;
    _introView.frame = frame;
    self.tableView.tableHeaderView = _introView;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    (void)tableView;
    return (NSInteger)_sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    return (NSInteger)_sections[(NSUInteger)section].count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    (void)tableView;
    if ((NSUInteger)section >= _sectionTitles.count) {
        return nil;
    }
    NSString *title = _sectionTitles[(NSUInteger)section];
    return title.length == 0 ? nil : title;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    (void)tableView;
    id footer = _sections[(NSUInteger)section].lastObject[@"footer"];
    return [footer isKindOfClass:NSString.class] ? footer : nil;
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    id footer = _sections[(NSUInteger)section].lastObject[@"footer"];
    return [footer isKindOfClass:NSString.class] ? UITableViewAutomaticDimension : tableView.sectionFooterHeight;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    (void)tableView;
    NSString *title = (NSUInteger)section < _sectionTitles.count
        ? _sectionTitles[(NSUInteger)section]
        : @"";
    return title.length == 0 ? 18.0 : 38.0;
}

- (YTMACEButtonLayoutView *)layoutView {
    if (_layoutView != nil) return _layoutView;
    _layoutView = [YTMACEButtonLayoutView new];
    __weak YTMACEOptionsController *weakSelf = self;
    _layoutView.changeHandler = ^{
        YTMACEOptionsController *strongSelf = weakSelf;
        if (strongSelf == nil) return;
        // the hidden tray can grow a line, and the button toggles follow along
        UITableView *table = strongSelf.tableView;
        NSMutableArray *paths = [NSMutableArray array];
        for (NSIndexPath *path in table.indexPathsForVisibleRows) {
            if (![strongSelf->_sections[(NSUInteger)path.section][(NSUInteger)path.row][@"type"] isEqualToString:@"layout"]) {
                [paths addObject:path];
            }
        }
        [UIView performWithoutAnimation:^{
            [table reloadRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
        }];
        [table beginUpdates];
        [table endUpdates];
    };
    _layoutView.heightHandler = ^{
        UITableView *table = weakSelf.tableView;
        [table beginUpdates];
        [table endUpdates];
    };
    return _layoutView;
}

- (YTMACEActionBarLayoutView *)actionLayoutView {
    if (_actionLayoutView != nil) return _actionLayoutView;
    _actionLayoutView = [YTMACEActionBarLayoutView new];
    __weak YTMACEOptionsController *weakSelf = self;
    // the Remove toggles below follow along
    _actionLayoutView.changeHandler = ^{
        YTMACEOptionsController *strongSelf = weakSelf;
        if (strongSelf == nil) return;
        UITableView *table = strongSelf.tableView;
        NSMutableArray *paths = [NSMutableArray array];
        for (NSIndexPath *path in table.indexPathsForVisibleRows) {
            if (![strongSelf->_sections[(NSUInteger)path.section][(NSUInteger)path.row][@"type"] isEqualToString:@"actionlayout"]) {
                [paths addObject:path];
            }
        }
        [UIView performWithoutAnimation:^{
            [table reloadRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
        }];
        [table beginUpdates];
        [table endUpdates];
    };
    _actionLayoutView.heightHandler = ^{
        UITableView *table = weakSelf.tableView;
        [UIView performWithoutAnimation:^{
            [table beginUpdates];
            [table endUpdates];
        }];
    };
    return _actionLayoutView;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *item = _sections[(NSUInteger)indexPath.section][(NSUInteger)indexPath.row];
    NSString *type = item[@"type"];
    if ([type isEqualToString:@"layout"]) {
        return [[self layoutView] heightForWidth:CGRectGetWidth(tableView.bounds)];
    }
    if ([type isEqualToString:@"actionlayout"]) {
        return [[self actionLayoutView] heightForWidth:CGRectGetWidth(tableView.bounds)];
    }
    if ([type isEqualToString:@"text"]) {
        return 92.0;
    }
    if ([type isEqualToString:@"slider"]) {
        return [item[@"stacked"] boolValue] ? 78.0 : 58.0;
    }
    if ([type isEqualToString:@"segmented"] && [item[@"stacked"] boolValue]) {
        return 74.0;
    }
    return [item[@"subtitle"] length] == 0 ? 40.0 : 56.0;
}

- (void)tableView:(UITableView *)tableView
willDisplayHeaderView:(UIView *)view
        forSection:(NSInteger)section {
    (void)tableView;
    (void)section;
    if ([view isKindOfClass:UITableViewHeaderFooterView.class]) {
        UITableViewHeaderFooterView *header = (UITableViewHeaderFooterView *)view;
        header.textLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightRegular];
        header.textLabel.textColor = UIColor.secondaryLabelColor;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *item = _sections[(NSUInteger)indexPath.section][(NSUInteger)indexPath.row];
    NSString *type = item[@"type"];
    if ([type isEqualToString:@"layout"]) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"YTMACELayout"];
        if (cell == nil) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"YTMACELayout"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
        cell.backgroundColor = YTMACESettingsCellBackground();
        YTMACEButtonLayoutView *view = [self layoutView];
        view.frame = cell.contentView.bounds;
        view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [cell.contentView addSubview:view];
        return cell;
    }
    if ([type isEqualToString:@"actionlayout"]) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"YTMACEActionLayout"];
        if (cell == nil) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"YTMACEActionLayout"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
        cell.backgroundColor = YTMACESettingsCellBackground();
        YTMACEActionBarLayoutView *view = [self actionLayoutView];
        view.frame = cell.contentView.bounds;
        view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [cell.contentView addSubview:view];
        return cell;
    }
    UITableViewCellStyle style;
    if ([type isEqualToString:@"picker"]) {
        style = [item[@"subtitle"] length] == 0
            ? UITableViewCellStyleValue1
            : UITableViewCellStyleSubtitle;
    } else {
        style = [item[@"subtitle"] length] == 0
            ? UITableViewCellStyleDefault
            : UITableViewCellStyleSubtitle;
    }
    NSString *identifier = [NSString stringWithFormat:@"YTMACEOption-%ld", (long)style];
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:style reuseIdentifier:identifier];
    }

    [[cell.contentView viewWithTag:8801] removeFromSuperview];
    [[cell.contentView viewWithTag:8802] removeFromSuperview];
    [[cell.contentView viewWithTag:4271] removeFromSuperview];

    cell.textLabel.text = item[@"title"];
    cell.detailTextLabel.text = item[@"subtitle"];
    cell.textLabel.font = [UIFont systemFontOfSize:17.0];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
    cell.textLabel.numberOfLines = 1;
    cell.detailTextLabel.numberOfLines = 2;
    cell.textLabel.textColor = UIColor.labelColor;
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.backgroundColor = YTMACESettingsCellBackground();
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = nil;
    cell.imageView.image = nil;

    if ([type isEqualToString:@"toggle"]) {
        UISwitch *toggle = [UISwitch new];
        toggle.transform = CGAffineTransformMakeScale(0.95, 0.95);
        toggle.onTintColor = YTMACEAccentColor();
        id stored = YTMACEPreferenceObject(item[@"key"]);
        toggle.on = [stored respondsToSelector:@selector(boolValue)] && [stored boolValue];
        objc_setAssociatedObject(toggle,
                                 YTMACEItemAssociation,
                                 item,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [toggle addTarget:self
                   action:@selector(toggleChanged:)
         forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([type isEqualToString:@"segmented"]) {
        UISegmentedControl *control = [[UISegmentedControl alloc] initWithItems:item[@"titles"]];
        id selected = YTMACEPreferenceObject(item[@"key"]);
        NSUInteger selectedIndex = [item[@"values"] indexOfObject:selected];
        control.selectedSegmentIndex = selectedIndex == NSNotFound
            ? [item[@"default"] unsignedIntegerValue]
            : selectedIndex;
        objc_setAssociatedObject(control,
                                 YTMACEItemAssociation,
                                 item,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [control addTarget:self
                    action:@selector(segmentChanged:)
          forControlEvents:UIControlEventValueChanged];
        if ([item[@"stacked"] boolValue]) {
            UILabel *caption = [UILabel new];
            caption.tag = 8802;
            caption.text = item[@"title"];
            caption.font = [UIFont systemFontOfSize:16.0];
            caption.textColor = UIColor.labelColor;
            caption.translatesAutoresizingMaskIntoConstraints = NO;
            [cell.contentView addSubview:caption];
            control.tag = 8801;
            control.translatesAutoresizingMaskIntoConstraints = NO;
            [cell.contentView addSubview:control];
            UILayoutGuide *guide = cell.contentView.layoutMarginsGuide;
            [NSLayoutConstraint activateConstraints:@[
                [caption.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor],
                [caption.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor],
                [caption.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor
                                                  constant:8.0],
                [control.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor],
                [control.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor],
                [control.topAnchor constraintEqualToAnchor:caption.bottomAnchor
                                                  constant:8.0],
                [control.heightAnchor constraintEqualToConstant:30.0]
            ]];
            cell.textLabel.text = nil;
            cell.accessoryView = nil;
        } else {
            CGFloat width = MAX(128.0, [item[@"titles"] count] * 68.0);
            control.frame = CGRectMake(0.0, 0.0, width, 30.0);
            cell.accessoryView = control;
        }
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([type isEqualToString:@"stepper"]) {
        double stored = [YTMACEPreferenceObject(item[@"key"]) doubleValue];
        double value = stored > 0.0 ? stored : [item[@"fallback"] doubleValue];
        cell.textLabel.text = YTMACEStepperText(item, value);
        UIStepper *stepper = [UIStepper new];
        stepper.tintColor = YTMACEAccentColor();
        stepper.minimumValue = [item[@"minimum"] doubleValue];
        stepper.maximumValue = [item[@"maximum"] doubleValue];
        stepper.stepValue = [item[@"step"] doubleValue];
        stepper.value = value;
        objc_setAssociatedObject(stepper,
                                 YTMACEItemAssociation,
                                 item,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(stepper,
                                 YTMACEValueLabelAssociation,
                                 cell,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [stepper addTarget:self
                    action:@selector(stepperChanged:)
          forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = stepper;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([type isEqualToString:@"slider"] && [item[@"stacked"] boolValue]) {
        double stored = [YTMACEPreferenceObject(item[@"key"]) doubleValue];
        double value = stored > 0.0 ? stored : [item[@"fallback"] doubleValue];

        UILabel *caption = [UILabel new];
        caption.text = item[@"title"];
        caption.font = [UIFont systemFontOfSize:16.0];
        caption.textColor = UIColor.labelColor;

        UILabel *readout = [UILabel new];
        readout.font = [UIFont monospacedDigitSystemFontOfSize:15.0
                                                        weight:UIFontWeightSemibold];
        readout.textColor = YTMACEAccentColor();
        readout.textAlignment = NSTextAlignmentRight;
        readout.text = YTMACESliderValueText(item, value);
        [readout setContentCompressionResistancePriority:UILayoutPriorityRequired
                                                 forAxis:UILayoutConstraintAxisHorizontal];

        UISlider *slider = [UISlider new];
        slider.minimumTrackTintColor = YTMACEAccentColor();
        slider.minimumValue = [item[@"minimum"] floatValue];
        slider.maximumValue = [item[@"maximum"] floatValue];
        slider.value = (float)value;
        objc_setAssociatedObject(slider, YTMACEItemAssociation, item,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(slider, YTMACEValueLabelAssociation, readout,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [slider addTarget:self
                   action:@selector(sliderChanged:)
         forControlEvents:UIControlEventValueChanged];

        UIStackView *heading = [[UIStackView alloc] initWithArrangedSubviews:@[caption, readout]];
        heading.axis = UILayoutConstraintAxisHorizontal;
        heading.spacing = 8.0;

        UIStackView *track = [[UIStackView alloc] initWithArrangedSubviews:@[
            YTMACEStepControl(NO, slider, self, @selector(sliderStepped:)),
            slider,
            YTMACEStepControl(YES, slider, self, @selector(sliderStepped:))
        ]];
        track.axis = UILayoutConstraintAxisHorizontal;
        track.alignment = UIStackViewAlignmentCenter;
        track.spacing = 10.0;

        UIStackView *container = [[UIStackView alloc] initWithArrangedSubviews:@[heading, track]];
        container.tag = 4271;
        container.axis = UILayoutConstraintAxisVertical;
        container.spacing = 6.0;
        container.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:container];

        UILayoutGuide *guide = cell.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [container.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor],
            [container.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor],
            [container.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor
                                                constant:8.0],
            [container.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor
                                                   constant:-8.0]
        ]];
        cell.textLabel.text = nil;
        cell.accessoryView = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([type isEqualToString:@"slider"]) {
        double stored = [YTMACEPreferenceObject(item[@"key"]) doubleValue];
        double value = stored > 0.0 ? stored : [item[@"fallback"] doubleValue];
        UIView *accessory = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, 158.0, 46.0)];
        UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(0.0, 0.0, 158.0, 30.0)];
        slider.minimumTrackTintColor = YTMACEAccentColor();
        slider.minimumValue = [item[@"minimum"] floatValue];
        slider.maximumValue = [item[@"maximum"] floatValue];
        slider.value = (float)value;
        UILabel *valueLabel = [[UILabel alloc] initWithFrame:CGRectMake(0.0, 28.0, 158.0, 14.0)];
        valueLabel.font = [UIFont systemFontOfSize:10.0];
        valueLabel.textColor = UIColor.tertiaryLabelColor;
        valueLabel.textAlignment = NSTextAlignmentRight;
        valueLabel.text = YTMACESliderValueText(item, value);
        objc_setAssociatedObject(slider, YTMACEItemAssociation, item, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(slider, YTMACEValueLabelAssociation, valueLabel, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
        [accessory addSubview:slider];
        [accessory addSubview:valueLabel];
        cell.accessoryView = accessory;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([type isEqualToString:@"picker"]) {
        NSString *summary = YTMACEPickerSummary(
            item[@"key"],
            item[@"titles"],
            item[@"values"],
            [item[@"default"] unsignedIntegerValue]
        );
        if ([item[@"subtitle"] length] == 0) {
            cell.detailTextLabel.text = summary;
            cell.detailTextLabel.textColor = YTMACEAccentColor();
        } else {
            UILabel *value = [UILabel new];
            value.text = summary;
            value.font = [UIFont systemFontOfSize:15.0];
            value.textColor = YTMACEAccentColor();
            value.textAlignment = NSTextAlignmentRight;
            [value sizeToFit];
            cell.accessoryView = value;
        }
        cell.accessoryType = UITableViewCellAccessoryNone;
    } else if ([type isEqualToString:@"input"]) {
        id stored = YTMACEPreferenceObject(item[@"key"]);
        UILabel *value = [UILabel new];
        value.text = [stored isKindOfClass:NSString.class] && [stored length] != 0 ? stored : item[@"placeholder"];
        value.font = [UIFont systemFontOfSize:15.0];
        value.textColor = YTMACEAccentColor();
        value.textAlignment = NSTextAlignmentRight;
        [value sizeToFit];
        if (CGRectGetWidth(value.frame) > 160.0) value.frame = CGRectMake(0.0, 0.0, 160.0, CGRectGetHeight(value.frame));
        value.lineBreakMode = NSLineBreakByTruncatingTail;
        cell.accessoryView = value;
        cell.accessoryType = UITableViewCellAccessoryNone;
    } else if ([type isEqualToString:@"color"]) {
        NSString *stored = YTMACEPreferenceObject(item[@"key"]);
        UIColor *color = YTMACEColorFromHex(
            [stored isKindOfClass:NSString.class] ? stored : item[@"fallback"]);
        UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, 28.0, 28.0)];
        dot.backgroundColor = color;
        dot.layer.cornerRadius = 14.0;
        dot.layer.borderWidth = 2.0;
        dot.layer.borderColor = UIColor.secondaryLabelColor.CGColor;
        cell.accessoryView = dot;
    } else if ([type isEqualToString:@"info"]) {
        YTMACEInfoProvider provider = item[@"provider"];
        cell.detailTextLabel.text = provider != nil ? provider() : @"";
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([type isEqualToString:@"text"]) {
        cell.textLabel.font = [UIFont systemFontOfSize:10.0];
        cell.textLabel.textColor = UIColor.secondaryLabelColor;
        cell.textLabel.numberOfLines = 0;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        // Action rows can show a live subtitle, read again on every reload.
        YTMACEInfoProvider provider = item[@"provider"];
        if (provider != nil) cell.detailTextLabel.text = provider();
    }
    return cell;
}

- (void)segmentChanged:(UISegmentedControl *)sender {
    NSDictionary *item = objc_getAssociatedObject(sender, YTMACEItemAssociation);
    NSArray *values = item[@"values"];
    if ((NSUInteger)sender.selectedSegmentIndex < values.count) {
        YTMACESetPreferenceObject(item[@"key"], values[(NSUInteger)sender.selectedSegmentIndex]);
        if (YTMACEPreferenceNeedsRestart(item[@"key"])) {
            YTMACEShowRestartNotice(self);
        }
    }
}

- (void)toggleChanged:(UISwitch *)sender {
    NSDictionary *item = objc_getAssociatedObject(sender, YTMACEItemAssociation);
    NSString *key = item[@"key"];
    YTMACESetPreference(key, sender.isOn);
    if ([key isEqualToString:YTMACEOLEDKey]) {
        YTMACEApplyAppearance(self);
        self.tableView.backgroundColor = YTMACESettingsBackground();
        [self.tableView reloadData];
    }
    if ([key isEqualToString:YTMACESetupMoreKey]) {
        [self reloadSetupSections];
    }
    if (YTMACEPreferenceNeedsRestart(key)) {
        YTMACEShowRestartNotice(self);
    }
}

// More Options only adds or removes sections at the end, so the rows above
// stay put and the switch finishes its animation.
- (void)reloadSetupSections {
    NSDictionary *definition = YTMACESetupDefinition();
    const NSUInteger before = _sections.count;
    _sections = [definition[@"sections"] copy];
    _sectionTitles = [YTMACELocalizedList(definition[@"headers"]) copy];
    const NSUInteger after = _sections.count;
    if (after > before) {
        [self.tableView insertSections:[NSIndexSet indexSetWithIndexesInRange:
                                           NSMakeRange(before, after - before)]
                      withRowAnimation:UITableViewRowAnimationFade];
    } else if (after < before) {
        [self.tableView deleteSections:[NSIndexSet indexSetWithIndexesInRange:
                                           NSMakeRange(after, before - after)]
                      withRowAnimation:UITableViewRowAnimationFade];
    }
    // On first launch the page is a sheet sized to its rows: measure them again.
    UISheetPresentationController *sheet = self.navigationController.sheetPresentationController;
    if (sheet == nil) return;
    [self.tableView layoutIfNeeded];
    [sheet animateChanges:^{
        if (@available(iOS 16.0, *)) {
            [sheet invalidateDetents];
            sheet.selectedDetentIdentifier = @"ytmace.setup";
        } else {
            sheet.selectedDetentIdentifier = after > before ?
                UISheetPresentationControllerDetentIdentifierLarge :
                UISheetPresentationControllerDetentIdentifierMedium;
        }
    }];
}

- (void)stepperChanged:(UIStepper *)sender {
    NSDictionary *item = objc_getAssociatedObject(sender, YTMACEItemAssociation);
    UITableViewCell *cell = objc_getAssociatedObject(sender, YTMACEValueLabelAssociation);
    YTMACESetPreferenceObject(item[@"key"], @(sender.value));
    cell.textLabel.text = YTMACEStepperText(item, sender.value);
}

- (void)sliderStepped:(UIButton *)sender {
    UISlider *slider = objc_getAssociatedObject(sender, YTMACEStepTargetAssociation);
    NSDictionary *item = objc_getAssociatedObject(slider, YTMACEItemAssociation);
    if (slider == nil || item == nil) return;
    const double step = MAX(0.01, [item[@"step"] doubleValue]);
    const double lower = [item[@"minimum"] doubleValue];
    const double upper = [item[@"maximum"] doubleValue];
    double shifted = slider.value + step * (double)sender.tag;
    shifted = MIN(upper, MAX(lower, shifted));
    slider.value = (float)shifted;
    [self sliderChanged:slider];
}

- (void)sliderChanged:(UISlider *)sender {
    NSDictionary *item = objc_getAssociatedObject(sender, YTMACEItemAssociation);
    UILabel *label = objc_getAssociatedObject(sender, YTMACEValueLabelAssociation);
    double step = MAX(0.01, [item[@"step"] doubleValue]);
    double value = round(round(sender.value / step) * step * 100.0) / 100.0;
    YTMACESetPreferenceObject(item[@"key"], @(value));
    label.text = YTMACESliderValueText(item, value);
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *item = _sections[(NSUInteger)indexPath.section][(NSUInteger)indexPath.row];
    NSString *type = item[@"type"];
    UIViewController *controller = nil;
    if ([type isEqualToString:@"controller"]) {
        YTMACEControllerBuilder builder = item[@"builder"];
        controller = builder();
    } else if ([type isEqualToString:@"picker"] && [item[@"key"] isEqualToString:YTMACEAppIconKey]) {
        YTMACEPresentAppIconMenu(self, ^{
            [self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
        });
    } else if ([type isEqualToString:@"picker"]) {
        UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
        YTMACEPresentChoiceMenu(self, cell, item[@"title"], item[@"titles"],
            item[@"values"], item[@"key"],
            [item[@"default"] unsignedIntegerValue], ^(__unused NSUInteger index) {
                NSString *key = item[@"key"];
                if ([key isEqualToString:@"YTMACE.Preference.Gestures.BrightnessSide"] ||
                    [key isEqualToString:@"YTMACE.Preference.Gestures.VolumeSide"]) {
                    [self.tableView reloadData];
                } else {
                    [self.tableView reloadRowsAtIndexPaths:@[indexPath]
                                          withRowAnimation:UITableViewRowAnimationNone];
                }
                if (YTMACEPreferenceNeedsRestart(item[@"key"])) {
                    YTMACEShowRestartNotice(self);
                }
            });
    } else if ([type isEqualToString:@"action"]) {
        YTMACEAction action = item[@"action"];
        action(self);
    } else if ([type isEqualToString:@"input"]) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:item[@"title"]
                                                                       message:item[@"subtitle"]
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
            id stored = YTMACEPreferenceObject(item[@"key"]);
            field.text = [stored isKindOfClass:NSString.class] ? stored : @"";
            field.placeholder = item[@"placeholder"];
            field.autocorrectionType = UITextAutocorrectionTypeNo;
            field.clearButtonMode = UITextFieldViewModeWhileEditing;
        }];
        [alert addAction:[UIAlertAction actionWithTitle:YTMACELocalized(@"Cancel")
                                                  style:UIAlertActionStyleCancel handler:nil]];
        __weak UIAlertController *weakAlert = alert;
        [alert addAction:[UIAlertAction actionWithTitle:YTMACELocalized(@"Save") style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *action) {
            NSString *text = [weakAlert.textFields.firstObject.text
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            YTMACESetPreferenceObject(item[@"key"], text ?: @"");
            [self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    } else if ([type isEqualToString:@"color"]) {
        NSString *stored = YTMACEPreferenceObject(item[@"key"]);
        UIColorPickerViewController *picker = [UIColorPickerViewController new];
        picker.title = item[@"title"];
        picker.supportsAlpha = NO;
        picker.selectedColor = YTMACEColorFromHex(
            [stored isKindOfClass:NSString.class] ? stored : item[@"fallback"]);
        picker.delegate = self;
        _colorKey = [item[@"key"] copy];
        _colorPath = indexPath;
        [self presentViewController:picker animated:YES completion:nil];
    }
    if (controller != nil) {
        [self.navigationController pushViewController:controller animated:YES];
    }
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    (void)controller;
    if (_pickerMode == 3) {
        if (_pendingBackupURL != nil) {
            NSNumber *size = nil;
            [_pendingBackupURL getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
            NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
            [defaults setObject:NSDate.date forKey:YTMACELastBackupDateKey];
            [defaults setObject:size ?: @0 forKey:YTMACELastBackupSizeKey];
            [NSFileManager.defaultManager removeItemAtURL:_pendingBackupURL error:nil];
            [self.tableView reloadData];
        }
        _pendingBackupURL = nil;
        _pickerMode = 0;
        return;
    }
    if (urls.count == 0) return;
    NSMutableArray<NSURL *> *scoped = [NSMutableArray array];
    for (NSURL *URL in urls) {
        if ([URL startAccessingSecurityScopedResource]) [scoped addObject:URL];
    }
    if (_pickerMode == 1) {
        _restoreRunning = YES;
        [self setBackupProgressVisible:YES message:YTMACELocalized(@"Restoring Backup...")];
        [YTMACEBackupManager restoreBackupFromURL:urls.firstObject
            completion:^(NSError *error) {
                for (NSURL *URL in scoped) [URL stopAccessingSecurityScopedResource];
                self->_restoreRunning = NO;
                [self setBackupProgressVisible:NO message:nil];
                [self showResult:error == nil ? YTMACELocalized(@"Backup Restored") : YTMACELocalized(@"Restore Failed")
                          message:error.localizedDescription];
            }];
        _pickerMode = 0;
        return;
    }
    NSString *category = _importCategory ?: YTMACELocalized(@"Video");
    [YTMACEMediaImporter importURLs:urls category:category
        completion:^(NSUInteger count, NSError *error) {
            for (NSURL *URL in scoped) [URL stopAccessingSecurityScopedResource];
            NSString *shown = YTMACELocalized(category);
            NSString *message = error.localizedDescription ?: (count == 1
                ? [NSString stringWithFormat:YTMACELocalized(@"1 item added to %@."), shown]
                : [NSString stringWithFormat:YTMACELocalized(@"%lu items added to %@."), (unsigned long)count, shown]);
            [self showResult:error == nil ? YTMACELocalized(@"Import Complete") : YTMACELocalized(@"Import Failed")
                      message:message];
        }];
}

- (void)colorPickerViewController:(UIColorPickerViewController *)viewController
                   didSelectColor:(UIColor *)color
                     continuously:(BOOL)continuously {
    (void)continuously;
    if (_colorKey.length == 0 || color == nil) return;
    YTMACESetPreferenceObject(_colorKey, YTMACEHexFromColor(color));
    if (_colorPath != nil) {
        [self.tableView reloadRowsAtIndexPaths:@[_colorPath]
                              withRowAnimation:UITableViewRowAnimationNone];
    }
}

- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)viewController {
    if (_colorKey.length != 0) {
        YTMACESetPreferenceObject(_colorKey, YTMACEHexFromColor(viewController.selectedColor));
        if (_colorPath != nil) {
            [self.tableView reloadRowsAtIndexPaths:@[_colorPath]
                                  withRowAnimation:UITableViewRowAnimationNone];
        }
    }
    _colorKey = nil;
    _colorPath = nil;
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    (void)controller;
    NSInteger mode = _pickerMode;
    _pickerMode = 0;
    if (mode == 3) {
        if (_pendingBackupURL != nil) {
            [NSFileManager.defaultManager removeItemAtURL:_pendingBackupURL error:nil];
        }
        _pendingBackupURL = nil;
        NSString *message = YTMACELocalized(@"The backup was not saved to the Files app.");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
                if (!YTMACEShowYouTubeDialog(YTMACELocalized(@"Backup Not Saved"), message)) {
                    YTMACEShowNotice(YTMACELocalized(@"Warning: Backup was not saved to Files app."));
                }
            });
    }
}

- (void)setBackupProgressVisible:(BOOL)visible message:(NSString *)message {
    if (!visible) {
        UIView *overlay = _backupOverlay;
        _backupOverlay = nil;
        _backupOverlayLabel = nil;
        [UIView animateWithDuration:0.18 animations:^{
            overlay.alpha = 0.0;
        } completion:^(__unused BOOL finished) {
            [overlay removeFromSuperview];
        }];
        return;
    }
    if (_backupOverlay != nil) {
        _backupOverlayLabel.text = message.length == 0 ? YTMACELocalized(@"Please Wait...") : message;
        return;
    }
    UIView *host = self.navigationController.view ?: self.view;
    UIView *overlay = [UIView new];
    overlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.18];
    overlay.translatesAutoresizingMaskIntoConstraints = NO;
    overlay.alpha = 0.0;

    UIView *card = [UIView new];
    card.backgroundColor = YTMACEInterfaceSurfaceColor(self.traitCollection);
    card.layer.cornerRadius = 12.0;
    card.layer.masksToBounds = YES;
    card.translatesAutoresizingMaskIntoConstraints = NO;

    UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc]
        initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    spinner.color = UIColor.labelColor;
    spinner.translatesAutoresizingMaskIntoConstraints = NO;
    [spinner startAnimating];

    UILabel *label = [UILabel new];
    label.text = message.length == 0 ? YTMACELocalized(@"Please Wait...") : message;
    label.textColor = UIColor.labelColor;
    label.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    label.textAlignment = NSTextAlignmentCenter;
    label.translatesAutoresizingMaskIntoConstraints = NO;

    [card addSubview:spinner];
    [card addSubview:label];
    [overlay addSubview:card];
    [host addSubview:overlay];
    [NSLayoutConstraint activateConstraints:@[
        [overlay.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],
        [overlay.trailingAnchor constraintEqualToAnchor:host.trailingAnchor],
        [overlay.topAnchor constraintEqualToAnchor:host.topAnchor],
        [overlay.bottomAnchor constraintEqualToAnchor:host.bottomAnchor],
        [card.centerXAnchor constraintEqualToAnchor:overlay.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:overlay.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:190.0],
        [card.heightAnchor constraintEqualToConstant:94.0],
        [spinner.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [spinner.topAnchor constraintEqualToAnchor:card.topAnchor constant:17.0],
        [label.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12.0],
        [label.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12.0],
        [label.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-17.0]
    ]];
    _backupOverlay = overlay;
    _backupOverlayLabel = label;
    [UIView animateWithDuration:0.18 animations:^{ overlay.alpha = 1.0; }];
}

- (void)performBackupIncludingDownloads:(BOOL)includeDownloads {
    if (_backupRunning) return;
    _backupRunning = YES;
    [self setBackupProgressVisible:YES message:YTMACELocalized(@"Preparing Backup...")];
    __weak YTMACEOptionsController *weakSelf = self;
    [YTMACEBackupManager createBackupIncludingDownloads:includeDownloads completion:^(NSURL *URL, NSError *error) {
        YTMACEOptionsController *controller = weakSelf;
        if (controller == nil) return;
        controller->_backupRunning = NO;
        [controller setBackupProgressVisible:NO message:nil];
        if (URL == nil || error != nil) {
            NSString *message = error.localizedDescription ?: YTMACELocalized(@"The backup could not be created.");
            if (!YTMACEShowYouTubeDialog(YTMACELocalized(@"Backup Failed"), message)) {
                [controller showResult:YTMACELocalized(@"Backup Failed") message:message];
            }
            return;
        }
        UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
            initForExportingURLs:@[URL] asCopy:YES];
        controller->_pickerMode = 3;
        controller->_pendingBackupURL = URL;
        picker.delegate = controller;
        [controller presentViewController:picker animated:YES completion:nil];
    }];
}

- (void)beginBackup {
    if (_backupRunning) return;
    __weak YTMACEOptionsController *weakSelf = self;
    YTMACEPresentChoiceMenu(self, self.view, YTMACELocalized(@"Create Backup"),
        @[YTMACELocalized(@"Everything"), YTMACELocalized(@"Settings Only")],
        @[@"Everything", @"Settings"],
        @"YTMACEBackupType", 0, ^(NSUInteger index) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf performBackupIncludingDownloads:index == 0];
            });
        });
}

- (void)beginRestore {
    if (_restoreRunning) return;
    _pickerMode = 1;
    UTType *zip = [UTType typeWithFilenameExtension:@"zip"] ?: UTTypeData;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[zip] asCopy:YES];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)beginImportForCategory:(NSString *)category {
    _pickerMode = 2;
    _importCategory = [category copy];
    NSMutableArray<UTType *> *types = [NSMutableArray arrayWithObjects:
        UTTypeMovie, UTTypeAudio, UTTypeImage, nil];
    UTType *srt = [UTType typeWithFilenameExtension:@"srt"];
    UTType *vtt = [UTType typeWithFilenameExtension:@"vtt"];
    if (srt != nil) [types addObject:srt];
    if (vtt != nil) [types addObject:vtt];
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:types asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = YES;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)chooseImportCategory {
    // YouTube Music: songs first, and no Shorts.
    BOOL music = [NSBundle.mainBundle.bundleIdentifier containsString:@"youtubemusic"];
    NSArray *categories = music ? @[@"Audio", @"Video"] : @[@"Video", @"Audio", @"Shorts"];
    NSMutableArray *titles = [NSMutableArray array];
    for (NSString *category in categories) [titles addObject:YTMACELocalized(category)];
    YTMACEPresentChoiceMenu(self, self.view, YTMACELocalized(@"Import Media"), titles, categories,
        music ? @"YTMACEImportMediaTypeMusic" : @"YTMACEImportMediaType", 0, ^(NSUInteger index) {
            [self beginImportForCategory:categories[index]];
        });
}

- (void)showResult:(NSString *)title message:(NSString *)message {
    NSString *notice = message.length != 0
        ? [NSString stringWithFormat:@"%@\n%@", title, message] : title;
    YTMACEShowNotice(notice);
}

- (void)replaceSections:(NSArray<NSArray<NSDictionary *> *> *)sections
          sectionTitles:(NSArray<NSString *> *)sectionTitles {
    _sections = [sections copy];
    _sectionTitles = [sectionTitles copy];
    [self.tableView reloadData];
}

@end

UIViewController *YTMACEMakeSettingsResultsController(
        NSArray<NSArray<NSDictionary *> *> *sections,
        NSArray<NSString *> *sectionTitles) {
    return [[YTMACEOptionsController alloc] initWithTitle:@""
                                                 sections:sections
                                            sectionTitles:sectionTitles];
}

void YTMACEUpdateSettingsResultsController(UIViewController *controller,
        NSArray<NSArray<NSDictionary *> *> *sections,
        NSArray<NSString *> *sectionTitles) {
    if (![controller isKindOfClass:YTMACEOptionsController.class]) return;
    [(YTMACEOptionsController *)controller replaceSections:sections
                                            sectionTitles:sectionTitles];
}

static YTMACEOptionsController *YTMACEPage(NSString *title,
                                           NSArray *sections,
                                           NSArray *sectionTitles) {
    return [[YTMACEOptionsController alloc] initWithTitle:YTMACELocalized(title)
                                                 sections:sections
                                           sectionTitles:YTMACELocalizedList(sectionTitles)];
}

static NSArray<NSString *> *YTMACEQualityTitles(void) {
    return @[YTMACELocalized(@"Auto"), @"2160p60", @"2160p", @"1440p60", @"1440p", @"1080p60",
             @"1080p", @"720p60", @"720p", @"480p", @"360p", @"240p", @"144p"];
}

static NSArray *YTMACEQualityValues(void) {
    return @[@0, @1, @2, @3, @4, @5, @6, @7, @8, @9, @10, @11, @12];
}

static NSArray *YTMACEFilterDeviceRows(NSArray *sections) {
    NSMutableSet<NSString *> *hiddenKeys = [NSMutableSet set];
    if (!DUOIsDuo()) {
        [hiddenKeys addObjectsFromArray:@[
            @"YTMACE.Preference.Tabs.DuoNativeBar",
            @"YTMACE.Preference.Music.DuoLayout",
            @"YTMACE.Preference.Player.DuoDeskSplit",
            @"YTMACE.Preference.Player.DuoStatusBarHidden",
            @"YTMACE.Preference.Player.AutoFullscreenDuoOpenOnly",
            @"YTMACE.Preference.Player.FullscreenOnUnfold",
            @"YTMACE.Preference.Player.DuoAvoidCameraHole"
        ]];
    }
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) {
        [hiddenKeys addObject:YTMACEFullscreenOrientationKey];
        [hiddenKeys addObject:@"YTMACE.Preference.Player.NotchSafeVideo"];
    }
    if (hiddenKeys.count == 0) return sections;
    NSMutableArray *filtered = [NSMutableArray arrayWithCapacity:sections.count];
    for (id section in sections) {
        if (![section isKindOfClass:NSArray.class]) {
            [filtered addObject:section];
            continue;
        }
        NSMutableArray *rows = [NSMutableArray array];
        for (id row in (NSArray *)section) {
            if ([row isKindOfClass:NSDictionary.class] &&
                [hiddenKeys containsObject:((NSDictionary *)row)[@"key"] ?: @""]) {
                continue;
            }
            [rows addObject:row];
        }
        [filtered addObject:rows];
    }
    return filtered;
}

static NSDictionary *YTMACEPageDefinition(NSString *pageID,
                                          NSString *title,
                                          NSArray *sections,
                                          NSArray *headers) {
    sections = YTMACEFilterDeviceRows(sections);
    return @{
        @"id": pageID,
        @"title": title,
        @"sections": sections,
        @"headers": headers
    };
}

static YTMACEOptionsController *YTMACEPageFromDefinition(NSDictionary *definition) {
    return YTMACEPage(definition[@"title"],
                      definition[@"sections"],
                      definition[@"headers"]);
}

void YTMACEStartupDestinations(NSArray<NSString *> * _Nullable * _Nullable outTitles,
                               NSArray<NSString *> * _Nullable * _Nullable outValues) {
    NSArray<NSArray<NSString *> *> *destinations = @[
        @[@"", YTMACELocalized(@"Default"), @""],
        @[@"home", YTMACELocalized(@"Home"), @"YTMACE.Preference.Tabs.Hidden.Home"],
        @[@"explore", YTMACELocalized(@"Explore"), @""],
        @[@"subscriptions", YTMACELocalized(@"Subscriptions"), @"YTMACE.Preference.Tabs.Hidden.Subscriptions"],
        @[@"shorts", YTMACELocalized(@"Shorts"), @"YTMACE.Preference.Tabs.Hidden.Shorts"],
        @[@"library", YTMACELocalized(@"You"), @"YTMACE.Preference.Tabs.Hidden.Library"],
        @[@"ytmace", @"YTMACE", @"YTMACE.Preference.Tabs.Hidden.YTMACETab"],
        @[@"create", YTMACELocalized(@"Create"), @"YTMACE.Preference.Tabs.Hidden.Create"],
        @[@"music", YTMACELocalized(@"Music"), @"YTMACE.Preference.Tabs.Hidden.Music"],
        @[@"live", YTMACELocalized(@"Live"), @"YTMACE.Preference.Tabs.Hidden.Live"],
        @[@"gaming", YTMACELocalized(@"Gaming"), @"YTMACE.Preference.Tabs.Hidden.Gaming"],
        @[@"news", YTMACELocalized(@"News"), @"YTMACE.Preference.Tabs.Hidden.News"],
        @[@"posts", YTMACELocalized(@"Posts"), @"YTMACE.Preference.Tabs.Hidden.Posts"],
        @[@"sports", YTMACELocalized(@"Sports"), @"YTMACE.Preference.Tabs.Hidden.Sports"],
        @[@"learning", YTMACELocalized(@"Learning"), @"YTMACE.Preference.Tabs.Hidden.Learning"],
        @[@"fashion", YTMACELocalized(@"Fashion"), @"YTMACE.Preference.Tabs.Hidden.Fashion"],
        @[@"playlists", YTMACELocalized(@"Playlists"), @"YTMACE.Preference.Tabs.Hidden.Playlists"],
        @[@"history", YTMACELocalized(@"History"), @"YTMACE.Preference.Tabs.Hidden.History"],
        @[@"notifications", YTMACELocalized(@"Notifs"), @"YTMACE.Preference.Tabs.Hidden.Notifs"],
        @[@"watchlater", YTMACELocalized(@"WLater"), @"YTMACE.Preference.Tabs.Hidden.WatchLater"],
        @[@"customplaylist", YTMACELocalized(@"Playlist"), @"YTMACE.Preference.Tabs.Hidden.CustomPlaylist"]
    ];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *selected = [defaults stringForKey:@"YTMACE.Preference.Tabs.Startup"];
    NSArray<NSString *> *known = [defaults arrayForKey:@"YTMACE.Preference.Tabs.Known"];
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    NSMutableArray<NSString *> *values = [NSMutableArray array];
    for (NSArray<NSString *> *entry in destinations) {
        NSString *token = entry[0];
        NSString *hideKey = entry[2];
        BOOL hidden = hideKey.length != 0 && [defaults boolForKey:hideKey];
        NSString *canonical =
            [token isEqualToString:@"library"] ? @"you" : token;
        if (token.length != 0 && known.count != 0 &&
            ![known containsObject:canonical] && ![token isEqualToString:selected]) {
            continue;
        }
        if (hidden && ![token isEqualToString:selected]) continue;
        [titles addObject:entry[1]];
        [values addObject:token];
    }
    if (outTitles != NULL) *outTitles = titles;
    if (outValues != NULL) *outValues = values;
}

UIViewController *YTMACEMakeStartupPickerController(void) {
    NSArray<NSString *> *titles = nil;
    NSArray<NSString *> *values = nil;
    YTMACEStartupDestinations(&titles, &values);
    return [[YTMACEPickerController alloc]
        initWithTitle:YTMACELocalized(@"Startup Page")
                   key:@"YTMACE.Preference.Tabs.Startup"
                titles:titles
                values:values
          defaultIndex:0];
}

UIViewController *YTMACEMakeWiFiQualityController(void) {
    return [[YTMACEPickerController alloc] initWithTitle:YTMACELocalized(@"Wi-Fi Quality")
                                                    key:@"YTMACE.Preference.Playback.WiFiQuality"
                                                 titles:YTMACEQualityTitles()
                                                 values:YTMACEQualityValues()
                                           defaultIndex:0];
}

UIViewController *YTMACEMakeCellularQualityController(void) {
    return [[YTMACEPickerController alloc] initWithTitle:YTMACELocalized(@"Cellular Quality")
                                                    key:@"YTMACE.Preference.Playback.CellularQuality"
                                                 titles:YTMACEQualityTitles()
                                                 values:YTMACEQualityValues()
                                           defaultIndex:0];
}

// Channels whitelisted from the SponsorBlock player menu. Swipe to remove.
@interface YTMACESponsorWhitelistController : UITableViewController
@end

@implementation YTMACESponsorWhitelistController {
    NSMutableArray<NSString *> *_handles;
}

static NSString * const YTMACESponsorWhitelistListKey = @"YTMACE.Preference.SponsorBlock.Whitelist";

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self != nil) self.title = YTMACELocalized(@"Whitelisted Channels");
    return self;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (YTMACEOwnsNavigationController(self.navigationController)) {
        [self.navigationController setNavigationBarHidden:NO animated:NO];
    }
    YTMACEApplyAppearance(self);
    self.tableView.backgroundColor = YTMACESettingsBackground();
    NSArray *stored = [NSUserDefaults.standardUserDefaults arrayForKey:YTMACESponsorWhitelistListKey];
    _handles = [NSMutableArray array];
    for (id handle in stored) {
        if ([handle isKindOfClass:NSString.class]) [_handles addObject:handle];
    }
    [_handles sortUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    (void)section;
    return (NSInteger)MAX(_handles.count, 1);
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    (void)tableView;
    (void)section;
    return _handles.count == 0
        ? YTMACELocalized(@"Whitelist a channel from the shield button in the player.")
        : YTMACELocalized(@"Swipe left to remove a channel.");
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"YTMACEWhitelistCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
    cell.backgroundColor = YTMACESettingsCellBackground();
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.textLabel.font = [UIFont systemFontOfSize:17.0];
    if (_handles.count == 0) {
        cell.textLabel.text = YTMACELocalized(@"No channels");
        cell.textLabel.textColor = UIColor.secondaryLabelColor;
    } else {
        cell.textLabel.text = _handles[(NSUInteger)indexPath.row];
        cell.textLabel.textColor = UIColor.labelColor;
    }
    return cell;
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    (void)indexPath;
    return _handles.count != 0;
}

- (void)tableView:(UITableView *)tableView
    commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
     forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete || _handles.count == 0) return;
    [_handles removeObjectAtIndex:(NSUInteger)indexPath.row];
    [NSUserDefaults.standardUserDefaults setObject:[_handles copy] forKey:YTMACESponsorWhitelistListKey];
    if (_handles.count == 0) {
        [tableView reloadData];
    } else {
        [tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
    }
}

@end

static NSDictionary *YTMACESponsorBlockDefinition(void) {
    NSMutableArray *sections = [NSMutableArray arrayWithObject:@[
        YTMACEToggleDetail(@"SponsorBlock",
                           @"Skip or mark video segments. Set each category below.",
                           YTMACESponsorBlockKey),
        YTMACEToggleDetail(@"Player Button",
                           @"Adds a shield to the player to whitelist channels, vote on segments and submit new ones.",
                           @"YTMACE.Preference.SponsorBlock.OverlayButton"),
        YTMACEPickerDetail(@"Skip Notice", @"Shown after a segment is skipped.",
                     @"YTMACE.Preference.SponsorBlock.NotificationMode",
                     @[@"With Unskip", @"Text Only", @"Off"],
                     @[@0, @1, @2], 0),
        YTMACEToggleDetail(@"Skip Sound", @"Play a sound and vibrate when a segment is skipped.",
                           @"YTMACE.Preference.SponsorBlock.AudioFeedback"),
        YTMACESlider(@"Notice Duration", @"YTMACE.Preference.SponsorBlock.SkipAlertSeconds",
                     1.0, 10.0, 1.0, 4.0),
        YTMACESlider(@"Unskip Duration", @"YTMACE.Preference.SponsorBlock.UnskipAlertSeconds",
                     1.0, 10.0, 1.0, 4.0),
        YTMACESlider(@"Minimum Segment Length", @"YTMACE.Preference.SponsorBlock.MinimumSeconds",
                     0.0, 20.0, 1.0, 0.0),
        YTMACEActionDetail(@"Whitelisted Channels", @"Channels where segments aren't skipped.",
                           ^(UIViewController *controller) {
            [controller.navigationController pushViewController:[YTMACESponsorWhitelistController new]
                                                       animated:YES];
        })
    ]];
    NSMutableArray<NSString *> *titles = [NSMutableArray arrayWithObject:YTMACELocalized(@"MAIN")];


    for (NSDictionary<NSString *, NSString *> *definition in
         YTMACESponsorCategoryDefinitions()) {
        NSString *category = definition[@"id"];
        BOOL highlight = [category isEqualToString:@"poi_highlight"];
        [sections addObject:@[
            highlight
                ? YTMACEPicker(@"Behavior", YTMACESponsorBehaviorKey(category),
                               @[@"Show Marker", @"Disabled"], @[@3, @2], 1, @"", @"")
                : YTMACEPicker(@"Behavior", YTMACESponsorBehaviorKey(category),
                               @[@"Auto-skip", @"Ask", @"Show Marker", @"Disabled"],
                               @[@0, @1, @3, @2],
                               [category isEqualToString:@"sponsor"] ||
                                   [category isEqualToString:@"music_offtopic"] ? 0 : 3,
                               @"", @""),
            YTMACEColor(@"Segment Color", YTMACESponsorColorKey(category),
                        definition[@"color"])
        ]];
        [titles addObject:YTMACELocalized([definition[@"title"] uppercaseString])];
    }
    return YTMACEPageDefinition(@"sponsorblock", @"SponsorBlock", sections, titles);
}

static NSDictionary *YTMACEPlayerDefinition(void) {
    return YTMACEPageDefinition(@"player", @"Player", @[
        @[
            @{@"type": @"layout", @"title": YTMACELocalized(@"Button Layout"), @"en": @"Button Layout", @"subtitle": @""},
            YTMACEToggleDetail(@"PiP Button", @"Add a button that opens the video in picture in picture.", YTMACEPiPKey),
            YTMACEToggleDetail(@"PiP Only With Button", @"PiP never opens on its own when you close a video or leave the app, only with the PiP button.", YTMACEPiPButtonOnlyKey),
            YTMACEToggleDetail(@"iPhone Duo Laptop Layout", @"Half open like a laptop, full-screen video plays above the crease with the controls below.", @"YTMACE.Preference.Player.DuoDeskSplit"),
            YTMACEToggleDetail(@"iPhone Duo Status Bar Over Video", @"Hide the clock and status icons while the watch page's video is under them.", @"YTMACE.Preference.Player.DuoStatusBarHidden"),
            YTMACEToggle(@"Loop Button", YTMACELoopKey, @"", @""),
            YTMACEToggleDetail(@"Quality Button", @"Add a button that opens the quality menu.", @"YTMACE.Preference.Player.QualityButton"),
            YTMACEPicker(@"Quality Button Style", @"YTMACE.Preference.Player.QualityButtonStyle",
                         @[@"Standard", @"Compact"], @[@0, @1], 0, @"", @""),
            YTMACEToggle(@"Sleep Timer Button", YTMACESleepTimerKey, @"", @""),
            YTMACEToggle(@"Speed Button", YTMACESpeedKey, @"", @""),
            YTMACEPickerDetail(@"Speed Button Style",
                @"Speed Menu shows the current speed and opens YouTube's speed menu with speeds up to 5x.",
                @"YTMACE.Preference.Player.SpeedButtonStyle",
                @[@"− / +", @"Speed Menu"], @[@0, @1], 0)
        ],
        @[
            YTMACEPicker(@"Default Playback Speed",
                         @"YTMACE.Preference.Player.StartRate",
                         @[@"Follow YouTube", @"Match last used", @"Custom"],
                         @[@0, @(-1), @(-2)], 0, @"", @""),
            YTMACEStackedSlider(@"Custom speed",
                                @"YTMACE.Preference.Player.CustomRate",
                                0.25, 5.0, 0.05, 1.0, @"speed"),
            YTMACEToggleDetail(@"Custom Hold Speed",
                               @"Change the speed used when you hold to speed up. "
                               @"Restart YouTube after changing.",
                               @"YTMACE.Preference.Player.HoldSpeedEnabled"),
            YTMACEStackedSlider(@"Hold speed",
                                @"YTMACE.Preference.Player.HoldSpeedRate",
                                0.25, 5.0, 0.25, 2.0, @"speed"),
            YTMACEToggleDetail(@"Swipe to Change Speed",
                               @"While holding, swipe up or down to change the speed.",
                               @"YTMACE.Preference.Player.HoldSpeedSwipe")
        ],
        @[
            YTMACEToggleDetail(@"Background Audio",
                               @"Keep playing when you leave the app or lock the screen.",
                               YTMACEBackgroundPlaybackKey),
            YTMACEToggleDetail(@"Disable PiP for Miniplayer",
                               @"Don't open picture in picture when you leave the app from the miniplayer.",
                               @"YTMACE.Preference.Playback.MiniplayerPiPDisabled"),
            YTMACEToggleDetail(@"Stop Autoplay Next",
                               @"Do not roll into the next video when one ends.",
                               @"YTMACE.Preference.Playback.AutoplayDisabled"),
            YTMACEToggleDetail(@"Open Videos Paused",
                               @"Videos load without starting playback.",
                               @"YTMACE.Preference.Playback.OpenPaused"),
            YTMACEToggleDetail(@"Keep Playing",
                               @"Don't stop to ask if you're still watching.",
                               @"YTMACE.Preference.Playback.YouThereDisabled"),
            YTMACEToggleDetail(@"Bypass Premium Device Limit",
                               @"Stop YouTube counting this device toward your plan's stream limit.",
                               @"YTMACE.Preference.Playback.BlockHeartbeat"),
            YTMACEToggleDetail(@"Auto Fullscreen",
                               @"Videos open in fullscreen.",
                               @"YTMACE.Preference.Player.AutoFullscreen"),
            YTMACEToggleDetail(@"Auto Fullscreen Only When Open",
                               @"On the iPhone Duo, keep videos upright while it's closed.",
                               @"YTMACE.Preference.Player.AutoFullscreenDuoOpenOnly"),
            YTMACEToggleDetail(@"Fullscreen When Unfolded",
                               @"On the iPhone Duo, go fullscreen when it's opened.",
                               @"YTMACE.Preference.Player.FullscreenOnUnfold"),
            YTMACEPickerDetail(@"Charging Port in Fullscreen",
                               @"Keep landscape fullscreen on one side.",
                               YTMACEFullscreenOrientationKey,
                               @[@"Off", @"Left", @"Right"],
                               @[@(YTMACEFullscreenOrientationNeither), @(YTMACEFullscreenOrientationLeft),
                                 @(YTMACEFullscreenOrientationRight)], 0),
            YTMACEToggleDetail(@"Avoid Notch Cutoff",
                               @"Don't let the notch or Dynamic Island cover wide videos in fullscreen.",
                               @"YTMACE.Preference.Player.NotchSafeVideo"),
            YTMACEToggleDetail(@"Avoid Camera Hole",
                               @"Move fullscreen video out from under the camera.",
                               @"YTMACE.Preference.Player.DuoAvoidCameraHole"),
            YTMACEToggleDetail(@"Disable Ambient Mode",
                               @"Remove the colored glow around videos.",
                               @"YTMACE.Preference.Player.AmbientDisabled"),
            YTMACEToggleDetail(@"Exit Fullscreen at End",
                               @"Leave fullscreen when a video ends.",
                               @"YTMACE.Preference.Player.ExitFullscreenAtEnd"),
            YTMACEToggleDetail(@"Local Queue",
                               @"Play next and play last without Premium.",
                               @"YTMACE.Preference.Playback.LocalQueue"),
            YTMACEPickerDetail(@"Lock Screen Skip",
                @"Replace next and previous on the lock screen and in Control Center with skip buttons.",
                @"YTMACE.Preference.Playback.RemoteSkip",
                @[@"Off", @"10 seconds", @"15 seconds", @"30 seconds"], @[@0, @10, @15, @30], 0),
            YTMACEToggleDetail(@"Disable Lock Screen Scrubbing",
                               @"Stops the progress bar on the lock screen and in Control Center from seeking.",
                               @"YTMACE.Preference.Playback.NowPlayingScrubDisabled"),
            YTMACEToggle(@"Remove Ads", YTMACENoAdsKey, @"", @""),
            YTMACEPickerDetail(@"Playback Fix",
                @"Try this if videos won't load or keep buffering. Restart YouTube after changing.",
                @"YTMACE.Preference.Playback.FixMode",
                @[@"Off", @"Reload", @"HLS Streams", @"TV Streams"],
                @[@0, @1, @2, @3], (NSUInteger)YTMACEPlaybackFixMode())
        ],
        @[
            YTMACEToggleDetail(@"Keep Controls Visible", @"Player controls never fade out.",
                               @"YTMACE.Preference.Overlay.AlwaysShowControls"),
            YTMACEToggle(@"Keep Play Button Visible", @"YTMACE.Preference.Overlay.AlwaysShowPlayPause", @"", @""),
            YTMACEToggle(@"Keep Progress Bar Visible", @"YTMACE.Preference.Overlay.ProgressAlwaysVisible", @"", @""),
            YTMACEToggleDetail(@"Show End Time", @"Show when the video will end next to its length.",
                               @"YTMACE.Preference.Overlay.EndTimeShown"),
            YTMACEToggleDetail(@"Remove Player Dimming",
                               @"Stop the video from darkening when the controls show.",
                               @"YTMACE.Preference.Overlay.DimmingRemoved"),
            YTMACEToggle(@"Show Status Bar in Fullscreen", @"YTMACE.Preference.Overlay.StatusBarVisible", @"", @""),
            YTMACEPickerDetail(@"Video Zoom",
                @"Stop pinch zoom at fill, or zoom past YouTube's 8x limit.",
                @"YTMACE.Preference.Playback.VideoZoom",
                @[@"Original", @"Cap to Fill", @"Unlimited"],
                @[@0, @1, @2], 0)
        ],
        @[
            YTMACEPickerDetail(@"Previous/Next Skip",
                @"Previous and next skip back and forward in the video instead.",
                @"YTMACE.Preference.Overlay.PreviousNextSeek",
                @[@"Off", @"5 seconds", @"10 seconds", @"15 seconds", @"30 seconds"], @[@0, @5, @10, @15, @30], 0),
            YTMACEToggleDetail(@"Disable Previous/Next", @"Grey out previous and next so they can't be tapped.",
                               @"YTMACE.Preference.Overlay.PreviousNextDisabled"),
            YTMACEToggle(@"Smaller Previous/Next", @"YTMACE.Preference.Overlay.CompactPreviousNext", @"", @""),
            YTMACEToggle(@"Remove Previous/Next", @"YTMACE.Preference.Overlay.PreviousNextHidden", @"", @"")
        ],
        @[
            YTMACEToggle(@"Remove Play Button", @"YTMACE.Preference.Overlay.PlayPauseHidden", @"", @""),
            YTMACEToggle(@"Remove Settings Button", @"YTMACE.Preference.Overlay.MoreButtonHidden", @"", @""),
            YTMACEToggle(@"Remove Captions Button", @"YTMACE.Preference.Overlay.CaptionsButtonHidden", @"", @""),
            YTMACEToggle(@"Remove Cast Button", @"YTMACE.Preference.Overlay.CastHidden", @"", @""),
            YTMACEToggle(@"Remove Autoplay Switch", @"YTMACE.Preference.Overlay.AutoplayHidden", @"", @""),
            YTMACEToggle(@"Remove Info Cards", @"YTMACE.Preference.Overlay.InfoCardsHidden", @"", @""),
            YTMACEToggle(@"Remove Channel Watermark", @"YTMACE.Preference.Overlay.WatermarkHidden", @"", @""),
            YTMACEToggle(@"Remove End Screen", @"YTMACE.Preference.Overlay.EndScreenHidden", @"", @""),
            YTMACEToggleDetail(@"Remove Autoplay Prompt",
                               @"Hides the Suggested video and Suggested music prompts at the end of a video.",
                               @"YTMACE.Preference.Overlay.AutoplayPromptHidden"),
            YTMACEToggle(@"Remove Quick Actions", @"YTMACE.Preference.Overlay.QuickActionsHidden", @"", @""),
            YTMACEToggle(@"Remove Continue Watching", @"YTMACE.Preference.Overlay.ContinueWatchingDisabled", @"", @"")
        ],
        @[
            YTMACEToggleDetail(@"Remove Fullscreen Actions",
                               @"Hide the whole row under the progress bar in fullscreen.",
                               @"YTMACE.Preference.Overlay.FullscreenActionsHidden"),
            YTMACEToggleDetail(@"Remove More Videos",
                               @"Hide the More videos button and the swipe up that opens it.",
                               @"YTMACE.Preference.Overlay.MoreVideosHidden"),
            YTMACEToggle(@"Remove Like", @"YTMACE.Preference.Fullscreen.LikeHidden", @"", @""),
            YTMACEToggle(@"Remove Dislike", @"YTMACE.Preference.Fullscreen.DislikeHidden", @"", @""),
            YTMACEToggle(@"Remove Comments", @"YTMACE.Preference.Fullscreen.CommentsHidden", @"", @""),
            YTMACEToggle(@"Remove Save", @"YTMACE.Preference.Fullscreen.SaveHidden", @"", @""),
            YTMACEToggle(@"Remove Share", @"YTMACE.Preference.Fullscreen.ShareHidden", @"", @""),
            YTMACEToggle(@"Remove Ask Button", @"YTMACE.Preference.Fullscreen.AskHidden", @"", @""),
            YTMACEToggle(@"Remove ⋯ Button", @"YTMACE.Preference.Fullscreen.OverflowHidden", @"", @"")
        ],
        @[
            YTMACESegmentedStacked(@"Progress bar style", @"YTMACE.Preference.Progress.Style",
                                   @[@"Default", @"Solid color", @"Gradient"], @[@0, @1, @2], 0),
            YTMACEColor(@"Main color", @"YTMACE.Preference.Progress.MainColor", @"#FF0000"),
            YTMACEColorDetail(@"Gradient highlight", @"Used only with Gradient.",
                              @"YTMACE.Preference.Progress.HighlightColor", @"#8E8EFF"),
            YTMACEColorDetail(@"Scrubber color", @"Not used with the Default style.",
                              @"YTMACE.Preference.Progress.ScrubberColor", @"#FF0000")
        ]
    ], @[YTMACELocalized(@"BUTTONS"), YTMACELocalized(@"SPEED"), YTMACELocalized(@"PLAYBACK"),
         YTMACELocalized(@"CONTROLS"), YTMACELocalized(@"PREVIOUS & NEXT"),
         YTMACELocalized(@"HIDE FROM PLAYER"), YTMACELocalized(@"FULLSCREEN BAR"),
         YTMACELocalized(@"PROGRESS BAR")]);
}

static NSDictionary *YTMACEQualityDefinition(void) {
    NSArray *qualities = @[@"Auto", @"2160p60", @"2160p", @"1440p60", @"1440p",
                           @"1080p60", @"1080p", @"720p60", @"720p", @"480p",
                           @"360p", @"240p", @"144p"];
    NSArray *values = @[@0, @1, @2, @3, @4, @5, @6, @7, @8, @9, @10, @11, @12];
    // Off uses the Wi-Fi or Mobile Data quality.
    NSArray *overrideQualities = [@[@"Off"] arrayByAddingObjectsFromArray:qualities];
    NSArray *overrideValues = [@[@(-1)] arrayByAddingObjectsFromArray:values];
    return YTMACEPageDefinition(@"quality", @"Video Quality", @[
        @[
            YTMACEPicker(@"Wi-Fi Quality", @"YTMACE.Preference.Playback.WiFiQuality",
                         qualities, values, 0, @"", @""),
            YTMACEPicker(@"Mobile Data Quality", @"YTMACE.Preference.Playback.CellularQuality",
                         qualities, values, 0, @"", @""),
            YTMACEToggleDetail(@"HD on Mobile Data", @"Remove YouTube's quality limit on mobile data.",
                               @"YTMACE.Preference.Playback.HDOnCellular")
        ],
        @[
            YTMACEPicker(@"AirPlay on Wi-Fi", @"YTMACE.Preference.Playback.AirPlayWiFiQuality",
                         overrideQualities, overrideValues, 0, @"", @""),
            YTMACEPicker(@"AirPlay on Mobile Data", @"YTMACE.Preference.Playback.AirPlayCellularQuality",
                         overrideQualities, overrideValues, 0, @"", @""),
            YTMACEPicker(@"Low Power Mode", @"YTMACE.Preference.Playback.LowPowerQuality",
                         overrideQualities, overrideValues, 0, @"", @""),
            YTMACEToggleDetail(@"Fix AirPlay on Roku", @"Fixes AirPlay stuck loading on Roku.",
                               @"YTMACE.Preference.Playback.AirPlayRokuFix")
        ],
        @[
            YTMACEToggleDetail(@"Classic Quality Menu", @"Show the full resolution list instead of YouTube's simple menu.",
                               @"YTMACE.Preference.Playback.LegacyQualityMenu"),
            YTMACEToggleDetail(@"Hide Premium Quality",
                               @"Removes 1080p Premium from the quality menu.",
                               @"YTMACE.Preference.Playback.PremiumQualityHidden"),
            YTMACEToggleDetail(@"Disable HDR",
                               @"Play videos in standard dynamic range.",
                               @"YTMACE.Preference.Playback.HDRDisabled")
        ]
    ], @[YTMACELocalized(@"DEFAULT QUALITY"), YTMACELocalized(@"AIRPLAY & LOW POWER"), YTMACELocalized(@"QUALITY MENU")]);
}

static NSDictionary *YTMACECaptionsDefinition(void) {
    return YTMACEPageDefinition(@"captions", @"Captions", @[
        @[
            YTMACEPickerDetail(@"Captions",
                @"Default follows YouTube. Restart YouTube after changing.",
                @"YTMACE.Preference.Playback.CaptionsMode",
                @[@"Default", @"Always On", @"Always Off"], @[@0, @1, @2], 0),
            YTMACEPickerDetail(@"Caption Language",
                         @"Turns captions on in this language when a video has them.",
                         @"YTMACE.Preference.Playback.CaptionLanguage",
                         @[@"Default", @"English", @"Spanish", @"Portuguese",
                           @"French", @"German", @"Italian", @"Dutch",
                           @"Polish", @"Turkish", @"Russian", @"Arabic",
                           @"Hindi", @"Indonesian", @"Vietnamese", @"Thai",
                           @"Japanese", @"Korean", @"Chinese"],
                         @[@"", @"en", @"es", @"pt", @"fr", @"de", @"it",
                           @"nl", @"pl", @"tr", @"ru", @"ar", @"hi", @"id",
                           @"vi", @"th", @"ja", @"ko", @"zh"],
                         0),
            YTMACEToggleDetail(@"Captions on AirPlay",
                               @"Show captions on the TV during AirPlay.",
                               @"YTMACE.Preference.Playback.AirPlayCaptions"),
            YTMACEPickerDetail(@"AirPlay Caption Position",
                               @"Where captions sit on the TV. Applies to the next video.",
                               @"YTMACE.Preference.Playback.AirPlayCaptionPosition",
                               @[@"Bottom", @"Raised", @"Top"], @[@0, @1, @2], 0),
            YTMACEToggleDetail(@"Hide Speaker Markers on AirPlay",
                               @"Removes the >> that auto captions put where the speaker changes.",
                               @"YTMACE.Preference.Playback.AirPlayHideSpeakerMarkers")
        ],
        @[
            YTMACEToggleDetail(@"Transcript Button",
                               @"Copy or share a video's captions from the player.",
                               @"YTMACE.Preference.Playback.Transcript")
        ]
    ], @[YTMACELocalized(@"CAPTIONS"), YTMACELocalized(@"TRANSCRIPT")]);
}

static NSDictionary *YTMACEWatchPageDefinition(void) {
    return YTMACEPageDefinition(@"watch", @"Watch Page", @[
        @[
            YTMACEToggle(@"Remove Suggested Videos", @"YTMACE.Preference.Overlay.SuggestedVideosHidden", @"", @""),
            YTMACEToggleDetail(@"Remove Comments", @"Hide the comments box under the video.",
                               @"YTMACE.Preference.Overlay.CommentsHidden"),
            YTMACEToggle(@"Remove Comment Preview", @"YTMACE.Preference.Overlay.CommentPreviewsHidden", @"", @""),
            YTMACEToggle(@"Remove Comment Guidelines", @"YTMACE.Preference.Overlay.CommentGuidelinesHidden", @"", @""),
            YTMACEToggle(@"Remove Comment GIFs", @"YTMACE.Preference.Overlay.CommentGIFsHidden", @"", @""),
            YTMACEToggle(@"Remove Paid Promotion Label", @"YTMACE.Preference.Overlay.PaidPromotionHidden", @"", @""),
            YTMACEToggleDetail(@"Remove Products", @"Hide shopping and product tags in videos, Shorts and feeds.",
                               @"YTMACE.Preference.Overlay.ProductsHidden")
        ],
        @[
            @{@"type": @"actionlayout", @"title": YTMACELocalized(@"Action Bar"), @"en": @"Action Bar", @"subtitle": @""},
            YTMACEToggleDetail(@"Return YouTube Dislike", @"Show dislike counts from returnyoutubedislike.com.",
                               @"YTMACE.Preference.ActionBar.ReturnDislike"),
            YTMACEToggleDetail(@"Submit Votes", @"Send your likes and dislikes to Return YouTube Dislike with an anonymous ID.",
                               @"YTMACE.Preference.ActionBar.ReturnDislikeVotes")
        ]
    ], @[YTMACELocalized(@"UNDER THE VIDEO"), YTMACELocalized(@"ACTION BAR")]);
}

static NSDictionary *YTMACEFeedDefinition(void) {
    return YTMACEPageDefinition(@"feed", @"Home & Feed", @[
        @[
            YTMACEToggleDetail(@"Normal Home Layout",
                               @"Switches the tabbed Home redesign some accounts get back to the normal layout.",
                               @"YTMACE.Preference.Feed.HomeTabsHidden"),
            YTMACEToggleDetail(@"Remove Filter Chips", @"Hide the filter chips at the top of Home and Subscriptions.",
                               @"YTMACE.Preference.Navigation.TopicsHidden"),
            YTMACEToggleDetail(@"Stop Feed Previews", @"Don't play videos in the feed when you scroll or rest a finger on them.",
                               @"YTMACE.Preference.Feed.InlinePlaybackDisabled")
        ],
        @[
            YTMACEToggle(@"Remove Shorts Shelves", @"YTMACE.Preference.Shorts.FeedHidden", @"", @""),
            YTMACEToggleDetail(@"Keep Shorts in Home",
                @"Still show Shorts on the Home feed when shelves are removed.",
                @"YTMACE.Preference.Shorts.HomeKept"),
            YTMACEToggleDetail(@"Keep Shorts in Subscriptions",
                @"Still show Shorts in the Subscriptions feed when shelves are removed.",
                @"YTMACE.Preference.Shorts.SubscriptionsKept"),
            YTMACEToggleDetail(@"Keep Shorts in Search",
                @"Still show Shorts in search results when shelves are removed.",
                @"YTMACE.Preference.Shorts.SearchKept"),
            YTMACEToggleDetail(@"Keep Shorts on Channels",
                @"Still show Shorts on channel pages when shelves are removed.",
                @"YTMACE.Preference.Shorts.ChannelsKept"),
            YTMACEToggleDetail(@"Remove Horizontal Shelves",
                               @"Removes horizontal shelves like Watch again from the feed.",
                               @"YTMACE.Preference.Feed.HorizontalShelvesHidden"),
            YTMACEToggleDetail(@"Remove Community Posts",
                               @"Removes community posts from the feed.",
                               @"YTMACE.Preference.Feed.CommunityPostsHidden"),
            YTMACEToggleDetail(@"Keep Posts on Channels",
                @"Still show posts on channel pages when posts are removed.",
                @"YTMACE.Preference.Feed.ChannelPostsKept"),
            YTMACEToggleDetail(@"Remove AI Summaries",
                               @"Hide the AI summary under videos in Home, search and suggestions.",
                               @"YTMACE.Preference.Feed.AISummariesHidden"),
            YTMACEToggleDetail(@"Remove Live Videos from Home",
                               @"Removes live streams from the Home feed. Subscriptions, search and channels keep them.",
                               @"YTMACE.Preference.Feed.HomeLiveHidden"),
            YTMACEToggleDetail(@"Remove Mixes",
                               @"Removes YouTube Mix playlists from the feed.",
                               @"YTMACE.Preference.Feed.MixesHidden"),
            YTMACEToggleDetail(@"Remove Playables",
                               @"Removes playable games from the feed.",
                               @"YTMACE.Preference.Feed.PlayablesHidden")
        ],
        @[
            YTMACEToggle(@"Remove Play on Different Device", @"YTMACE.Preference.Menu.CastHidden", @"", @""),
            YTMACEToggle(@"Remove Play Next in Queue", @"YTMACE.Preference.Menu.PlayNextHidden", @"", @""),
            YTMACEToggle(@"Remove Play Last in Queue", @"YTMACE.Preference.Menu.PlayLastHidden", @"", @""),
            YTMACEToggle(@"Remove Save to Watch Later", @"YTMACE.Preference.Menu.WatchLaterHidden", @"", @""),
            YTMACEToggle(@"Remove Save to Playlist", @"YTMACE.Preference.Menu.SaveHidden", @"", @""),
            YTMACEToggleDetail(@"Remove Download", @"Also removes YTMACE's download from this menu.",
                               @"YTMACE.Preference.Menu.DownloadHidden"),
            YTMACEToggle(@"Remove Share", @"YTMACE.Preference.Menu.ShareHidden", @"", @""),
            YTMACEToggle(@"Remove Not Interested", @"YTMACE.Preference.Menu.NotInterestedHidden", @"", @""),
            YTMACEToggle(@"Remove Don't Recommend Channel", @"YTMACE.Preference.Menu.DontRecommendHidden", @"", @""),
            YTMACEToggle(@"Remove Report", @"YTMACE.Preference.Menu.ReportHidden", @"", @""),
            YTMACEToggle(@"Remove Listen with YouTube Music", @"YTMACE.Preference.Menu.YouTubeMusicHidden", @"", @"")
        ],
        @[
            YTMACEToggleDetail(@"Hide AI Channels",
                               @"Hides videos from channels on the AiSList blocklist.",
                               @"YTMACE.Preference.Feed.AIChannelsHidden"),
            YTMACEToggleDetail(@"Hide Suspected AI Channels",
                               @"Also hides channels on the AiSList warnlist.",
                               @"YTMACE.Preference.Feed.SuspectedAIChannelsHidden"),
            YTMACEToggleDetail(@"Report AI Channels",
                               @"Adds Report AI Channel to the ⋯ menu of videos.",
                               @"YTMACE.Preference.Feed.AIChannelReporting"),
            YTMACEWithFooter(YTMACEInput(@"Report Name", @"Sent with your reports to AiSList.",
                                         @"YTMACE.Preference.Feed.AIReportName", @"YTMACE"),
                             @"List from aisloplist.com, updates automatically.")
        ]
    ], @[YTMACELocalized(@"HOME"), YTMACELocalized(@"FEED"), YTMACELocalized(@"VIDEO MENU"),
          YTMACELocalized(@"AI CHANNELS")]);
}

static NSDictionary *YTMACEShortsOptionsDefinition(void) {
    return YTMACEPageDefinition(@"shorts", @"Shorts", @[
        @[
            YTMACEToggleDetail(@"Shorts Progress Bar", @"Show a thin progress line at the bottom of Shorts.", @"shortsProgress"),
            YTMACEToggle(@"Auto-Scroll to Next Short", @"autoSkipShorts", @"", @""),
            YTMACEPicker(@"Auto-Scroll Delay", @"YTMACE.Preference.Shorts.AutoScrollDelay",
                         @[@"Off", @"0.5s", @"1s", @"2s", @"3s"],
                         @[@0, @0.5, @1, @2, @3], 0, @"", @""),
            YTMACEToggleDetail(@"Wait While Reading Comments",
                               @"Don't auto-scroll while comments are open.",
                               @"YTMACE.Preference.Shorts.AutoScrollWaitForComments"),
            YTMACEToggleDetail(@"Shorts Dislike Count",
                               @"Show dislikes from returnyoutubedislike.com under Like.",
                               @"YTMACE.Preference.Shorts.DislikeCount"),
            YTMACEToggleDetail(@"Play Shorts Once",
                               @"Pause at the end instead of replaying.",
                               @"YTMACE.Preference.Shorts.LoopDisabled"),
            YTMACEPicker(@"Shorts Speed", @"YTMACE.Preference.Shorts.PlaybackRate",
                         @[@"Same as videos", @"0.5x", @"0.75x", @"1x", @"1.25x",
                           @"1.5x", @"1.75x", @"2x"],
                         @[@0, @0.5, @0.75, @1, @1.25, @1.5, @1.75, @2], 0, @"", @""),
            YTMACEToggleDetail(@"Pinch to Fullscreen",
                               @"Pinch out in Shorts to hide the overlay and tab bar.",
                               @"YTMACE.Preference.Shorts.PinchFullscreen"),
            YTMACEToggle(@"Disable PiP for Shorts", @"YTMACE.Preference.Shorts.PiPDisabled", @"", @""),
            YTMACEPickerDetail(@"Download Button Position", @"Needs Download Button turned on in Downloads.",
                         @"YTMACE.Preference.Shorts.DownloadPosition",
                         @[@"Top Corner", @"Action Buttons"], @[@0, @1], 0)
        ],
        @[
            YTMACEToggleDetail(@"Limit Shorts",
                @"Stop scrolling after a set number of Shorts. Resets when YouTube restarts.",
                @"YTMACE.Preference.Shorts.LimitEnabled"),
            YTMACECountStepper(@"Shorts limit", @"YTMACE.Preference.Shorts.LimitCount",
                               5.0, 200.0, 5.0, 20.0)
        ],
        @[
            YTMACEToggleDetail(@"Remove Live Shorts",
                               @"Hide live broadcasts from the Shorts feed.",
                               @"YTMACE.Preference.Shorts.LiveHidden"),
            YTMACEToggleDetail(@"Remove Posts from Shorts",
                               @"Hide community posts shown in the Shorts feed.",
                               @"YTMACE.Preference.Shorts.PostsHidden"),
            YTMACEToggleDetail(@"Remove Pause Suggestions", @"Hide the videos shown when you pause a Short.",
                               @"YTMACE.Preference.Shorts.PauseCardHidden"),
            YTMACEToggle(@"Remove Sticker Ads", @"YTMACE.Preference.Shorts.StickerAdsHidden", @"", @""),
            YTMACEToggleDetail(@"Remove Suggestion Pill",
                               @"Hide the suggestion pill above a Short's title.",
                               @"YTMACE.Preference.Shorts.SuggestionPillHidden"),
            YTMACEToggle(@"Remove Like", @"YTMACE.Preference.Shorts.LikeHidden", @"", @""),
            YTMACEToggle(@"Remove Comments", @"YTMACE.Preference.Shorts.CommentsHidden", @"", @""),
            YTMACEToggle(@"Remove Share", @"YTMACE.Preference.Shorts.ShareHidden", @"", @""),
            YTMACEToggle(@"Remove Save", @"YTMACE.Preference.Shorts.SaveHidden", @"", @""),
            YTMACEToggle(@"Remove Remix", @"YTMACE.Preference.Shorts.RemixHidden", @"", @""),
            YTMACEToggle(@"Remove Sound Button", @"YTMACE.Preference.Shorts.SoundHidden", @"", @""),
            YTMACEToggle(@"Remove Ask", @"YTMACE.Preference.Shorts.AskHidden", @"", @""),
            YTMACEToggleDetail(@"Remove Lens", @"Hide the Lens button that shows when you pause a Short.",
                               @"YTMACE.Preference.Shorts.LensHidden")
        ]
    ], @[YTMACELocalized(@"PLAYBACK"), YTMACELocalized(@"SCREEN TIME"), YTMACELocalized(@"HIDE FROM SHORTS")]);
}

static NSDictionary *YTMACETopBarDefinition(void) {
    return YTMACEPageDefinition(@"topbar", @"Top Bar", @[
        @[
            YTMACEToggle(@"Premium Logo", @"YTMACE.Preference.Navigation.PremiumLogo", @"", @""),
            YTMACEToggle(@"Remove YouTube Logo", @"YTMACE.Preference.Navigation.LogoHidden", @"", @"")
        ],
        @[
            YTMACEToggle(@"Remove Notifications Button", @"YTMACE.Preference.Navigation.NotificationsHidden", @"", @""),
            YTMACEToggle(@"Remove Messages Button", @"YTMACE.Preference.Navigation.MessagesHidden", @"", @""),
            YTMACEToggle(@"Remove Search Button", @"YTMACE.Preference.Navigation.SearchHidden", @"", @""),
            YTMACEToggleDetail(@"Hold Search to Open Link", @"Hold the search button to open a copied YouTube link.",
                               @"YTMACE.Preference.Navigation.HoldSearchOpenLink"),
            YTMACEToggle(@"Remove Account Button", @"YTMACE.Preference.Navigation.AccountHidden", @"", @""),
            YTMACEToggle(@"Remove Cast Button", @"YTMACE.Preference.Navigation.CastHidden", @"", @""),
            YTMACEToggleDetail(@"Confirm Before Casting", @"Ask before opening the Cast menu.",
                               @"YTMACE.Preference.Navigation.CastConfirmation")
        ],
        @[
            YTMACEToggle(@"Hide Status Bar", @"YTMACE.Preference.Navigation.StatusBarHidden", @"", @"")
        ]
    ], @[YTMACELocalized(@"LOGO"), YTMACELocalized(@"BUTTONS"), YTMACELocalized(@"STATUS BAR")]);
}

static NSDictionary *YTMACEGlassOptionsDefinition(void) {
    return YTMACEPageDefinition(@"glass", @"Liquid Glass", @[
        @[
            YTMACEPickerDetail(@"Tab Bar", @"Default leaves YouTube Music's own tab bar as is.",
                               @"YTMACE.Preference.Tabs.GlassMode",
                               @[@"Default", @"YTMACE", @"YTMACE Compact", @"Off"],
                               @[@0, @1, @4, @3],
                               YTMACETabBarOwnGlass() ? 1 : 0),
            YTMACEPicker(@"Top Bar Buttons", @"YTMACE.Preference.Glass.TopBar",
                         @[@"Off", @"Grouped", @"Individual"], @[@0, @1, @2], 0, @"", @""),
            YTMACEToggle(@"Menus and Sheets", @"YTMACE.Preference.Glass.Menus", @"", @""),
            YTMACEToggle(@"YTMACE Toasts and Popups", @"YTMACE.Preference.Glass.Notices", @"", @""),
            YTMACEToggle(@"Player Buttons", @"YTMACE.Preference.Glass.Player", @"", @""),
            YTMACEToggle(@"Mini Player", @"YTMACE.Preference.Glass.MiniPlayer", @"", @"")
        ],
        @[
            YTMACEToggleDetail(@"Shrink Tab Bar When Scrolling", @"Needs the Liquid Glass tab bar.",
                               @"YTMACE.Preference.Tabs.GlassMinimize"),
            YTMACEPicker(@"Selected Tab Color", @"YTMACE.Preference.Tabs.SelectedTint",
                         @[@"Off", @"Text Only", @"Text and Icon"],
                         @[@0, @1, @2], 0, @"", @""),
            YTMACEColor(@"Color", @"YTMACE.Preference.Tabs.SelectedTintColor", @"#0A84FF")
        ]
    ], @[YTMACELocalized(@"GLASS"), YTMACELocalized(@"EXTRAS")]);
}

static NSDictionary *YTMACEGeneralDefinition(void) {
    NSMutableArray *languageTitles = [NSMutableArray array];
    for (NSString *code in YTMACEAvailableLanguages()) {
        [languageTitles addObject:[code isEqualToString:@"system"]
            ? @"System" : YTMACELanguageDisplayName(code)];
    }
    return YTMACEPageDefinition(@"general", @"General", @[
        @[
            YTMACEPickerDetail(@"Language",
                @"Language for YTMACE menus. System follows your iPhone.",
                YTMACELanguageKey, languageTitles, YTMACEAvailableLanguages(), 0)
        ],
        [@[
            YTMACEToggleDetail(@"OLED Black", @"Pure black background in dark mode.", YTMACEOLEDKey),
            YTMACEPercentSlider(@"Extra Dim",
                                @"YTMACE.Preference.Appearance.ExtraDim",
                                0.0, 80.0, 5.0, 0.0),
            YTMACEToggleDetail(@"Skip Launch Animation", @"Starts YouTube faster.",
                               @"YTMACE.Preference.Appearance.LaunchAnimationDisabled"),
            YTMACEToggleDetail(@"Classic Font", @"Turns off YouTube's new title font.",
                               @"YTMACE.Preference.Appearance.ClassicFont"),
            YTMACEPickerDetail(@"Device Layout",
                @"Force the iPhone or iPad layout instead of following the device.",
                @"YTMACE.Preference.App.LayoutIdiom",
                @[@"Default", @"iPhone", @"iPad"],
                @[@0, @1, @2], 0),
            YTMACEToggleDetail(@"Force Left-to-Right Layout", @"Keep a left-to-right layout in right-to-left languages.",
                               @"YTMACE.Preference.App.RTLDisabled"),
            YTMACEToggleDetail(@"Block Drag and Drop", @"Stop thumbnails and text from being dragged.",
                               @"YTMACE.Preference.App.DragDropDisabled"),
            YTMACEToggleDetail(@"Turn Off Haptics", @"Stops vibration feedback in YouTube, including YTMACE's own.",
                               @"YTMACE.Preference.App.HapticsDisabled"),
            YTMACEToggleDetail(@"120 Hz", @"Smoother scrolling on ProMotion screens.",
                               @"YTMACE.Preference.App.ProMotion")
        ] arrayByAddingObjectsFromArray:UIApplication.sharedApplication.supportsAlternateIcons ? @[
            // Hidden where iOS can't switch icons (e.g. the jailbreak build on iPad).
            YTMACEPickerDetail(@"App Icon", @"YouTube's Premium app icons.", YTMACEAppIconKey, @[], @[], 0)
        ] : @[]],
        @[
            YTMACEToggleDetail(@"Use iOS Share Sheet", @"Use the iOS share sheet instead of YouTube's.",
                               @"YTMACE.Preference.Sharing.NativeSheet"),
            YTMACEToggleDetail(@"Share at Current Time",
                               @"Links shared from the iOS share sheet start where you are in the video.",
                               @"YTMACE.Preference.Sharing.Timestamp"),
            YTMACEToggleDetail(@"Clean Copied Links",
                               @"Removes tracking like si= from links you copy or share.",
                               @"YTMACE.Preference.Sharing.CleanLinks"),
            YTMACEToggleDetail(@"Open Links Directly",
                               @"Skips YouTube's redirect page when you open a link from a description or comment.",
                               @"YTMACE.Preference.Sharing.DirectLinks"),
            YTMACEToggle(@"Hold Avatar to Enlarge", @"YTMACE.Preference.Profiles.Preview", @"", @""),
            YTMACEToggleDetail(@"Save Post Images",
                @"Adds a save button when you open an image from a community post.",
                @"YTMACE.Preference.Posts.SaveImage"),
            YTMACEToggleDetail(@"Hold to Copy Text", @"Hold a post or comment to copy its text.",
                               @"YTMACE.Preference.Posts.CopyText"),
            YTMACEToggleDetail(@"Mini Player for Kids Videos",
                @"Allow the mini player on made-for-kids videos.",
                @"YTMACE.Preference.Playback.KidsMiniPlayer")
        ],
        @[
            YTMACEToggleDetail(@"Remove Search History", @"Hides past searches. Searches are still saved.",
                               @"YTMACE.Preference.Privacy.SearchHistoryDisabled"),
            YTMACEToggle(@"Hide Voice Search", @"YTMACE.Preference.Search.VoiceButtonHidden", @"", @""),
            YTMACEToggleDetail(@"Block Premium Prompts", @"Also hides \"Are you still watching?\" and upgrade dialogs.",
                               @"YTMACE.Preference.Ads.PremiumPromosHidden"),
            YTMACEToggleDetail(@"Hide YouTube Pop-up Messages",
                @"Hides the small messages YouTube shows at the bottom, like Saved to Watch later.",
                @"YTMACE.Preference.App.HUDAlertsHidden"),
            YTMACEToggleDetail(@"Skip Age Gate", @"Skip the age check screen. Some videos may still be blocked.",
                               @"YTMACE.Preference.Content.AgeGateBypass")
        ]
    ], @[YTMACELocalized(@"LANGUAGE"), YTMACELocalized(@"APPEARANCE"), YTMACELocalized(@"SHARING & EXTRAS"),
         YTMACELocalized(@"PRIVACY & PROMPTS")]);
}

static NSDictionary *YTMACEBackupDefinition(void) {
    YTMACEAction backup = ^(UIViewController *controller) {
        [(YTMACEOptionsController *)controller beginBackup];
    };
    YTMACEAction restore = ^(UIViewController *controller) {
        [(YTMACEOptionsController *)controller beginRestore];
    };
    YTMACEInfoProvider last = ^NSString *{
        NSDate *date = [NSUserDefaults.standardUserDefaults objectForKey:YTMACELastBackupDateKey];
        if (![date isKindOfClass:NSDate.class]) return YTMACELocalized(@"Never");
        NSString *when = [NSDateFormatter localizedStringFromDate:date
                                                        dateStyle:NSDateFormatterMediumStyle
                                                        timeStyle:NSDateFormatterShortStyle];
        long long size = [[NSUserDefaults.standardUserDefaults objectForKey:YTMACELastBackupSizeKey] longLongValue];
        if (size <= 0) return when;
        return [NSString stringWithFormat:@"%@ · %@", when,
            [NSByteCountFormatter stringFromByteCount:size countStyle:NSByteCountFormatterCountStyleFile]];
    };
    YTMACEInfoProvider settings = ^NSString *{
        // Only values that differ from YTMACE's defaults.
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        NSDictionary *values = defaults.dictionaryRepresentation;
        NSDictionary *registered = [defaults volatileDomainForName:NSRegistrationDomain];
        NSUInteger count = 0;
        for (NSString *key in values) {
            if (![key hasPrefix:@"YTMACE.Preference."]) continue;
            if (![values[key] isEqual:registered[key]]) count++;
        }
        return [NSString stringWithFormat:YTMACELocalized(@"%lu changed"), (unsigned long)count];
    };
    YTMACEInfoProvider downloads = ^NSString *{
        NSURL *folder = [YTMACEApplicationSupportDirectory() URLByAppendingPathComponent:@"Downloads"
                                                                             isDirectory:YES];
        NSDirectoryEnumerator<NSURL *> *items = [NSFileManager.defaultManager enumeratorAtURL:folder
            includingPropertiesForKeys:@[NSURLIsRegularFileKey, NSURLFileSizeKey]
                               options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil];
        unsigned long long bytes = 0;
        NSUInteger files = 0;
        for (NSURL *URL in items) {
            NSNumber *regular = nil, *size = nil;
            [URL getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil];
            if (!regular.boolValue) continue;
            [URL getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
            bytes += size.unsignedLongLongValue;
            files++;
        }
        NSString *total = [NSByteCountFormatter stringFromByteCount:(long long)bytes
                                                         countStyle:NSByteCountFormatterCountStyleFile];
        if (files == 1) return [NSString stringWithFormat:YTMACELocalized(@"1 file · %@"), total];
        return [NSString stringWithFormat:YTMACELocalized(@"%lu files · %@"), (unsigned long)files, total];
    };
    return YTMACEPageDefinition(@"backup", @"Backup", @[
        @[
            YTMACEActionDetail(@"Back Up", @"Save settings and media to a ZIP file.", backup),
            YTMACEActionDetail(@"Restore", @"Open a YTMACE backup from Files.", restore)
        ],
        @[
            YTMACEInfo(@"Last Backup", last),
            YTMACEInfo(@"Settings", settings),
            YTMACEInfo(@"Downloads", downloads)
        ]
    ], @[YTMACELocalized(@"BACKUP"), YTMACELocalized(@"INCLUDED")]);
}

static NSDictionary *YTMACEDownloadsDefinition(void) {
    YTMACEAction importMedia = ^(UIViewController *controller) {
        [(YTMACEOptionsController *)controller chooseImportCategory];
    };
    YTMACEAction clearCache = ^(UIViewController *controller) {
        NSFileManager *manager = NSFileManager.defaultManager;
        NSURL *cache = [YTMACEApplicationSupportDirectory()
            URLByAppendingPathComponent:@"Cache"
                            isDirectory:YES];
        NSUInteger freed = 0;
        NSDirectoryEnumerator *walker = [manager enumeratorAtURL:cache
            includingPropertiesForKeys:@[NSURLTotalFileAllocatedSizeKey]
                               options:0 errorHandler:nil];
        for (NSURL *child in walker) {
            NSNumber *size = nil;
            [child getResourceValue:&size forKey:NSURLTotalFileAllocatedSizeKey
                              error:nil];
            freed += size.unsignedIntegerValue;
        }
        [manager removeItemAtURL:cache error:nil];
        freed += YTMACEPurgeDownloadScratch(YES);
        freed += YTMACEPurgeSystemCaches();
        NSString *summary = freed == 0
            ? YTMACELocalized(@"Nothing to clear.")
            : [NSString stringWithFormat:YTMACELocalized(@"Freed %@."),
               [NSByteCountFormatter stringFromByteCount:(long long)freed
                   countStyle:NSByteCountFormatterCountStyleFile]];
        [(YTMACEOptionsController *)controller
            showResult:YTMACELocalized(@"Cache Cleared") message:summary];
    };
    return YTMACEPageDefinition(@"downloads", @"Downloads", @[
        @[
            YTMACEPickerDetail(@"Download Button",
                         @"Off turns off all downloads, including Shorts and playlists.",
                         @"YTMACE.Preference.Downloads.Placement",
                         @[@"Off", @"Player overlay", @"YouTube's button", @"Both"],
                         @[@0, @1, @2, @3], 0),
            YTMACEToggle(@"Playlist Download Button",
                         @"YTMACE.Preference.Downloads.PlaylistEnabled", @"", @""),
            YTMACEPicker(@"Save Videos To",
                         @"YTMACE.Preference.Downloads.SaveLocation",
                         @[@"YTMACE Library", @"Photos", @"Ask", @"Share Sheet"],
                         @[@0, @1, @2, @3], 0, @"", @""),
            YTMACEPicker(@"Save Audio To",
                         @"YTMACE.Preference.Downloads.AudioSaveLocation",
                         @[@"YTMACE Library", @"Photos", @"Ask", @"Share Sheet"],
                         @[@0, @1, @2, @3], 0, @"", @""),
            YTMACEPickerDetail(@"Video Quality",
                @"Skip the quality list and use the best at or below this.",
                @"YTMACE.Preference.Downloads.DefaultQuality",
                @[@"Ask", @"Best", @"2160p", @"1440p", @"1080p", @"720p", @"480p", @"360p"],
                @[@0, @(-1), @2160, @1440, @1080, @720, @480, @360], 0),
            YTMACEPickerDetail(@"Audio Language",
                @"Skip the language list and use the video's default audio.",
                @"YTMACE.Preference.Downloads.DefaultAudio",
                @[@"Ask", @"Default Track"], @[@0, @1], 0),
            YTMACEToggleDetail(@"Start From Beginning",
                               @"Play downloads from the start instead of where you left off.",
                               @"YTMACE.Preference.Downloads.StartFromBeginning"),
            YTMACEToggleDetail(@"Include Subtitles",
                               @"Embed captions into downloaded videos.",
                               @"YTMACE.Preference.Downloads.Subtitles"),
            YTMACEPickerDetail(@"Download Method",
                @"SABR is the default. Use TV Client or Direct if downloads fail.",
                @"YTMACE.Preference.Downloads.Method",
                @[@"SABR", @"TV Client", @"Direct"], @[@0, @2, @1], 0),
            YTMACEActionDetail(@"Import", @"Add video, audio, Shorts, artwork, or subtitles.", importMedia)
        ],
        @[
            YTMACEToggleDetail(@"Clear Cache at Launch", @"Clear cache when YouTube opens, at most once a day.",
                               @"YTMACE.Preference.Downloads.ClearOnStartup"),
            YTMACEActionDetail(@"Clear Cache Now", @"Delete temporary files and YouTube's cache.", clearCache)
        ]
    ], @[YTMACELocalized(@"DOWNLOADS"), YTMACELocalized(@"STORAGE")]);
}

static NSDictionary *YTMACEGestureOptionsDefinition(void) {
    NSArray *actionTitles = @[@"None", @"Brightness", @"Volume", @"Brightness + Volume", @"YouTube Volume Boost"];
    NSArray *actionValues = @[@0, @1, @2, @3, @5];
    return YTMACEPageDefinition(@"gestures", @"Gestures", @[
        @[
            YTMACEPicker(@"Left Side", @"YTMACE.Preference.Gestures.LeftAction",
                         actionTitles, actionValues, 0, @"", @""),
            YTMACEPicker(@"Right Side", @"YTMACE.Preference.Gestures.RightAction",
                         actionTitles, actionValues, 0, @"", @""),
            YTMACEPickerDetail(@"YouTube Volume Boost Max",
                               @"YouTube Volume Boost only changes YouTube, not the phone.",
                               @"YTMACE.Preference.Gestures.YouTubeVolumeMax",
                               @[@"100%", @"200%", @"400%", @"800%"], @[@1, @2, @4, @8], 2),
            YTMACEPercentSlider(@"Edge Width",
                                @"YTMACE.Preference.Gestures.ActivationArea",
                                10.0, 50.0, 5.0, 20.0),
            YTMACEToggleDetail(@"Landscape Only",
                               @"Disable gestures while the player is in portrait.",
                               @"YTMACE.Preference.Gestures.LandscapeOnly")
        ],
        @[
            YTMACEToggleDetail(@"Level Indicator",
                               @"Show the current brightness or volume level.",
                               @"YTMACE.Preference.Gestures.HUDEnabled"),
            YTMACEPicker(@"Indicator Size", @"YTMACE.Preference.Gestures.HUDSize",
                         @[@"Compact", @"Standard", @"Large"], @[@0, @1, @2],
                         1, @"", @""),
            YTMACEPicker(@"Indicator Position", @"YTMACE.Preference.Gestures.HUDPosition",
                         @[@"Top", @"Center", @"Bottom"], @[@0, @1, @2],
                         0, @"", @"")
        ],
        @[
            YTMACEToggleDetail(@"Turn Off Double Tap", @"Double tapping the video does nothing.",
                               @"YTMACE.Preference.Overlay.DoubleTapDisabled"),
            YTMACEToggle(@"Custom Double-Tap Skip", @"YTMACE.Preference.Playback.CustomDoubleTap", @"", @""),
            YTMACEStepper(@"Seconds", @"YTMACE.Preference.Playback.DoubleTapSeconds", 5.0, 60.0, 5.0, 10.0)
        ],
        @[
            YTMACEToggleDetail(@"Hold to Seek", @"Hold the left or right side to rewind or fast-forward.",
                               @"YTMACE.Preference.Gestures.HoldToSeek"),
            YTMACESlider(@"Seek Step", @"YTMACE.Preference.Gestures.HoldSeekSeconds", 1.0, 60.0, 1.0, 10.0),
            YTMACEToggleDetail(@"Tap to Seek", @"Tap the progress bar to jump to that point.",
                               @"YTMACE.Preference.Playback.TapToSeek"),
            YTMACEToggleDetail(@"Swipe to Seek", @"Swipe left or right on the video to rewind or fast-forward.",
                               @"YTMACE.Preference.Gestures.SwipeToSeek"),
            YTMACEPickerDetail(@"Swipe Range", @"How far a swipe across the video seeks.",
                @"YTMACE.Preference.Gestures.SwipeSeekRange",
                @[@"30 Seconds", @"1 Minute", @"90 Seconds", @"3 Minutes", @"5 Minutes", @"Whole Video"],
                @[@30, @60, @90, @180, @300, @0], 2),
            YTMACEPickerDetail(@"Whole Video Limit", @"With Whole Video, long videos seek at most this far per swipe.",
                @"YTMACE.Preference.Gestures.SwipeSeekWholeLimit",
                @[@"Off", @"3 Minutes", @"5 Minutes", @"10 Minutes", @"20 Minutes"],
                @[@0, @180, @300, @600, @1200], 0),
            YTMACEToggleDetail(@"Two-Finger Tap to Pause",
                               @"Tap the video with two fingers to pause or play.",
                               @"YTMACE.Preference.Gestures.TwoFingerTap")
        ]
    ], @[YTMACELocalized(@"SWIPE ON EDGES"), YTMACELocalized(@"LEVEL INDICATOR"),
         YTMACELocalized(@"DOUBLE TAP"), YTMACELocalized(@"SEEK")]);
}

// Rows of a page, picked by key, so Quick Setup shows each setting exactly as
// its own page does. A row the device doesn't get is left out.
static NSArray<NSDictionary *> *YTMACESetupRows(NSDictionary *page, NSArray<NSString *> *keys) {
    NSMutableArray<NSDictionary *> *rows = [NSMutableArray array];
    for (NSString *key in keys) {
        for (NSArray<NSDictionary *> *section in page[@"sections"]) {
            for (NSDictionary *row in section) {
                if ([row[@"key"] isEqual:key]) [rows addObject:row];
            }
        }
    }
    return rows;
}

static NSString *YTMACESetupHeader(NSDictionary *page) {
    return YTMACELocalized(page[@"title"]).localizedUppercaseString;
}

// The features people most often look for, on one page: switches only, so it
// reads at a glance. More Options adds a second set, which may have choices,
// grouped under the page each one lives on.
static NSDictionary *YTMACESetupDefinition(void) {
    NSDictionary *player = YTMACEPlayerDefinition();
    NSMutableArray *first = [NSMutableArray arrayWithObject:
        // SponsorBlock's own row points at the categories below it.
        YTMACEToggleDetail(@"SponsorBlock", @"Skip sponsored segments in videos.",
                           YTMACESponsorBlockKey)];
    [first addObjectsFromArray:YTMACESetupRows(YTMACEWatchPageDefinition(),
        @[@"YTMACE.Preference.ActionBar.ReturnDislike"])];
    NSDictionary *downloads = YTMACEDownloadsDefinition();
    [first addObjectsFromArray:YTMACESetupRows(downloads,
        @[@"YTMACE.Preference.Downloads.Placement"])];
    NSMutableArray *sections = [NSMutableArray arrayWithArray:@[
        first,
        @[YTMACEToggleDetail(@"More Options", @"Show more settings that are often changed.",
                             YTMACESetupMoreKey)]
    ]];
    NSMutableArray<NSString *> *headers = [NSMutableArray arrayWithArray:@[@"", @""]];
    id more = YTMACEPreferenceObject(YTMACESetupMoreKey);
    if ([more respondsToSelector:@selector(boolValue)] && [more boolValue]) {
        NSDictionary *quality = YTMACEQualityDefinition();
        NSDictionary *gestures = YTMACEGestureOptionsDefinition();
        NSDictionary *feed = YTMACEFeedDefinition();
        NSDictionary *general = YTMACEGeneralDefinition();
        NSArray<NSArray *> *groups = @[
            @[YTMACESetupHeader(player), YTMACESetupRows(player, @[
                YTMACEPiPKey, YTMACESpeedKey,
                @"YTMACE.Preference.Playback.AutoplayDisabled",
                @"YTMACE.Preference.Playback.YouThereDisabled",
                @"YTMACE.Preference.Playback.LocalQueue"])],
            @[YTMACESetupHeader(quality), YTMACESetupRows(quality, @[
                @"YTMACE.Preference.Playback.WiFiQuality",
                @"YTMACE.Preference.Playback.CellularQuality",
                @"YTMACE.Preference.Playback.HDOnCellular"])],
            // Left Side and Right Side need the section's name, not the page's.
            @[YTMACELocalized(@"SWIPE ON EDGES"), YTMACESetupRows(gestures, @[
                @"YTMACE.Preference.Gestures.LeftAction",
                @"YTMACE.Preference.Gestures.RightAction"])],
            @[YTMACESetupHeader(feed), YTMACESetupRows(feed, @[
                @"YTMACE.Preference.Shorts.FeedHidden",
                @"YTMACE.Preference.Feed.InlinePlaybackDisabled"])],
            @[YTMACESetupHeader(general), YTMACESetupRows(general, @[YTMACEOLEDKey])]
        ];
        for (NSArray *group in groups) {
            if ([group[1] count] == 0) continue;
            [headers addObject:group[0]];
            [sections addObject:group[1]];
        }
    }
    return YTMACEPageDefinition(@"setup", @"Quick Setup", sections, headers);
}

UIViewController *YTMACEMakeTabBarOptionsController(void) {
    return [YTMACETabEditorController new];
}

static NSDictionary *YTMACEMusicPremiumDefinition(void) {
    return YTMACEPageDefinition(@"premium", @"Playback & Ads", @[
        @[
            YTMACEToggleDetail(@"Background Play", @"Keep music playing when the app is closed or the screen is locked.",
                               YTMACEBackgroundPlaybackKey),
            YTMACEToggleDetail(@"Kids Songs in Mini Player", @"Keep made for kids songs playing when you minimize the player.",
                               @"YTMACE.Preference.Music.KidsMiniPlayer"),
            YTMACEToggleDetail(@"No Ads", @"Removes ads between songs and in feeds.", YTMACENoAdsKey),
            YTMACEToggleDetail(@"Block Premium Prompts", @"Hides upgrade dialogs and Premium banners.",
                               @"YTMACE.Preference.Ads.PremiumPromosHidden"),
            YTMACEToggleDetail(@"Audio and Video Switch", @"Switch between song and video without Premium.",
                               @"YTMACE.Preference.Music.AVSwitch"),
            YTMACEToggleDetail(@"Apple Watch App", @"Use the Watch app without Premium. Music plays from your phone.",
                               @"YTMACE.Preference.Music.WatchApp"),
            YTMACEPickerDetail(@"Playback Fix",
                @"Try this if songs won't load or keep buffering. Restart YouTube Music after changing.",
                @"YTMACE.Preference.Playback.FixMode",
                @[@"Off", @"Reload", @"HLS Streams", @"TV Streams"],
                @[@0, @1, @2, @3], (NSUInteger)YTMACEPlaybackFixMode())
        ]
    ], @[YTMACELocalized(@"PLAYBACK & ADS")]);
}

static NSDictionary *YTMACEMusicPlayerDefinition(void) {
    return YTMACEPageDefinition(@"musicplayer", @"Player", @[
        @[
            YTMACEToggleDetail(@"Speed Button", @"Adds a playback speed button to the top of the player.", YTMACESpeedKey),
            YTMACEToggleDetail(@"Sleep Timer", @"Adds a sleep timer button to the top of the player.", YTMACESleepTimerKey),
            YTMACEPickerDetail(@"Seek Buttons", @"Previous and next skip back or forward. Hold them to change song.",
                               @"YTMACE.Preference.Music.SeekButtonSeconds",
                               @[@"Off", @"5 seconds", @"10 seconds", @"15 seconds", @"30 seconds"],
                               @[@0, @5, @10, @15, @30], 0),
            YTMACEPickerDetail(@"Hold to Seek", @"Hold previous or next to skip back or forward.",
                               @"YTMACE.Preference.Music.HoldSeekSeconds",
                               @[@"Off", @"5 seconds", @"10 seconds", @"15 seconds", @"30 seconds"],
                               @[@0, @5, @10, @15, @30], 0)
        ],
        @[
            YTMACEToggleDetail(@"Volume Bar", @"Adds a volume slider to the player.",
                               @"YTMACE.Preference.Music.VolumeBar"),
            YTMACEToggleDetail(@"Volume Boost", @"Lets the volume bar go past 100%. A Volume Boost swipe works without this.",
                               @"YTMACE.Preference.Music.VolumeBoost"),
            YTMACEPickerDetail(@"Volume Boost Max", @"How loud Volume Boost can go.",
                               @"YTMACE.Preference.Music.VolumeBoostMax",
                               @[@"150%", @"200%", @"300%", @"400%"], @[@1.5, @2, @3, @4], 1)
        ],
        @[
            YTMACEPickerDetail(@"Left Side Swipe", @"Swipe up or down on the left half of the artwork.",
                               @"YTMACE.Preference.Music.GestureLeft",
                               @[@"None", @"Brightness", @"Volume", @"Volume Boost"], @[@0, @1, @2, @3], 0),
            YTMACEPickerDetail(@"Right Side Swipe", @"Swipe up or down on the right half of the artwork.",
                               @"YTMACE.Preference.Music.GestureRight",
                               @[@"None", @"Brightness", @"Volume", @"Volume Boost"], @[@0, @1, @2, @3], 0)
        ],
        @[
            YTMACEToggleDetail(@"Picture in Picture", @"Keep videos playing in a small window when you leave the app.",
                               @"YTMACE.Preference.Music.PiP"),
            YTMACEPickerDetail(@"Start Songs In", @"Open every song as audio or as the music video.",
                               @"YTMACE.Preference.Music.StartMode",
                               @[@"Default", @"Audio", @"Video"], @[@0, @1, @2], 0),
            YTMACEToggleDetail(@"Stop Autoplay", @"Stops when your queue ends instead of starting a radio.",
                               @"YTMACE.Preference.Music.NoAutoRadio"),
            YTMACEToggleDetail(@"Skip Content Warnings", @"Plays songs marked explicit or sensitive without asking.",
                               @"YTMACE.Preference.Music.SkipContentWarning"),
            YTMACEToggleDetail(@"Selectable Lyrics", @"Select and copy lines in the Lyrics tab.",
                               @"YTMACE.Preference.Music.SelectableLyrics"),
            YTMACEToggleDetail(@"Translate Lyrics", @"The Translate button in Lyrics shows a translation under each line, using Google Translate.",
                               @"YTMACE.Preference.Music.TranslateLyrics"),
            YTMACEToggleDetail(@"Save Cover", @"Hold the artwork to save it to Photos.",
                               @"YTMACE.Preference.Music.SaveCover")
        ],
        @[
            @{@"type": @"actionlayout", @"title": YTMACELocalized(@"Action Bar"), @"en": @"Action Bar", @"subtitle": @""},
            YTMACEToggleDetail(@"Return YouTube Dislike", @"Show dislike counts from returnyoutubedislike.com.",
                               @"YTMACE.Preference.ActionBar.ReturnDislike"),
            YTMACEToggleDetail(@"Submit Votes", @"Send your likes and dislikes to Return YouTube Dislike with an anonymous ID.",
                               @"YTMACE.Preference.ActionBar.ReturnDislikeVotes")
        ]
    ], @[YTMACELocalized(@"BUTTONS"), YTMACELocalized(@"VOLUME"), YTMACELocalized(@"GESTURES"), YTMACELocalized(@"PLAYBACK"),
         YTMACELocalized(@"ACTION BAR")]);
}

static NSDictionary *YTMACEMusicAppearanceDefinition(void) {
    return YTMACEPageDefinition(@"appearance", @"Appearance", @[
        @[
            YTMACEPickerDetail(@"Theme", @"Follow System matches your iPhone when Music opens.",
                               @"YTMACE.Preference.Music.Theme", @[@"Dark", @"Light", @"Follow System"], @[@0, @1, @2], 0),
            YTMACEToggleDetail(@"OLED Black", @"Pure black backgrounds, including the player.",
                               @"YTMACE.Preference.Music.OLED"),
            YTMACEPickerDetail(@"Low Contrast", @"Softer text and icons in dark mode.",
                               @"YTMACE.Preference.Appearance.LowContrastMode",
                               @[@"Off", @"Gray", @"Custom Color"], @[@0, @1, @2], 0),
            YTMACEPickerDetail(@"Low Contrast Intensity", @"Used only with Gray.",
                               @"YTMACE.Preference.Appearance.LowContrastLevel",
                               @[@"Default", @"Slightly Darker", @"Darker", @"Softer", @"Almost White"],
                               @[@0, @1, @2, @3, @4], 0),
            YTMACEColorDetail(@"Low Contrast Color", @"Used only with Custom Color.",
                              @"YTMACE.Preference.Appearance.LowContrastColor", @"#8F8F8F")
        ],
        @[
            YTMACEToggleDetail(@"iPhone Duo Layout", @"Fix the layout on iPhone Duo.",
                               @"YTMACE.Preference.Music.DuoLayout"),
            YTMACEToggleDetail(@"iPhone Duo System Tab Bar", @"Show the tabs in the side bar next to the clock.",
                               @"YTMACE.Preference.Tabs.DuoNativeBar"),
            YTMACEToggleDetail(@"Unpin Section Headers", @"Headers scroll away instead of sticking to the top.",
                               @"YTMACE.Preference.Music.NoStickyHeaders"),
            YTMACEToggle(@"Hide Cast Button", @"YTMACE.Preference.Music.CastButtonHidden", @"", @""),
            YTMACEToggle(@"Hide History Button", @"YTMACE.Preference.Music.HistoryButtonHidden", @"", @""),
            YTMACEToggle(@"Hide Notifications Button", @"YTMACE.Preference.Music.NotificationsButtonHidden", @"", @""),
            YTMACEToggle(@"Hide Ask Music Button", @"YTMACE.Preference.Music.AskMusicButtonHidden", @"", @""),
            YTMACEToggleDetail(@"Hide Mood Chips", @"Hides the Relax, Workout and other chips at the top of Home.",
                               @"YTMACE.Preference.Music.FilterChipsHidden"),
            YTMACEToggle(@"Remove Comment GIFs", @"YTMACE.Preference.Overlay.CommentGIFsHidden", @"", @"")
        ]
    ], @[YTMACELocalized(@"THEME"), YTMACELocalized(@"INTERFACE")]);
}

static NSDictionary *YTMACEMusicDownloadsDefinition(void) {
    return YTMACEPageDefinition(@"musicdownloads", @"Downloads", @[
        @[
            YTMACEPickerDetail(@"Downloads", @"Download songs, albums and playlists from Music's Download buttons.",
                               @"YTMACE.Preference.Downloads.Placement",
                               @[@"Off", @"On"], @[@0, @2], 1),
            YTMACEActionDetail(@"Downloaded", @"Songs and videos you've downloaded.", ^(UIViewController *controller) {
                YTMACEPresentMusicDownloads(controller);
            }),
            YTMACEPicker(@"Save Audio To",
                         @"YTMACE.Preference.Downloads.AudioSaveLocation",
                         @[@"YTMACE Library", @"Photos", @"Ask", @"Share Sheet"],
                         @[@0, @1, @2, @3], 0, @"", @""),
            YTMACEPicker(@"Save Videos To",
                         @"YTMACE.Preference.Downloads.SaveLocation",
                         @[@"YTMACE Library", @"Photos", @"Ask", @"Share Sheet"],
                         @[@0, @1, @2, @3], 0, @"", @""),
            YTMACEPickerDetail(@"Video Quality",
                @"Skip the quality list and use the best at or below this.",
                @"YTMACE.Preference.Downloads.DefaultQuality",
                @[@"Ask", @"Best", @"2160p", @"1440p", @"1080p", @"720p", @"480p", @"360p"],
                @[@0, @(-1), @2160, @1440, @1080, @720, @480, @360], 0),
            YTMACEPickerDetail(@"Audio Quality", @"Lower quality makes smaller files.",
                @"YTMACE.Preference.Downloads.AudioQuality",
                @[@"Ask", @"Best", @"Medium", @"Low"], @[@0, @(-1), @1, @2], 0),
            YTMACEPickerDetail(@"Audio Language",
                @"Skip the language list and use the video's default audio.",
                @"YTMACE.Preference.Downloads.DefaultAudio",
                @[@"Ask", @"Default Track"], @[@0, @1], 0),
            YTMACEToggleDetail(@"Start From Beginning",
                               @"Play downloads from the start instead of where you left off.",
                               @"YTMACE.Preference.Downloads.StartFromBeginning"),
            YTMACEPickerDetail(@"Download Method",
                @"SABR is the default. Use TV Client or Direct if downloads fail.",
                @"YTMACE.Preference.Downloads.Method",
                @[@"SABR", @"TV Client", @"Direct"], @[@0, @2, @1], 0),
            YTMACEActionDetail(@"Import", @"Add audio, video, artwork, or subtitles.", ^(UIViewController *controller) {
                [(YTMACEOptionsController *)controller chooseImportCategory];
            })
        ]
    ], @[YTMACELocalized(@"DOWNLOADS")]);
}
static NSDictionary *YTMACEMusicMenuDefinition(void) {
    NSArray *items = @[
        @[@"TopButtons", @"Play Next, Save and Share Buttons"],
        @[@"PlayNext", @"Play Next"],
        @[@"SaveToPlaylist", @"Save to Playlist"],
        @[@"Share", @"Share"],
        @[@"StartMix", @"Start Mix"],
        @[@"AddToQueue", @"Add to Queue"],
        @[@"SaveToLibrary", @"Save to Library"],
        @[@"Download", @"Download"],
        @[@"GoToAlbum", @"Go to Album"],
        @[@"GoToArtist", @"Go to Artist"],
        @[@"Credits", @"View Song Credits"],
        @[@"SpeedDial", @"Pin to Speed Dial"],
        @[@"NotInterested", @"Not Interested"],
        @[@"HideArtist", @"Hide Artist Recommendations"],
        @[@"Report", @"Report"]
    ];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSArray *item in items) {
        [rows addObject:YTMACEToggle([@"Remove " stringByAppendingString:item[1]],
            [NSString stringWithFormat:@"YTMACE.Preference.Menu.%@Hidden", item[0]], @"", @"")];
    }
    return YTMACEPageDefinition(@"menus", @"⋯ Menu", @[rows], @[YTMACELocalized(@"MENU ITEMS")]);
}

// Music's own caches (images, video, responses), not downloads or settings.
static unsigned long long YTMACEMusicCacheBytes(void) {
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    unsigned long long total = 0;
    NSDirectoryEnumerator *walker = [NSFileManager.defaultManager enumeratorAtURL:[NSURL fileURLWithPath:caches]
        includingPropertiesForKeys:@[NSURLFileSizeKey] options:0 errorHandler:nil];
    for (NSURL *url in walker) {
        NSNumber *size = nil;
        [url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        total += size.unsignedLongLongValue;
    }
    return total;
}

static NSString *YTMACEMusicCacheSizeText(void) {
    return [NSByteCountFormatter stringFromByteCount:(long long)YTMACEMusicCacheBytes() countStyle:NSByteCountFormatterCountStyleFile];
}

static NSDictionary *YTMACEWithProvider(NSDictionary *item, YTMACEInfoProvider provider) {
    NSMutableDictionary *copy = [item mutableCopy];
    copy[@"provider"] = [provider copy];
    return copy;
}

static void YTMACEClearMusicCache(UIViewController *controller) {
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    unsigned long long before = YTMACEMusicCacheBytes();
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:caches error:nil]) {
        [NSFileManager.defaultManager removeItemAtPath:[caches stringByAppendingPathComponent:name] error:nil];
    }
    unsigned long long freed = before > YTMACEMusicCacheBytes() ? before - YTMACEMusicCacheBytes() : 0;
    YTMACEShowNotice([NSString stringWithFormat:YTMACELocalized(@"Cleared %@"),
        [NSByteCountFormatter stringFromByteCount:(long long)freed countStyle:NSByteCountFormatterCountStyleFile]]);
    if ([controller respondsToSelector:@selector(tableView)]) [[controller performSelector:@selector(tableView)] reloadData];
}

// First-launch Quick Setup for YouTube Music: the settings most people change.
static NSDictionary *YTMACEMusicSetupDefinition(void) {
    return YTMACEPageDefinition(@"setup", @"Quick Setup", @[
        @[
            YTMACEToggleDetail(@"Background Play", @"Keep music playing when the app is closed or the screen is locked.",
                               YTMACEBackgroundPlaybackKey),
            YTMACEToggleDetail(@"No Ads", @"Removes ads between songs and in feeds.", YTMACENoAdsKey),
            YTMACEToggleDetail(@"Block Premium Prompts", @"Hides upgrade dialogs and Premium banners.",
                               @"YTMACE.Preference.Ads.PremiumPromosHidden"),
            YTMACEPickerDetail(@"Downloads", @"Download songs, albums and playlists from Music's Download buttons.",
                               @"YTMACE.Preference.Downloads.Placement", @[@"Off", @"On"], @[@0, @2], 1),
            YTMACEToggleDetail(@"SponsorBlock", @"Skip the non-music parts of music videos.", YTMACESponsorBlockKey),
            YTMACEToggleDetail(@"Return YouTube Dislike", @"Show dislike counts from returnyoutubedislike.com.",
                               @"YTMACE.Preference.ActionBar.ReturnDislike"),
            YTMACEToggleDetail(@"Speed Button", @"Adds a playback speed button to the top of the player.", YTMACESpeedKey),
            YTMACEToggleDetail(@"Sleep Timer", @"Adds a sleep timer button to the top of the player.", YTMACESleepTimerKey),
            YTMACEToggleDetail(@"Picture in Picture", @"Keep videos playing in a small window when you leave the app.",
                               @"YTMACE.Preference.Music.PiP"),
            YTMACEPickerDetail(@"Start Songs In", @"Open every song as audio or as the music video.",
                               @"YTMACE.Preference.Music.StartMode", @[@"Default", @"Audio", @"Video"], @[@0, @1, @2], 0)
        ]
    ], @[@""]);
}

static NSDictionary *YTMACEMusicGeneralDefinition(void) {
    NSMutableArray *languageTitles = [NSMutableArray array];
    for (NSString *code in YTMACEAvailableLanguages()) {
        [languageTitles addObject:[code isEqualToString:@"system"]
            ? @"System" : YTMACELanguageDisplayName(code)];
    }
    return YTMACEPageDefinition(@"general", @"General", @[
        @[
            YTMACEPickerDetail(@"Language",
                @"Language for YTMACE menus. System follows your iPhone.",
                YTMACELanguageKey, languageTitles, YTMACEAvailableLanguages(), 0)
        ],
        @[
            YTMACEToggleDetail(@"Clean Copied Links",
                               @"Removes tracking like si= from links you copy or share.",
                               @"YTMACE.Preference.Sharing.CleanLinks"),
            YTMACEToggleDetail(@"Open Links Directly",
                               @"Skips YouTube's redirect page when you open a link from a description or comment.",
                               @"YTMACE.Preference.Sharing.DirectLinks"),
            YTMACEWithProvider(YTMACEActionDetail(@"Clear Cache", @" ", ^(UIViewController *controller) {
                YTMACEClearMusicCache(controller);
            }), ^NSString *{ return YTMACEMusicCacheSizeText(); }),
            YTMACEToggleDetail(@"Update Alerts", @"Checks GitHub once a day for a new YTMACE version.",
                               @"YTMACE.Preference.App.UpdateAlerts")
        ]
    ], @[YTMACELocalized(@"LANGUAGE"), YTMACELocalized(@"SHARING & EXTRAS")]);
}

NSArray<NSDictionary *> *YTMACESettingsMenu(void) {
    NSMutableArray *look = [NSMutableArray arrayWithArray:@[
        @{@"id": @"appearance", @"title": @"Appearance", @"detail": @"Theme, OLED, and hidden buttons", @"symbol": @"paintbrush"},
        @{@"id": @"tabs", @"title": @"Tabs", @"detail": @"Hide, reorder, and rename tabs", @"symbol": @"rectangle.bottomthird.inset.filled"},
        @{@"id": @"menus", @"title": @"⋯ Menu", @"detail": @"Remove items from song and album menus", @"symbol": @"ellipsis.circle"}
    ]];
    if (YTMACELiquidGlassAvailable()) {
        [look addObject:@{@"id": @"glass", @"title": @"Liquid Glass", @"detail": @"Tab bar, menus, toasts, and player", @"symbol": @"drop"}];
    }
    return @[
        @{@"header": @"MUSIC", @"rows": @[
            @{@"id": @"premium", @"title": @"Playback & Ads", @"detail": @"Background play, no ads, and playback fix", @"symbol": @"music.note"},
            @{@"id": @"musicplayer", @"title": @"Player", @"detail": @"Buttons, gestures, and action bar", @"symbol": @"play.circle"},
            @{@"id": @"musicdownloads", @"title": @"Downloads", @"detail": @"Download songs, albums, and playlists", @"symbol": @"arrow.down.circle"},
            @{@"id": @"sponsorblock", @"title": @"SponsorBlock", @"detail": @"Skip the non-music parts of music videos", @"symbol": @"sponsor"}
        ]},
        @{@"header": @"LOOK & LAYOUT", @"rows": look},
        @{@"header": @"APP", @"rows": @[
            @{@"id": @"general", @"title": @"General", @"detail": @"Language, links, and cache", @"symbol": @"gearshape"},
            @{@"id": @"backup", @"title": @"Backup", @"detail": @"Save or restore settings and downloads", @"symbol": @"externaldrive"},
            @{@"id": @"experiments", @"title": @"Experiments", @"detail": @"Turn YouTube Music's test features on or off", @"symbol": @"flask"}
        ]}
    ];
}

static NSDictionary *YTMACEDefinitionForPage(NSString *pageID) {
    if ([pageID isEqualToString:@"sponsorblock"]) return YTMACESponsorBlockDefinition();
    if ([pageID isEqualToString:@"player"]) return YTMACEPlayerDefinition();
    if ([pageID isEqualToString:@"quality"]) return YTMACEQualityDefinition();
    if ([pageID isEqualToString:@"captions"]) return YTMACECaptionsDefinition();
    if ([pageID isEqualToString:@"gestures"]) return YTMACEGestureOptionsDefinition();
    if ([pageID isEqualToString:@"watch"]) return YTMACEWatchPageDefinition();
    if ([pageID isEqualToString:@"feed"]) return YTMACEFeedDefinition();
    if ([pageID isEqualToString:@"shorts"]) return YTMACEShortsOptionsDefinition();
    if ([pageID isEqualToString:@"topbar"]) return YTMACETopBarDefinition();
    if ([pageID isEqualToString:@"glass"]) return YTMACEGlassOptionsDefinition();
    if ([pageID isEqualToString:@"premium"]) return YTMACEMusicPremiumDefinition();
    if ([pageID isEqualToString:@"musicplayer"]) return YTMACEMusicPlayerDefinition();
    if ([pageID isEqualToString:@"appearance"]) return YTMACEMusicAppearanceDefinition();
    if ([pageID isEqualToString:@"musicdownloads"]) return YTMACEMusicDownloadsDefinition();
    if ([pageID isEqualToString:@"menus"]) return YTMACEMusicMenuDefinition();
    if ([pageID isEqualToString:@"general"]) return YTMACEMusicGeneralDefinition();
    if ([pageID isEqualToString:@"downloads"]) return YTMACEDownloadsDefinition();
    if ([pageID isEqualToString:@"backup"]) return YTMACEBackupDefinition();
    return nil;
}

UIViewController *YTMACEMakeSettingsPage(NSString *pageID) {
    if ([pageID isEqualToString:@"tabs"]) return YTMACEMakeTabBarOptionsController();
    if ([pageID isEqualToString:@"experiments"]) return [YTMACEExperimentsController new];
    // Only shown on first launch (not listed in settings or search).
    if ([pageID isEqualToString:@"setup"]) {
        YTMACEOptionsController *setup = YTMACEPageFromDefinition(YTMACEMusicSetupDefinition());
        setup.intro = YTMACELocalized(@"Most features start off. Turn on what you want.");
        return setup;
    }
    NSDictionary *definition = YTMACEDefinitionForPage(pageID);
    return definition != nil ? YTMACEPageFromDefinition(definition) : nil;
}

UIViewController *YTMACEMakeSponsorBlockController(void) { return YTMACEMakeSettingsPage(@"sponsorblock"); }
UIViewController *YTMACEMakePlayerControlsController(void) { return YTMACEMakeSettingsPage(@"player"); }
UIViewController *YTMACEMakeOverlayOptionsController(void) { return YTMACEMakeSettingsPage(@"watch"); }
UIViewController *YTMACEMakeStreamingOptionsController(void) { return YTMACEMakeSettingsPage(@"quality"); }
UIViewController *YTMACEMakeNavigationOptionsController(void) { return YTMACEMakeSettingsPage(@"topbar"); }
UIViewController *YTMACEMakeGlassOptionsController(void) { return YTMACEMakeSettingsPage(@"glass"); }
UIViewController *YTMACEMakeShortsOptionsController(void) { return YTMACEMakeSettingsPage(@"shorts"); }
UIViewController *YTMACEMakeMiscOptionsController(void) { return YTMACEMakeSettingsPage(@"general"); }
UIViewController *YTMACEMakeGestureOptionsController(void) { return YTMACEMakeSettingsPage(@"gestures"); }

NSArray<NSDictionary *> *YTMACEAllPageDefinitions(void) {
    NSMutableArray *pages = [NSMutableArray array];
    for (NSDictionary *section in YTMACESettingsMenu()) {
        for (NSDictionary *row in section[@"rows"]) {
            NSDictionary *definition = YTMACEDefinitionForPage(row[@"id"]);
            if (definition != nil) [pages addObject:definition];
        }
    }
    return pages;
}

UIViewController *YTMACEMakeCreditsController(void) {
    UILabel *label = [UILabel new];
    label.text = YTMACELocalized(@"YTMACE\nClean-room implementation\nMIT licensed code\nBuilt by Epic");
    label.numberOfLines = 0;
    label.textAlignment = NSTextAlignmentCenter;
    label.textColor = UIColor.secondaryLabelColor;
    UIViewController *controller = [UIViewController new];
    controller.title = YTMACELocalized(@"Credits");
    controller.view.backgroundColor = YTMACESettingsBackground();
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [controller.view addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [label.centerXAnchor constraintEqualToAnchor:controller.view.centerXAnchor],
        [label.centerYAnchor constraintEqualToAnchor:controller.view.centerYAnchor],
        [label.leadingAnchor constraintGreaterThanOrEqualToAnchor:controller.view.leadingAnchor constant:24.0],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:controller.view.trailingAnchor constant:-24.0]
    ]];
    return controller;
}
