#import "../../YTMACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../../Runtime/Localization.h"
#import "../Downloads/DownloadLog.h"
#import "../Playback/YouTubeVolume.h"

#import <MediaPlayer/MediaPlayer.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

// Player gestures for YouTube Music: swipe up or down on the left or right
// edge of the artwork in the open player for brightness, volume or Volume
// Boost. The middle keeps Music's own swipe down to close the player.

static NSString * const YTMACEGestureLeftKey = @"YTMACE.Preference.Music.GestureLeft";
static NSString * const YTMACEGestureRightKey = @"YTMACE.Preference.Music.GestureRight";

typedef NS_ENUM(NSInteger, YTMACEGestureAction) {
    YTMACEGestureNone = 0,
    YTMACEGestureBrightness = 1,
    YTMACEGestureVolume = 2,
    YTMACEGestureBoost = 3,
};

static YTMACEGestureAction YTMACEGestureForSide(BOOL right) {
    return (YTMACEGestureAction)[YTMACEPreferenceObject(right ? YTMACEGestureRightKey : YTMACEGestureLeftKey) integerValue];
}

BOOL YTMACEMusicBoostGestureOn(void) {
    return YTMACEGestureForSide(NO) == YTMACEGestureBoost || YTMACEGestureForSide(YES) == YTMACEGestureBoost;
}

static UIView *YTMACEGestureFindView(UIView *root, NSString *name) {
    Class cls = NSClassFromString(name);
    if (cls == Nil || root == nil) return nil;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    while (stack.count) {
        UIView *v = stack.firstObject;
        [stack removeObjectAtIndex:0];
        if ([v isKindOfClass:cls]) return v;
        [stack addObjectsFromArray:v.subviews];
    }
    return nil;
}

void YTMACEMusicSaveCover(void);

@interface YTMACEMusicGestures : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIView *watchView;
@property (nonatomic, strong) UIPanGestureRecognizer *pan;
@property (nonatomic, strong) UILongPressGestureRecognizer *press;
@property (nonatomic, strong) MPVolumeView *volumeView;
@property (nonatomic, strong) UIVisualEffectView *indicator;
@property (nonatomic, strong) UIImageView *icon;
@property (nonatomic, strong) UIView *track;
@property (nonatomic, strong) UIView *fill;
@property (nonatomic, strong) UILabel *label;
@property (nonatomic) YTMACEGestureAction action;
@property (nonatomic) CGFloat startValue;
@end

@implementation YTMACEMusicGestures

- (instancetype)initWithWatchView:(UIView *)watchView {
    if ((self = [super init])) {
        _watchView = watchView;
        _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(panned:)];
        _pan.delegate = self;
        _pan.maximumNumberOfTouches = 1;
        [watchView addGestureRecognizer:_pan];
        // Hold the artwork to save the cover.
        _press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
        _press.delegate = self;
        _press.minimumPressDuration = 0.5;
        [watchView addGestureRecognizer:_press];
        // Sets the phone's volume; kept out of sight.
        _volumeView = [[MPVolumeView alloc] initWithFrame:CGRectMake(-1000, -1000, 10, 10)];
        _volumeView.alpha = 0.01;
        [watchView addSubview:_volumeView];
    }
    return self;
}

- (BOOL)expanded {
    UIView *watch = self.watchView;
    return [watch respondsToSelector:@selector(isExpanded)] && ((BOOL (*)(id, SEL))objc_msgSend)(watch, @selector(isExpanded));
}

// The artwork or video, between the top buttons and the song title.
- (CGRect)gestureArea {
    UIView *watch = self.watchView;
    CGFloat height = CGRectGetHeight(watch.bounds);
    CGFloat top = watch.safeAreaInsets.top + 60.0;
    CGFloat bottom = height * 0.55;
    UIView *controls = YTMACEGestureFindView(watch, @"YTMPlayerControlsView");
    if (controls.window != nil) {
        CGRect frame = [controls convertRect:controls.bounds toView:watch];
        // The title and action buttons sit above the controls.
        bottom = MIN(bottom, CGRectGetMinY(frame) - 150.0);
    }
    if (bottom <= top + 80.0) bottom = top + 80.0;
    return CGRectMake(0, top, CGRectGetWidth(watch.bounds), bottom - top);
}

