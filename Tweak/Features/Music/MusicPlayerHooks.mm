#import "../../YTMACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadLog.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

// Player and Premium features for YouTube Music 9.49.

NSString * const YTMACEAVSwitchKey = @"YTMACE.Preference.Music.AVSwitch";
NSString * const YTMACESkipWarningKey = @"YTMACE.Preference.Music.SkipContentWarning";
NSString * const YTMACENoAutoRadioKey = @"YTMACE.Preference.Music.NoAutoRadio";
NSString * const YTMACENoStickyHeadersKey = @"YTMACE.Preference.Music.NoStickyHeaders";
static NSString * const YTMACEPromptsKey = @"YTMACE.Preference.Ads.PremiumPromosHidden";

static NSMutableArray<NSString *> *YTMACEMissingHooks;

static void YTMACENoteHook(BOOL ok, NSString *cls, NSString *sel) {
    if (ok) return;
    if (YTMACEMissingHooks == nil) YTMACEMissingHooks = [NSMutableArray array];
    [YTMACEMissingHooks addObject:[NSString stringWithFormat:@"%@ %@", cls, sel]];
}

// BOOL getter that returns `value` while `key` is on.
static void YTMACEHookBool(NSString *cls, NSString *sel, NSString *key, BOOL value) {
    IMP *original = (IMP *)calloc(1, sizeof(IMP));
    SEL selector = NSSelectorFromString(sel);
    IMP imp = imp_implementationWithBlock(^BOOL(id self) {
        if (YTMACEFeatureEnabled(key)) return value;
        return *original != NULL && ((BOOL (*)(id, SEL))*original)(self, selector);
    });
    YTMACENoteHook(YTMACEInstallInstanceHook(cls, sel, imp, original), cls, sel);
}

// BOOL setter that stores `value` while `key` is on.
__attribute__((unused)) static void YTMACEHookBoolSetter(NSString *cls, NSString *sel, NSString *key, BOOL value) {
    IMP *original = (IMP *)calloc(1, sizeof(IMP));
    SEL selector = NSSelectorFromString(sel);
    IMP imp = imp_implementationWithBlock(^(id self, BOOL incoming) {
        if (YTMACEFeatureEnabled(key)) incoming = value;
        if (*original != NULL) ((void (*)(id, SEL, BOOL))*original)(self, selector, incoming);
    });
    YTMACENoteHook(YTMACEInstallInstanceHook(cls, sel, imp, original), cls, sel);
}

// Method that does nothing while `key` is on. Arguments are passed through
// untouched otherwise (pointer-sized arguments only).
static void YTMACEHookSkip(NSString *cls, NSString *sel, NSString *key) {
    IMP *original = (IMP *)calloc(1, sizeof(IMP));
    SEL selector = NSSelectorFromString(sel);
    IMP imp = imp_implementationWithBlock(^(id self, void *a, void *b, void *c, void *d, void *e) {
        if (YTMACEFeatureEnabled(key)) return;
        if (*original != NULL)
            ((void (*)(id, SEL, void *, void *, void *, void *, void *))*original)(self, selector, a, b, c, d, e);
    });
    YTMACENoteHook(YTMACEInstallInstanceHook(cls, sel, imp, original), cls, sel);
}

// Only plain content warnings are confirmed: never paid offers, trailers,
// rentals or age verification, which go through the same dialogs.
static BOOL YTMACEIsPlainContentWarning(id controller) {
    Ivar ivar = class_getInstanceVariable([controller class], "_userActionRequest");
    id request = ivar ? object_getIvar(controller, ivar) : nil;
    SEL statusGetter = NSSelectorFromString(@"playabilityStatus");
    id status = [request respondsToSelector:statusGetter] ? ((id (*)(id, SEL))objc_msgSend)(request, statusGetter) : nil;
    if (status == nil) return NO;
    SEL rental = NSSelectorFromString(@"isOfflineRentalActivated");
    if ([request respondsToSelector:rental] && ((BOOL (*)(id, SEL))objc_msgSend)(request, rental)) return NO;
    for (NSString *name in @[@"isAgeVerificationRequired", @"isKoreanAgeVerificationRequired",
                             @"isModernDialogAgeVerificationUseCase"]) {
        SEL selector = NSSelectorFromString(name);
        if ([status respondsToSelector:selector] && ((BOOL (*)(id, SEL))objc_msgSend)(status, selector)) return NO;
    }
    id screen = [status respondsToSelector:NSSelectorFromString(@"errorScreen")]
        ? ((id (*)(id, SEL))objc_msgSend)(status, NSSelectorFromString(@"errorScreen")) : nil;
    for (NSString *name in @[@"hasPlayerLegacyDesktopYpcOfferRenderer", @"hasYpcTrailerRenderer",
                             @"hasPlayerKavRenderer"]) {
        SEL selector = NSSelectorFromString(name);
        if ([screen respondsToSelector:selector] && ((BOOL (*)(id, SEL))objc_msgSend)(screen, selector)) return NO;
    }
    int code = [status respondsToSelector:@selector(status)] ? ((int (*)(id, SEL))objc_msgSend)(status, @selector(status)) : -1;
    NSString *title = [status respondsToSelector:NSSelectorFromString(@"reasonTitle")]
        ? ((id (*)(id, SEL))objc_msgSend)(status, NSSelectorFromString(@"reasonTitle")) : nil;
    YTMACEDownloadLog(@"music", @"content warning status=%d title=%@", code, title);
    return YES;
}