- (YTMACEGestureAction)actionAtPoint:(CGPoint)point {
    CGRect area = [self gestureArea];
    if (!CGRectContainsPoint(area, point)) return YTMACEGestureNone;
    CGFloat edge = CGRectGetWidth(area) * 0.3;
    if (point.x < CGRectGetMinX(area) + edge) return YTMACEGestureForSide(NO);
    if (point.x > CGRectGetMaxX(area) - edge) return YTMACEGestureForSide(YES);
    return YTMACEGestureNone;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    if (recognizer == self.press) {
        if (![self expanded] || !YTMACEFeatureEnabled(@"YTMACE.Preference.Music.SaveCover")) return NO;
        return CGRectContainsPoint([self gestureArea], [self.press locationInView:self.watchView]);
    }
    if (recognizer != self.pan || ![self expanded]) return NO;
    CGPoint velocity = [self.pan velocityInView:self.watchView];
    if (fabs(velocity.y) < fabs(velocity.x) * 1.2) return NO;
    CGPoint start = [self.pan locationInView:self.watchView];
    CGPoint moved = [self.pan translationInView:self.watchView];
    start.x -= moved.x;
    start.y -= moved.y;
    self.action = [self actionAtPoint:start];
    YTMACEDebugLog(@"gestures", @"begin? start=%@ area=%@ action=%ld expanded=%d", NSStringFromCGPoint(start),
                      NSStringFromCGRect([self gestureArea]), (long)self.action, [self expanded]);
    return self.action != YTMACEGestureNone;
}

// Music's own pans (swipe down to close, the tabs) wait for this one to fail,
// which it does at once outside the edges.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer
    shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
    return recognizer == self.pan && [other isKindOfClass:UIPanGestureRecognizer.class];
}