// Content warnings: answer "play anyway" instead of showing the dialog.
static void YTMACEHookAutoConfirm(NSString *sel, NSString *confirm) {
    NSString *cls = @"YTPlayabilityResolutionUserActionUIControllerImpl";
    IMP *original = (IMP *)calloc(1, sizeof(IMP));
    SEL selector = NSSelectorFromString(sel);
    SEL confirmSelector = NSSelectorFromString(confirm);
    IMP imp = imp_implementationWithBlock(^(id self) {
        if (YTMACEFeatureEnabled(YTMACESkipWarningKey) && [self respondsToSelector:confirmSelector] &&
            YTMACEIsPlainContentWarning(self)) {
            YTMACEDownloadLog(@"music", @"content warning skipped via %@", confirm);
            ((void (*)(id, SEL))objc_msgSend)(self, confirmSelector);
            return;
        }
        if (*original != NULL) ((void (*)(id, SEL))*original)(self, selector);
    });
    YTMACENoteHook(YTMACEInstallInstanceHook(cls, sel, imp, original), cls, sel);
}

// The partly-disabled audio/video switch shows a Premium prompt; toggle instead.
static IMP OriginalPartialAVTap;
static void YTMACEPartialAVTap(id self, SEL _cmd) {
    SEL toggle = NSSelectorFromString(@"toggleAudioVideoMode");
    if (YTMACEFeatureEnabled(YTMACEAVSwitchKey) && [self respondsToSelector:toggle]) {
        ((void (*)(id, SEL))objc_msgSend)(self, toggle);
        return;
    }
    if (OriginalPartialAVTap != NULL) ((void (*)(id, SEL))OriginalPartialAVTap)(self, _cmd);
}

static UIView *YTMACEFindSleepButton(UIView *root) {
    Class controls = NSClassFromString(@"YTMPlayerControlsView");
    SEL getter = NSSelectorFromString(@"sleepTimerButton");
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    while (queue.count > 0) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (controls != Nil && [view isKindOfClass:controls] && [view respondsToSelector:getter]) {
            return ((id (*)(id, SEL))objc_msgSend)(view, getter);
        }
        [queue addObjectsFromArray:view.subviews];
    }
    return nil;
}

static IMP OriginalSleepTap;
static void YTMACESleepTap(UIViewController *self, SEL _cmd) {
    if (YTMACEFeatureEnabled(YTMACESleepTimerKey)) {
        YTMACEPresentSleepTimerFromView(YTMACEFindSleepButton(self.view) ?: self.view);
        return;
    }
    if (OriginalSleepTap != NULL) ((void (*)(id, SEL))OriginalSleepTap)(self, _cmd);
}

// Hold previous or next to skip back or forward.
NSString * const YTMACEHoldSeekKey = @"YTMACE.Preference.Music.HoldSeekSeconds";
static const void *YTMACEHoldSeekAttached = &YTMACEHoldSeekAttached;

static NSInteger YTMACEHoldSeekSeconds(void) {
    NSInteger seconds = [YTMACEPreferenceObject(YTMACEHoldSeekKey) integerValue];
    return seconds == 5 || seconds == 10 || seconds == 15 || seconds == 30 ? seconds : 0;
}

// Uses Music's own seek actions on the now playing screen; the jump length
// comes from the config hooks below.
static void YTMACEHoldSeek(UIView *button, NSInteger direction) {
    SEL action = NSSelectorFromString(direction > 0 ? @"didTapSeekForwardButton" : @"didTapSeekBackwardButton");
    Class nowPlaying = NSClassFromString(@"YTMNowPlayingViewController");
    for (UIResponder *r = button; r != nil; r = r.nextResponder) {
        if (nowPlaying != Nil && [r isKindOfClass:nowPlaying] && [r respondsToSelector:action]) {
            ((void (*)(id, SEL))objc_msgSend)(r, action);
            YTMACEDebugLog(@"music", @"hold seek %+ld", (long)(direction * YTMACEHoldSeekSeconds()));
            return;
        }
    }
    YTMACEDownloadLog(@"music", @"hold seek: no now playing controller");
}