- (void)held:(UILongPressGestureRecognizer *)press {
    if (press.state != UIGestureRecognizerStateBegan) return;
    UIViewController *host = nil;
    for (UIResponder *r = self.watchView; r != nil; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) { host = (UIViewController *)r; break; }
    }
    while (host.presentedViewController != nil) host = host.presentedViewController;
    if (host == nil) return;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:YTMACELocalized(@"Save Cover") style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) { YTMACEMusicSaveCover(); }]];
    [sheet addAction:[UIAlertAction actionWithTitle:YTMACELocalized(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    CGPoint point = [press locationInView:self.watchView];
    sheet.popoverPresentationController.sourceView = self.watchView;
    sheet.popoverPresentationController.sourceRect = CGRectMake(point.x, point.y, 1, 1);
    [host presentViewController:sheet animated:YES completion:nil];
}

- (UISlider *)systemSlider {
    for (UIView *sub in self.volumeView.subviews) {
        if ([sub isKindOfClass:UISlider.class]) return (UISlider *)sub;
    }
    return nil;
}

- (CGFloat)maxValue {
    return self.action == YTMACEGestureBoost ? (CGFloat)YTMACEYouTubeVolumeMax() : 1.0;
}

- (CGFloat)currentValue {
    switch (self.action) {
        case YTMACEGestureBrightness: return (self.watchView.window.windowScene.screen ?: UIScreen.mainScreen).brightness;
        case YTMACEGestureVolume: return self.systemSlider.value;
        case YTMACEGestureBoost: return (CGFloat)YTMACEYouTubeVolume();
        default: return 0.0;
    }
}

- (void)setValue:(CGFloat)value {
    value = MIN([self maxValue], MAX(0.0, value));
    switch (self.action) {
        case YTMACEGestureBrightness:
            (self.watchView.window.windowScene.screen ?: UIScreen.mainScreen).brightness = value;
            break;
        case YTMACEGestureVolume: {
            UISlider *slider = self.systemSlider;
            slider.value = (float)value;
            [slider sendActionsForControlEvents:UIControlEventValueChanged];
            break;
        }
        case YTMACEGestureBoost:
            YTMACESetYouTubeVolume(value);
            break;
        default:
            break;
    }
    [self showValue:value];
}

- (void)panned:(UIPanGestureRecognizer *)pan {
    UIView *watch = self.watchView;
    switch (pan.state) {
        case UIGestureRecognizerStateBegan:
            self.startValue = [self currentValue];
            [self showValue:self.startValue];
            break;
        case UIGestureRecognizerStateChanged: {
            CGFloat height = MAX(200.0, CGRectGetHeight([self gestureArea]));
            // A swipe the height of the artwork goes across the whole range.
            CGFloat delta = -[pan translationInView:watch].y / height * [self maxValue];
            [self setValue:self.startValue + delta];
            break;
        }
        default:
            [UIView animateWithDuration:0.25 delay:0.6 options:0 animations:^{ self.indicator.alpha = 0.0; } completion:nil];
            YTMACEDebugLog(@"gestures", @"action %ld ended at %.2f", (long)self.action, [self currentValue]);
            break;
    }
}

- (void)buildIndicator {
    if (self.indicator != nil) return;
    UIVisualEffectView *indicator = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
    indicator.layer.cornerRadius = 18.0;
    indicator.clipsToBounds = YES;
    indicator.userInteractionEnabled = NO;
    UIImageView *icon = [UIImageView new];
    icon.tintColor = UIColor.whiteColor;
    icon.contentMode = UIViewContentModeScaleAspectFit;
    UIView *track = [UIView new];
    track.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.25];
    track.layer.cornerRadius = 2.0;
    UIView *fill = [UIView new];
    fill.backgroundColor = UIColor.whiteColor;
    fill.layer.cornerRadius = 2.0;
    [track addSubview:fill];
    UILabel *label = [UILabel new];
    label.font = [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightSemibold];
    label.textColor = UIColor.whiteColor;
    label.textAlignment = NSTextAlignmentRight;
    [indicator.contentView addSubview:icon];
    [indicator.contentView addSubview:track];
    [indicator.contentView addSubview:label];
    self.indicator = indicator;
    self.icon = icon;
    self.track = track;
    self.fill = fill;
    self.label = label;
}

- (void)showValue:(CGFloat)value {
    [self buildIndicator];
    UIView *watch = self.watchView;
    if (self.indicator.superview != watch) [watch addSubview:self.indicator];
    [watch bringSubviewToFront:self.indicator];
    CGFloat width = 190.0, height = 36.0;
    self.indicator.frame = CGRectMake((CGRectGetWidth(watch.bounds) - width) / 2.0,
                                      CGRectGetMinY([self gestureArea]) + 8.0, width, height);
    self.icon.frame = CGRectMake(12.0, 9.0, 18.0, 18.0);
    self.label.frame = CGRectMake(width - 52.0, 0, 42.0, height);
    self.track.frame = CGRectMake(38.0, height / 2.0 - 2.0, width - 38.0 - 58.0, 4.0);
    CGFloat max = [self maxValue];
    // Boost shows its 100% point at the start of the red part.
    self.fill.frame = CGRectMake(0, 0, CGRectGetWidth(self.track.bounds) * MIN(1.0, value / max), 4.0);
    BOOL boosted = self.action == YTMACEGestureBoost && value > 1.001;
    self.fill.backgroundColor = boosted ? UIColor.systemRedColor : UIColor.whiteColor;
    NSString *symbol = self.action == YTMACEGestureBrightness ? @"sun.max.fill"
        : (value <= 0.001 ? @"speaker.slash.fill" : (boosted ? @"speaker.wave.3.fill" : @"speaker.wave.2.fill"));
    self.icon.image = [UIImage systemImageNamed:symbol];
    self.label.text = [NSString stringWithFormat:@"%.0f%%", value * 100.0];
    self.indicator.alpha = 1.0;
}

@end

static const void *YTMACEMusicGesturesKey = &YTMACEMusicGesturesKey;

static IMP OriginalWatchMoveToWindow;
static void YTMACEWatchMoveToWindow(UIView *self, SEL _cmd) {
    if (OriginalWatchMoveToWindow != NULL) ((void (*)(id, SEL))OriginalWatchMoveToWindow)(self, _cmd);
    if (self.window == nil || objc_getAssociatedObject(self, YTMACEMusicGesturesKey) != nil) return;
    YTMACEMusicGestures *gestures = [[YTMACEMusicGestures alloc] initWithWatchView:self];
    objc_setAssociatedObject(self, YTMACEMusicGesturesKey, gestures, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void YTMACEInstallMusicGestureHooks(void) {
    BOOL ok = YTMACEInstallInstanceHook(@"YTMWatchView", @"didMoveToWindow",
                                        (IMP)YTMACEWatchMoveToWindow, &OriginalWatchMoveToWindow);
    YTMACEDownloadLog(@"music", @"gesture hooks=%d", ok);
}