// Seek buttons: tapping previous/next seeks, holding changes song.
NSString * const YTMACESeekButtonsKey = @"YTMACE.Preference.Music.SeekButtonSeconds";
static const void *YTMACESeekButtonsAttached = &YTMACESeekButtonsAttached;
static BOOL YTMACESeekButtonBypass;

static NSInteger YTMACESeekButtonSeconds(void) {
    NSInteger seconds = [YTMACEPreferenceObject(YTMACESeekButtonsKey) integerValue];
    return seconds == 5 || seconds == 10 || seconds == 15 || seconds == 30 ? seconds : 0;
}

static NSInteger YTMACEConfiguredSeekSeconds(void) {
    if (YTMACESeekButtonSeconds() > 0) return YTMACESeekButtonSeconds();
    return YTMACEHoldSeekSeconds();
}

static IMP OriginalSeekForwardTime, OriginalSeekBackwardTime;
static NSInteger YTMACESeekForwardTime(id self, SEL _cmd) {
    if (YTMACEConfiguredSeekSeconds() > 0) return YTMACEConfiguredSeekSeconds();
    return OriginalSeekForwardTime ? ((NSInteger (*)(id, SEL))OriginalSeekForwardTime)(self, _cmd) : 10;
}
static NSInteger YTMACESeekBackwardTime(id self, SEL _cmd) {
    if (YTMACEConfiguredSeekSeconds() > 0) return YTMACEConfiguredSeekSeconds();
    return OriginalSeekBackwardTime ? ((NSInteger (*)(id, SEL))OriginalSeekBackwardTime)(self, _cmd) : 10;
}

@interface YTMACEHoldSeekTarget : NSObject
@property(nonatomic) NSInteger direction;
@property(nonatomic, weak) UIView *button;
@property(nonatomic, strong) NSTimer *timer;
@end

@implementation YTMACEHoldSeekTarget
- (void)held:(UILongPressGestureRecognizer *)gesture {
    if (YTMACESeekButtonSeconds() > 0) return;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        YTMACEHoldSeek(self.button, self.direction);
        __weak YTMACEHoldSeekTarget *weakSelf = self;
        self.timer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(__unused NSTimer *t) {
            YTMACEHoldSeekTarget *strongSelf = weakSelf;
            if (strongSelf != nil) YTMACEHoldSeek(strongSelf.button, strongSelf.direction);
        }];
    } else if (gesture.state != UIGestureRecognizerStateChanged) {
        [self.timer invalidate];
        self.timer = nil;
    }
}
@end

static void YTMACEAttachHoldSeek(UIView *button, NSInteger direction) {
    if (![button isKindOfClass:UIView.class] || objc_getAssociatedObject(button, YTMACEHoldSeekAttached)) return;
    YTMACEHoldSeekTarget *target = [YTMACEHoldSeekTarget new];
    target.direction = direction;
    target.button = button;
    UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc] initWithTarget:target
                                                                                       action:@selector(held:)];
    press.minimumPressDuration = 0.4;
    [button addGestureRecognizer:press];
    // The recognizer holds its target weakly; keep it alive with the button.
    objc_setAssociatedObject(button, YTMACEHoldSeekAttached, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Taps on previous/next become seeks while seek buttons are on; the hold
// gesture below calls through with the bypass set to change song instead.
static IMP OriginalTapPrev, OriginalTapNext;
static void YTMACETapPrev(id self, SEL _cmd) {
    if (YTMACESeekButtonSeconds() > 0 && !YTMACESeekButtonBypass) {
        SEL seek = NSSelectorFromString(@"didTapSeekBackwardButton");
        if ([self respondsToSelector:seek]) {
            ((void (*)(id, SEL))objc_msgSend)(self, seek);
            YTMACEDebugLog(@"music", @"seek button -%ld", (long)YTMACESeekButtonSeconds());
            return;
        }
    }
    if (OriginalTapPrev != NULL) ((void (*)(id, SEL))OriginalTapPrev)(self, _cmd);
}
static void YTMACETapNext(id self, SEL _cmd) {
    if (YTMACESeekButtonSeconds() > 0 && !YTMACESeekButtonBypass) {
        SEL seek = NSSelectorFromString(@"didTapSeekForwardButton");
        if ([self respondsToSelector:seek]) {
            ((void (*)(id, SEL))objc_msgSend)(self, seek);
            YTMACEDebugLog(@"music", @"seek button +%ld", (long)YTMACESeekButtonSeconds());
            return;
        }
    }
    if (OriginalTapNext != NULL) ((void (*)(id, SEL))OriginalTapNext)(self, _cmd);
}

@interface YTMACESeekButtonTarget : NSObject
@property(nonatomic) NSInteger direction;
@property(nonatomic, weak) UIView *button;
@end

@implementation YTMACESeekButtonTarget
- (void)held:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan || YTMACESeekButtonSeconds() == 0) return;
    SEL action = NSSelectorFromString(self.direction > 0 ? @"didTapNextButton" : @"didTapPrevButton");
    Class nowPlaying = NSClassFromString(@"YTMNowPlayingViewController");
    for (UIResponder *r = self.button; r != nil; r = r.nextResponder) {
        if (nowPlaying != Nil && [r isKindOfClass:nowPlaying] && [r respondsToSelector:action]) {
            YTMACESeekButtonBypass = YES;
            ((void (*)(id, SEL))objc_msgSend)(r, action);
            YTMACESeekButtonBypass = NO;
            YTMACEDebugLog(@"music", @"seek button hold: %@", NSStringFromSelector(action));
            return;
        }
    }
}
@end

static UIImage *YTMACESeekButtonImage(NSInteger direction, CGFloat pointSize) {
    NSString *name = [NSString stringWithFormat:@"%@.%ld", direction > 0 ? @"goforward" : @"gobackward",
                      (long)YTMACESeekButtonSeconds()];
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:pointSize
                                                                                         weight:UIImageSymbolWeightRegular];
    return [[UIImage systemImageNamed:name withConfiguration:config] imageWithTintColor:UIColor.whiteColor
                                                                          renderingMode:UIImageRenderingModeAlwaysOriginal];
}

static const void *YTMACESeekButtonImageAssociation = &YTMACESeekButtonImageAssociation;
static const void *YTMACESeekButtonOriginalImageAssociation = &YTMACESeekButtonOriginalImageAssociation;

static void YTMACEApplySeekButton(UIButton *button, NSInteger direction) {
    if (![button isKindOfClass:UIButton.class]) return;
    if (YTMACESeekButtonSeconds() == 0) {
        UIImage *original = objc_getAssociatedObject(button, YTMACESeekButtonOriginalImageAssociation);
        if (original != nil && [button imageForState:UIControlStateNormal] == objc_getAssociatedObject(button, YTMACESeekButtonImageAssociation)) {
            [button setImage:original forState:UIControlStateNormal];
        }
        return;
    }
    if (!objc_getAssociatedObject(button, YTMACESeekButtonsAttached)) {
        YTMACESeekButtonTarget *target = [YTMACESeekButtonTarget new];
        target.direction = direction;
        target.button = button;
        UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc] initWithTarget:target action:@selector(held:)];
        press.minimumPressDuration = 0.5;
        [button addGestureRecognizer:press];
        objc_setAssociatedObject(button, YTMACESeekButtonsAttached, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Music resets the icons on some state changes, so this runs every layout.
    UIImage *current = [button imageForState:UIControlStateNormal];
    UIImage *ours = objc_getAssociatedObject(button, YTMACESeekButtonImageAssociation);
    NSString *wanted = [NSString stringWithFormat:@"%ld", (long)YTMACESeekButtonSeconds()];
    if (ours == nil || ![ours.accessibilityIdentifier isEqualToString:wanted]) {
        CGFloat size = MAX(24.0, MIN(CGRectGetHeight(button.bounds), CGRectGetWidth(button.bounds)) * 0.55);
        ours = YTMACESeekButtonImage(direction, size);
        ours.accessibilityIdentifier = wanted;
        objc_setAssociatedObject(button, YTMACESeekButtonImageAssociation, ours, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (current != ours) {
        if (current != nil) objc_setAssociatedObject(button, YTMACESeekButtonOriginalImageAssociation, current, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [button setImage:ours forState:UIControlStateNormal];
        [button setImage:ours forState:UIControlStateSelected];
        [button setImage:ours forState:UIControlStateHighlighted];
    }
}

static IMP OriginalControlsLayout;
static void YTMACEControlsLayout(UIView *self, SEL _cmd) {
    if (OriginalControlsLayout != NULL) ((void (*)(id, SEL))OriginalControlsLayout)(self, _cmd);
    SEL prevSel = NSSelectorFromString(@"prevButton"), nextSel = NSSelectorFromString(@"nextButton");
    UIView *prevButton = [self respondsToSelector:prevSel] ? ((id (*)(id, SEL))objc_msgSend)(self, prevSel) : nil;
    UIView *nextButton = [self respondsToSelector:nextSel] ? ((id (*)(id, SEL))objc_msgSend)(self, nextSel) : nil;
    YTMACEApplySeekButton((UIButton *)prevButton, -1);
    YTMACEApplySeekButton((UIButton *)nextButton, 1);
    // Hold to Seek and seek buttons share the buttons; seek buttons win.
    if (YTMACEHoldSeekSeconds() == 0 || YTMACESeekButtonSeconds() > 0) return;
    SEL prev = NSSelectorFromString(@"prevButton"), next = NSSelectorFromString(@"nextButton");
    if ([self respondsToSelector:prev]) YTMACEAttachHoldSeek(((id (*)(id, SEL))objc_msgSend)(self, prev), -1);
    if ([self respondsToSelector:next]) YTMACEAttachHoldSeek(((id (*)(id, SEL))objc_msgSend)(self, next), 1);
}

// Sleep timer button in the player's top bar, left of cast / Ask Music / ⋯.
static const void *YTMACESleepButtonAssociation = &YTMACESleepButtonAssociation;

@interface YTMACESleepButtonTarget : NSObject
+ (instancetype)shared;
@end
@implementation YTMACESleepButtonTarget
+ (instancetype)shared {
    static YTMACESleepButtonTarget *target;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ target = [self new]; });
    return target;
}
- (void)tapped:(UIButton *)sender { YTMACEPresentSleepTimerFromView(sender); }

static UIViewController *YTMACEFindController(UIViewController *root, Class cls) {
    if (root == nil) return nil;
    if ([root isKindOfClass:cls]) return root;
    for (UIViewController *child in root.childViewControllers) {
        UIViewController *found = YTMACEFindController(child, cls);
        if (found != nil) return found;
    }
    return YTMACEFindController(root.presentedViewController, cls);
}

// Opens Music's own playback speed menu.
- (void)speedTapped:(UIButton *)sender {
    Class nowPlaying = NSClassFromString(@"YTMNowPlayingViewController");
    UIViewController *controller = nil;
    for (UIResponder *r = sender; r != nil && controller == nil; r = r.nextResponder) {
        if (nowPlaying != Nil && [r isKindOfClass:nowPlaying]) controller = (UIViewController *)r;
    }
    if (controller == nil && nowPlaying != Nil) controller = YTMACEFindController(sender.window.rootViewController, nowPlaying);
    SEL action = NSSelectorFromString(@"didTapPlaybackRateButton");
    if ([controller respondsToSelector:action]) ((void (*)(id, SEL))objc_msgSend)(controller, action);
    else YTMACEDownloadLog(@"music", @"speed: no now playing controller");
}
@end

static const void *YTMACESpeedButtonAssociation = &YTMACESpeedButtonAssociation;

static UIView *YTMACEHeaderView(UIView *header, NSString *name) {
    SEL getter = NSSelectorFromString(name);
    if (![header respondsToSelector:getter]) return nil;
    UIView *view = ((id (*)(id, SEL))objc_msgSend)(header, getter);
    return [view isKindOfClass:UIView.class] && !view.hidden && view.alpha > 0.01 &&
        view.superview != nil && CGRectGetWidth(view.frame) > 1.0 ? view : nil;
}

static void YTMACELayoutSpeedButton(UIView *self);
static void YTMACELayoutSleepButton(UIView *self);

static IMP OriginalHeaderLayout;
static void YTMACEMoveOffAVSwitch(UIView *self);

// Music's route controller shows the cast button again whenever devices
// change, so Hide Cast is applied on every layout too.
void YTMACEHideCastIn(UIView *view) {
    if (!YTMACEFeatureEnabled(@"YTMACE.Preference.Music.CastButtonHidden")) return;
    SEL getter = NSSelectorFromString(@"castButton");
    if (![view respondsToSelector:getter]) return;
    UIView *cast = ((id (*)(id, SEL))objc_msgSend)(view, getter);
    if (![cast isKindOfClass:UIView.class]) return;
    cast.hidden = YES;
    cast.alpha = 0.0;
    cast.userInteractionEnabled = NO;
}

static void YTMACEHeaderLayout(UIView *self, SEL _cmd) {
    if (OriginalHeaderLayout != NULL) ((void (*)(id, SEL))OriginalHeaderLayout)(self, _cmd);
    YTMACEHideCastIn(self);
    YTMACELayoutSleepButton(self);
    YTMACELayoutSpeedButton(self);
    YTMACEMoveOffAVSwitch(self);
}

static void YTMACELayoutSleepButton(UIView *self) {
    UIButton *button = objc_getAssociatedObject(self, YTMACESleepButtonAssociation);
    UIView *menu = YTMACEHeaderView(self, @"actionButton");
    if (!YTMACEFeatureEnabled(YTMACESleepTimerKey) || menu == nil) {
        button.hidden = YES;
        return;
    }
    if (button == nil) {
        button = [UIButton buttonWithType:UIButtonTypeSystem];
        UIImageSymbolConfiguration *config =
            [UIImageSymbolConfiguration configurationWithPointSize:20.0 weight:UIImageSymbolWeightMedium];
        [button setImage:[UIImage systemImageNamed:@"moon.zzz" withConfiguration:config] forState:UIControlStateNormal];
        button.tintColor = UIColor.whiteColor;
        button.accessibilityLabel = @"Sleep Timer";
        [button addTarget:YTMACESleepButtonTarget.shared action:@selector(tapped:)
         forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(self, YTMACESleepButtonAssociation, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self addSubview:button];
    }
    button.hidden = NO;
    CGFloat left = CGRectGetMinX(menu.frame);
    for (NSString *name in @[@"castButton", @"askMusicButtonView"]) {
        UIView *other = YTMACEHeaderView(self, name);
        if (other != nil && !other.hidden && other.alpha > 0.01 && CGRectGetMidY(other.frame) > CGRectGetMinY(menu.frame) &&
            CGRectGetMidY(other.frame) < CGRectGetMaxY(menu.frame)) {
            left = MIN(left, CGRectGetMinX(other.frame));
        }
    }
    const CGFloat size = MAX(CGRectGetHeight(menu.frame), 40.0);
    button.frame = CGRectMake(left - size, CGRectGetMidY(menu.frame) - size / 2.0, size, size);
    [self bringSubviewToFront:button];
}

extern id YTMACESponsorActiveController(void);

// The player view controller itself has no rate; it lives on the active
// video's rate model.
static UIViewController *YTMACEFindPlayerController(UIViewController *root, Class cls, NSUInteger depth) {
    if (root == nil || cls == Nil || depth > 12) return nil;
    if ([root isKindOfClass:cls]) return root;
    for (UIViewController *child in root.childViewControllers) {
        UIViewController *found = YTMACEFindPlayerController(child, cls, depth + 1);
        if (found != nil) return found;
    }
    return YTMACEFindPlayerController(root.presentedViewController, cls, depth + 1);
}

static double YTMACEMusicCurrentRate(void) {
    id player = YTMACESponsorActiveController();
    if (player == nil) {
        UIWindow *window = nil;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            for (UIWindow *w in ((UIWindowScene *)scene).windows) if (w.isKeyWindow) window = w;
        }
        player = YTMACEFindPlayerController(window.rootViewController, NSClassFromString(@"YTPlayerViewController"), 0);
    }
    @try {
        id video = [player respondsToSelector:NSSelectorFromString(@"activeVideo")] ? [player valueForKey:@"activeVideo"] : nil;
        SEL modelSel = NSSelectorFromString(@"activePlaybackRateModel");
        id model = [video respondsToSelector:modelSel] ? ((id (*)(id, SEL))objc_msgSend)(video, modelSel) : nil;
        SEL rateSel = NSSelectorFromString(@"activeRate");
        if ([model respondsToSelector:rateSel]) {
            float rate = ((float (*)(id, SEL))objc_msgSend)(model, rateSel);
            if (rate >= 0.25f && rate <= 5.0f) return rate;
        }
        // 8.x keeps the rate on the video itself.
        SEL videoRate = NSSelectorFromString(@"playbackRate");
        if (model == nil && [video respondsToSelector:videoRate] &&
            [video methodSignatureForSelector:videoRate].methodReturnType[0] == 'f') {
            float rate = ((float (*)(id, SEL))objc_msgSend)(video, videoRate);
            if (rate >= 0.25f && rate <= 5.0f) return rate;
        }
    } @catch (__unused id e) {}
    for (NSString *name in @[@"playbackRate", @"currentPlaybackRate"]) {
        SEL selector = NSSelectorFromString(name);
        if (![player respondsToSelector:selector]) continue;
        const char *type = [player methodSignatureForSelector:selector].methodReturnType;
        if (type[0] == 'd') return ((double (*)(id, SEL))objc_msgSend)(player, selector);
        if (type[0] == 'f') return ((float (*)(id, SEL))objc_msgSend)(player, selector);
    }
    return 1.0;
}

static NSString *YTMACEMusicRateText(double rate) {
    if (rate <= 0.0) rate = 1.0;
    NSString *text = [NSString stringWithFormat:@"%.2f", rate];
    while ([text hasSuffix:@"0"]) text = [text substringToIndex:text.length - 1];
    if ([text hasSuffix:@"."]) text = [text substringToIndex:text.length - 1];
    return [text stringByAppendingString:@"x"];
}

static void YTMACEUpdateSpeedTitle(UIButton *button) {
    NSString *title = YTMACEMusicRateText(YTMACEMusicCurrentRate());
    if (![[button titleForState:UIControlStateNormal] isEqualToString:title]) {
        [UIView performWithoutAnimation:^{
            [button setTitle:title forState:UIControlStateNormal];
            [button layoutIfNeeded];
        }];
    }
}

// Playback speed button, left of the sleep timer button (or of ⋯ when that's off).
// Shows the current speed.
static void YTMACELayoutSpeedButton(UIView *self) {
    UIButton *button = objc_getAssociatedObject(self, YTMACESpeedButtonAssociation);
    UIView *menu = YTMACEHeaderView(self, @"actionButton");
    if (!YTMACEFeatureEnabled(YTMACESpeedKey) || menu == nil) {
        button.hidden = YES;
        return;
    }
    if (button == nil) {
        button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold];
        button.titleLabel.adjustsFontSizeToFitWidth = YES;
        button.titleLabel.minimumScaleFactor = 0.7;
        [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        button.tintColor = UIColor.whiteColor;
        __weak UIButton *weakButton = button;
        NSTimer *timer = [NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) {
            UIButton *strong = weakButton;
            if (strong == nil) { [t invalidate]; return; }
            if (strong.window != nil && !strong.hidden) YTMACEUpdateSpeedTitle(strong);
        }];
        [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
        button.accessibilityLabel = @"Playback Speed";
        [button addTarget:YTMACESleepButtonTarget.shared action:@selector(speedTapped:)
         forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(self, YTMACESpeedButtonAssociation, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self addSubview:button];
    }
    button.hidden = NO;
    UIButton *sleep = objc_getAssociatedObject(self, YTMACESleepButtonAssociation);
    CGRect anchor = sleep != nil && !sleep.hidden ? sleep.frame : menu.frame;
    for (NSString *name in @[@"castButton", @"askMusicButtonView"]) {
        UIView *other = YTMACEHeaderView(self, name);
        if (other != nil && !other.hidden && other.alpha > 0.01 && CGRectGetMinX(other.frame) < CGRectGetMinX(anchor) &&
            CGRectGetMidY(other.frame) > CGRectGetMinY(menu.frame) && CGRectGetMidY(other.frame) < CGRectGetMaxY(menu.frame)) {
            anchor = other.frame;
        }
    }
    YTMACEUpdateSpeedTitle(button);
    const CGFloat size = MAX(CGRectGetHeight(menu.frame), 40.0);
    const CGFloat width = MAX(size, ceil([[button titleForState:UIControlStateNormal]
        sizeWithAttributes:@{NSFontAttributeName: button.titleLabel.font}].width) + 12.0);
    button.frame = CGRectMake(CGRectGetMinX(anchor) - width, CGRectGetMidY(menu.frame) - size / 2.0, width, size);
    [self bringSubviewToFront:button];
}

// With cast and Ask Music both showing there's no room right of the song and
// video switch, so buttons that would sit on it go left of it instead,
// after the collapse button.
static void YTMACEMoveOffAVSwitch(UIView *self) {
    UIView *pill = YTMACEHeaderView(self, @"audioVideoSwitch");
    UIView *collapse = YTMACEHeaderView(self, @"collapseButton");
    if (pill == nil || pill.hidden || pill.alpha < 0.01 || collapse == nil) return;
    CGFloat left = CGRectGetMaxX(collapse.frame) + 4.0;
    UIButton *speed = objc_getAssociatedObject(self, YTMACESpeedButtonAssociation);
    UIButton *sleep = objc_getAssociatedObject(self, YTMACESleepButtonAssociation);
    for (UIButton *button in @[speed ?: (id)NSNull.null, sleep ?: (id)NSNull.null]) {
        if (![button isKindOfClass:UIButton.class] || button.hidden) continue;
        if (CGRectGetMinX(button.frame) >= CGRectGetMaxX(pill.frame) - 2.0) continue;
        CGRect frame = button.frame;
        frame.origin.x = left;
        if (CGRectGetMaxX(frame) > CGRectGetMinX(pill.frame)) continue;
        button.frame = frame;
        left = CGRectGetMaxX(frame);
    }
}

// Made for kids songs come with a mini player rule that pauses them when the
// player is minimized; report the mode as allowed instead.
static IMP OriginalMiniplayerMode;
static int YTMACEMiniplayerMode(id self, SEL _cmd) {
    int mode = OriginalMiniplayerMode ? ((int (*)(id, SEL))OriginalMiniplayerMode)(self, _cmd) : 0;
    if (!YTMACEFeatureEnabled(@"YTMACE.Preference.Music.KidsMiniPlayer")) return mode;
    YTMACEDebugLog(@"kids", @"miniplayer mode %d -> 1", mode);
    return 1;
}

void YTMACEInstallMusicPlayerHooks(void) {
    YTMACEInstallInstanceHook(@"YTIMiniplayerRenderer", @"playbackMode",
                              (IMP)YTMACEMiniplayerMode, &OriginalMiniplayerMode);
    (void)0;
    // Music's own speed and sleep timer buttons, which are off for most accounts.
    (void)YTMACESleepTap;
    YTMACEInstallSleepTimerHooks();
    YTMACENoteHook(YTMACEInstallInstanceHook(@"YTMPlayerHeaderView", @"layoutSubviews",
        (IMP)YTMACEHeaderLayout, &OriginalHeaderLayout), @"YTMPlayerHeaderView", @"layoutSubviews");
    YTMACEInstallInstanceHook(@"YTMNowPlayingViewController", @"didTapPrevButton", (IMP)YTMACETapPrev, &OriginalTapPrev);
    YTMACEInstallInstanceHook(@"YTMNowPlayingViewController", @"didTapNextButton", (IMP)YTMACETapNext, &OriginalTapNext);
    YTMACEInstallInstanceHook(@"YTColdConfig", @"iosPlayerClientSharedConfigTransportControlsSeekForwardTime",
                              (IMP)YTMACESeekForwardTime, &OriginalSeekForwardTime);
    YTMACEInstallInstanceHook(@"YTColdConfig", @"iosPlayerClientSharedConfigTransportControlsSeekBackwardTime",
                              (IMP)YTMACESeekBackwardTime, &OriginalSeekBackwardTime);
    NSString *controls = @"YTMPlayerControlsView";
    YTMACENoteHook(YTMACEInstallInstanceHook(controls, @"layoutSubviews",
        (IMP)YTMACEControlsLayout, &OriginalControlsLayout), controls, @"layoutSubviews");

    // Audio/video switch for free accounts.
    NSString *av = @"YTMAudioVideoModeControllerInternalImpl";
    YTMACEHookBool(av, @"isAudioOnlyBlocked", YTMACEAVSwitchKey, NO);
    YTMACEHookBool(@"YTMQueueConfigImpl", @"isAudioVideoModeSupportedForNonPodcasts", YTMACEAVSwitchKey, YES);
    YTMACEHookBool(@"YTMQueueConfigImpl", @"noVideoModeEnabledForMusic", YTMACEAVSwitchKey, YES);
    YTMACENoteHook(YTMACEInstallInstanceHook(av, @"handlePartiallyDisabledAVSwitchTap",
        (IMP)YTMACEPartialAVTap, &OriginalPartialAVTap), av, @"handlePartiallyDisabledAVSwitchTap");

    // Premium prompts.
    YTMACEHookSkip(@"YTMCastSessionControllerImpl", @"showAudioCastUpsellDialog", YTMACEPromptsKey);
    YTMACEHookSkip(@"YTMAudioCastUpsellDialogController",
                   @"showAudioCastUpsellDialogWithUpsellParentResponder:", YTMACEPromptsKey);
    YTMACEHookSkip(@"YTMUpsellDialogController", @"showUpsellDialogWithUpsell:upsellParentResponder:", YTMACEPromptsKey);
    YTMACEHookSkip(@"YTMUpsellDialogController", @"showUpsellDialogWithUpsellResponderEvent:", YTMACEPromptsKey);
    YTMACEHookSkip(@"YTMUpsellDialogController",
        @"showUpsellDialogWithUpsell:videoID:toastType:upsellParentResponder:shouldDismissOnBackgroundTap:",
        YTMACEPromptsKey);

    // Content warnings.
    YTMACEHookAutoConfirm(@"showConfirmAlert", @"confirmAlertDidPressConfirm");
    YTMACEHookAutoConfirm(@"showModernDialog", @"confirmAlertDidPressConfirm");
    YTMACEHookAutoConfirm(@"showElementsInterstitialOverlay", @"overlayDidPressConfirm");

    // Stop autoplay radio when the queue ends.
    YTMACEHookBool(@"YTMQueueConfigImpl", @"autoplayEnabled", YTMACENoAutoRadioKey, NO);

    // Section headers that stay pinned while scrolling.
    YTMACEHookSkip(@"YTMInnerTubeCollectionViewController", @"updateStickySectionHeadersForModel:",
                   YTMACENoStickyHeadersKey);
    YTMACEHookBool(@"YTMFlowLayoutCollectionViewUIFormatter", @"shouldStyleStickySectionHeaders",
                   YTMACENoStickyHeadersKey, NO);

    YTMACEDownloadLog(@"music", @"player hooks missing=%@", YTMACEMissingHooks ?: @[]);
}
