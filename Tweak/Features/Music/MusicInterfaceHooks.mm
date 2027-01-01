#import "../../YTMACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../../Runtime/Localization.h"
#import "../Downloads/DownloadLog.h"

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

// Top bar and banner cleanup for YouTube Music 9.49.

NSString * const YTMACEHideCastKey = @"YTMACE.Preference.Music.CastButtonHidden";
NSString * const YTMACEHideHistoryKey = @"YTMACE.Preference.Music.HistoryButtonHidden";
static NSString * const YTMACEHideNotificationsKey = @"YTMACE.Preference.Music.NotificationsButtonHidden";
static NSString * const YTMACEHideAskMusicKey = @"YTMACE.Preference.Music.AskMusicButtonHidden";

// The bell and Ask Music are the same button class with the same ID; only the
// bell has the red unread dot.
static NSString *YTMACEActivityButtonKind(UIView *button) {
    Class activity = NSClassFromString(@"YTMNavbarActivityButton");
    if (activity == Nil || ![button isKindOfClass:activity]) return nil;
    Ivar dot = class_getInstanceVariable(button.class, "_redDotView");
    Ivar count = class_getInstanceVariable(button.class, "_unreadCountLabel");
    BOOL bell = (dot && object_getIvar(button, dot) != nil) || (count && object_getIvar(button, count) != nil);
    return bell ? YTMACEHideNotificationsKey : YTMACEHideAskMusicKey;
}
NSString * const YTMACEHideChipsKey = @"YTMACE.Preference.Music.FilterChipsHidden";
static NSString * const YTMACEPromptsKey = @"YTMACE.Preference.Ads.PremiumPromosHidden";

static void YTMACEAddLibraryDownloadsButton(UIView *bar);

static IMP OriginalAddHistory;
static void YTMACEAddHistory(id self, SEL _cmd) {
    if (!YTMACEFeatureEnabled(YTMACEHideHistoryKey) && OriginalAddHistory != NULL)
        ((void (*)(id, SEL))OriginalAddHistory)(self, _cmd);
    // The Library page is the one that gets History; the Downloads button
    // goes beside it (even when History itself is hidden).
    SEL barGetter = NSSelectorFromString(@"navigationBarView");
    UIView *bar = [self respondsToSelector:barGetter] ? ((id (*)(id, SEL))objc_msgSend)(self, barGetter) : nil;
    if ([bar isKindOfClass:UIView.class]) YTMACEAddLibraryDownloadsButton(bar);
}

static void YTMACEHideView(UIView *view);

static IMP OriginalInnerTubeLayout;
static void YTMACEInnerTubeLayout(UIViewController *self, SEL _cmd) {
    if (OriginalInnerTubeLayout != NULL) ((void (*)(id, SEL))OriginalInnerTubeLayout)(self, _cmd);
    if (!YTMACEFeatureEnabled(YTMACEHideHistoryKey)) return;
    SEL getter = NSSelectorFromString(@"navigationBarHistoryButton");
    if ([self respondsToSelector:getter]) YTMACEHideView(((id (*)(id, SEL))objc_msgSend)(self, getter));
}

static IMP OriginalHeaderHistory;
static void YTMACEHeaderHistory(id self, SEL _cmd, UIView *button) {
    if (OriginalHeaderHistory != NULL) ((void (*)(id, SEL, id))OriginalHeaderHistory)(self, _cmd, button);
    if (YTMACEFeatureEnabled(YTMACEHideHistoryKey)) YTMACEHideView(button);
}

static BOOL YTMACEIsHistoryButton(UIView *button) {
    if (![button isKindOfClass:UIControl.class]) return NO;
    UIControl *control = (UIControl *)button;
    for (id target in control.allTargets) {
        for (NSString *action in [control actionsForTarget:target forControlEvent:UIControlEventTouchUpInside]) {
            if ([action rangeOfString:@"History" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
        }
    }
    NSString *ident = control.accessibilityIdentifier ?: @"";
    return [ident rangeOfString:@"history" options:NSCaseInsensitiveSearch].location != NSNotFound;
}

// Downloads button in the Library top bar (the only page with History),
// opening YTMACE's downloads.
@interface YTMACELibraryDownloadsTarget : NSObject
+ (instancetype)shared;
- (void)tapped:(id)sender;
@end
@implementation YTMACELibraryDownloadsTarget
+ (instancetype)shared {
    static YTMACELibraryDownloadsTarget *target;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ target = [self new]; });
    return target;
}
- (void)tapped:(id)sender {
    YTMACEPresentMusicDownloads(nil);
}
@end

static const void *YTMACELibraryDownloadsAssociation = &YTMACELibraryDownloadsAssociation;

static UIButton *YTMACEMakeLibraryDownloadsButton(void) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:20.0 weight:UIImageSymbolWeightRegular];
    [button setImage:[UIImage systemImageNamed:@"arrow.down.circle" withConfiguration:config] forState:UIControlStateNormal];
    button.tintColor = UIColor.whiteColor;
    button.accessibilityLabel = YTMACELocalized(@"Downloaded");
    button.accessibilityIdentifier = @"ytmace.library.downloads";
    button.frame = CGRectMake(0, 0, 40.0, 40.0);
    [button addTarget:YTMACELibraryDownloadsTarget.shared action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
    return button;
}

static IMP OriginalAddRight;

// The bar's right buttons are rebuilt on every chip change; the Downloads
// settings button coming back (or not) decides the embedded list.
static BOOL YTMACEBarHasOfflineButton(UIView *view) {
    if (view.hidden || view.alpha < 0.01) return NO;
    if ([view.accessibilityIdentifier isEqualToString:@"id.navigation.offlinesettings.button"]) return view.window != nil;
    for (UIView *sub in view.subviews) if (YTMACEBarHasOfflineButton(sub)) return YES;
    return NO;
}

static IMP OriginalResetRight;
static void YTMACEResetRight(UIView *self, SEL _cmd) {
    if (OriginalResetRight != NULL) ((void (*)(id, SEL))OriginalResetRight)(self, _cmd);
    [self setNeedsLayout]; // clears the glass of the buttons that just left
    // The button can be added back right after a reset, so check a bit later.
    __weak UIView *weakBar = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *bar = weakBar;
        if (bar == nil) return;
        BOOL present = YTMACEBarHasOfflineButton(bar);
        YTMACESetLibraryDownloadsShown(bar, present);
    });
}

// Music rebuilds the bar's buttons when the page comes back, so the button is
// added again unless it's still in this bar.
static void YTMACEAddLibraryDownloadsButton(UIView *bar) {
    // Downloads now show in Music's own Downloads chip instead.
    if (YES || !YTMACEDownloadsEnabled() || OriginalAddRight == NULL) return;
    UIButton *existing = objc_getAssociatedObject(bar, YTMACELibraryDownloadsAssociation);
    if (existing != nil && existing.superview != nil && [existing isDescendantOfView:bar]) return;
    UIButton *downloads = YTMACEMakeLibraryDownloadsButton();
    objc_setAssociatedObject(bar, YTMACELibraryDownloadsAssociation, downloads, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ((void (*)(id, SEL, id))OriginalAddRight)(bar, @selector(addRightButton:), downloads);
    YTMACEDebugLog(@"music", @"library downloads button added");
}

static void YTMACEAddRight(id self, SEL _cmd, UIView *button) {
    if ([button.accessibilityIdentifier isEqualToString:@"id.navigation.offlinesettings.button"]) {
        ((void (*)(id, SEL, id))OriginalAddRight)(self, _cmd, button);
        YTMACESetLibraryDownloadsShown(self, YES);
        return;
    }
    NSString *activityKey = YTMACEActivityButtonKind(button);
    if (activityKey != nil && YTMACEFeatureEnabled(activityKey)) return;
    if (YTMACEIsHistoryButton(button)) {
        if (!YTMACEFeatureEnabled(YTMACEHideHistoryKey)) ((void (*)(id, SEL, id))OriginalAddRight)(self, _cmd, button);
        YTMACEAddLibraryDownloadsButton(self);
        return;
    }
    YTMACEDebugLog(@"music", @"navbar button %@ id=%@ label=%@ history=%d", NSStringFromClass(button.class),
                   button.accessibilityIdentifier, button.accessibilityLabel, YTMACEIsHistoryButton(button));
    if (YTMACEFeatureEnabled(YTMACEHideHistoryKey) && YTMACEIsHistoryButton(button)) return;
    ((void (*)(id, SEL, id))OriginalAddRight)(self, _cmd, button);
}

static void YTMACEHideView(UIView *view) {
    if (![view isKindOfClass:UIView.class]) return;
    view.hidden = YES;
    view.alpha = 0.0;
    view.userInteractionEnabled = NO;
}

static IMP OriginalRegisterRoute;
static void YTMACERegisterRoute(id self, SEL _cmd, UIView *button, id color, id responder) {
    ((void (*)(id, SEL, id, id, id))OriginalRegisterRoute)(self, _cmd, button, color, responder);
    if (YTMACEFeatureEnabled(YTMACEHideCastKey)) YTMACEHideView(button);
}

static IMP OriginalNewRoute;
static id YTMACENewRoute(id self, SEL _cmd, id color, id responder) {
    UIView *button = ((id (*)(id, SEL, id, id))OriginalNewRoute)(self, _cmd, color, responder);
    if (YTMACEFeatureEnabled(YTMACEHideCastKey)) YTMACEHideView(button);
    return button;
}

static const void *YTMACEHomeChipsAssociation = &YTMACEHomeChipsAssociation;

static BOOL YTMACEChipsAreHome(UIView *view) {
    NSNumber *cached = objc_getAssociatedObject(view, YTMACEHomeChipsAssociation);
    if (cached != nil) return cached.boolValue;
    id entry = nil;
    @try { entry = [view valueForKey:@"entry"]; } @catch (__unused id e) {}
    if (entry == nil) return NO;
    // Home's mood chips use the large translucent style; queue and library chips don't.
    BOOL home = [[entry description] containsString:@"STYLE_LARGE_TRANSLUCENT"];
    objc_setAssociatedObject(view, YTMACEHomeChipsAssociation, @(home), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return home;
}

static IMP OriginalSetChipsEntry;
static void YTMACESetChipsEntry(UIView *self, SEL _cmd, id entry) {
    objc_setAssociatedObject(self, YTMACEHomeChipsAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ((void (*)(id, SEL, id))OriginalSetChipsEntry)(self, _cmd, entry);
}

static IMP OriginalChipsLayout;
static void YTMACEChipsLayout(UIView *self, SEL _cmd) {
    if (OriginalChipsLayout != NULL) ((void (*)(id, SEL))OriginalChipsLayout)(self, _cmd);
    if (YTMACEFeatureEnabled(YTMACEHideChipsKey) && YTMACEChipsAreHome(self)) YTMACEHideView(self);
}

static IMP OriginalPromoLoad;
static void YTMACEPromoLoad(UIView *self, SEL _cmd, id model) {
    ((void (*)(id, SEL, id))OriginalPromoLoad)(self, _cmd, model);
    if (YTMACEFeatureEnabled(YTMACEPromptsKey)) YTMACEHideView(self);
}

// With the glass tab bar, Music's gray content background shows as a band
// behind the floating bar; match the page black and drop the separator line.
static IMP OriginalContentLayout;
extern "C" void YTMACEDuoContentLayout(UIView *content);

static void YTMACEContentLayout(UIView *self, SEL _cmd) {
    if (OriginalContentLayout != NULL) ((void (*)(id, SEL))OriginalContentLayout)(self, _cmd);
    YTMACEDuoContentLayout(self);
    if (!YTMACETabBarOwnGlass()) return;
    if (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark) self.backgroundColor = UIColor.blackColor;
    // Let pages run under the floating glass bar instead of stopping above it.
    Class browse = NSClassFromString(@"YTMBrowseContainerView");
    for (UIView *child in self.subviews) {
        if (browse == Nil || ![child isKindOfClass:browse]) continue;
        CGRect frame = child.frame;
        if (CGRectGetMaxY(frame) < CGRectGetHeight(self.bounds)) {
            frame.size.height = CGRectGetHeight(self.bounds) - CGRectGetMinY(frame);
            child.frame = frame;
        }
    }
    Class pivot = NSClassFromString(@"YTPivotBarView");
    for (UIView *child in self.subviews) {
        if (pivot == Nil || ![child isKindOfClass:pivot]) continue;
        for (UIView *line in child.subviews) {
            if (line.class == UIView.class && CGRectGetHeight(line.frame) <= 1.0 && line.subviews.count == 0) line.hidden = YES;
        }
    }
}

// Music's tab items play a Material ink ripple on tap, which clashes with
// the glass tab bar's own highlight.
static IMP OriginalPivotItemLayout;
static void YTMACEPivotItemLayout(UIView *self, SEL _cmd) {
    if (OriginalPivotItemLayout != NULL) ((void (*)(id, SEL))OriginalPivotItemLayout)(self, _cmd);
    if (!YTMACETabBarOwnGlass()) return;
    SEL getter = NSSelectorFromString(@"inkView");
    NSMutableArray<UIView *> *views = [NSMutableArray arrayWithObject:self];
    [views addObjectsFromArray:self.subviews];
    for (UIView *view in views) {
        if (![view respondsToSelector:getter]) continue;
        UIView *ink = ((id (*)(id, SEL))objc_msgSend)(view, getter);
        if ([ink isKindOfClass:UIView.class] && !ink.hidden) {
            ink.hidden = YES;
            YTMACEDebugLog(@"glass", @"tab ink hidden");
        }
    }
}

static IMP OriginalSetupInk;
static void YTMACESetupInk(UIView *self, SEL _cmd, id color) {
    if (YTMACETabBarOwnGlass()) {
        Class item = NSClassFromString(@"YTPivotBarItemView");
        for (UIView *v = self.superview; v != nil; v = v.superview) {
            if (item != Nil && [v isKindOfClass:item]) {
                YTMACEDebugLog(@"glass", @"tab ink skipped");
                return;
            }
        }
    }
    ((void (*)(id, SEL, id))OriginalSetupInk)(self, _cmd, color);
}

static BOOL YTMACEInTabBarWithGlass(UIView *view) {
    if (!YTMACETabBarOwnGlass()) return NO;
    Class pivot = NSClassFromString(@"YTPivotBarView");
    for (UIView *v = view.superview; v != nil; v = v.superview) {
        if (pivot != Nil && [v isKindOfClass:pivot]) return YES;
    }
    return NO;
}

static IMP OriginalInkBeganAnimation;
static void YTMACEInkBeganAnimation(UIView *self, SEL _cmd, CGPoint point, void (^completion)(void)) {
    if (YTMACEInTabBarWithGlass(self)) {
        if (completion) completion();
        return;
    }
    ((void (*)(id, SEL, CGPoint, id))OriginalInkBeganAnimation)(self, _cmd, point, completion);
}

static IMP OriginalInkBegan;
static void YTMACEInkBegan(UIView *self, SEL _cmd, CGPoint point, BOOL animated, void (^completion)(void)) {
    if (YTMACEInTabBarWithGlass(self)) {
        if (completion) completion();
        return;
    }
    ((void (*)(id, SEL, CGPoint, BOOL, id))OriginalInkBegan)(self, _cmd, point, animated, completion);
}

// The ripple is driven by Material touch controllers with their own gesture
// recognizer; don't let it begin inside the glass tab bar.
static IMP OriginalInkShouldBegin, OriginalRippleShouldBegin;
static BOOL YTMACETouchControllerInTabBar(id controller, UIGestureRecognizer *gesture) {
    UIView *view = gesture.view;
    if (view == nil) {
        @try { view = [controller valueForKey:@"view"]; } @catch (__unused id e) {}
    }
    if (![view isKindOfClass:UIView.class]) return NO;
    Class pivot = NSClassFromString(@"YTPivotBarView");
    if (pivot != Nil && [view isKindOfClass:pivot]) return YTMACETabBarOwnGlass();
    return YTMACEInTabBarWithGlass(view);
}
static BOOL YTMACEInkShouldBegin(id self, SEL _cmd, UIGestureRecognizer *gesture) {
    if (YTMACETouchControllerInTabBar(self, gesture)) return NO;
    return ((BOOL (*)(id, SEL, id))OriginalInkShouldBegin)(self, _cmd, gesture);
}
static BOOL YTMACERippleShouldBegin(id self, SEL _cmd, UIGestureRecognizer *gesture) {
    if (YTMACETouchControllerInTabBar(self, gesture)) return NO;
    return ((BOOL (*)(id, SEL, id))OriginalRippleShouldBegin)(self, _cmd, gesture);
}

// The gray circle on tab taps is YouTube's touch feedback view inside each
// tab item; keep it hidden under the glass tab bar.
static IMP OriginalFeedbackLayout, OriginalFeedbackSetHidden;
static void YTMACEFeedbackLayout(UIView *self, SEL _cmd) {
    if (OriginalFeedbackLayout != NULL) ((void (*)(id, SEL))OriginalFeedbackLayout)(self, _cmd);
    if (YTMACEInTabBarWithGlass(self) && !self.hidden) {
        ((void (*)(id, SEL, BOOL))OriginalFeedbackSetHidden)(self, @selector(setHidden:), YES);
    }
}
static void YTMACEFeedbackSetHidden(UIView *self, SEL _cmd, BOOL hidden) {
    if (YTMACEInTabBarWithGlass(self)) hidden = YES;
    ((void (*)(id, SEL, BOOL))OriginalFeedbackSetHidden)(self, _cmd, hidden);
}

// Pages now run under the glass bar; pad their end so the last row can
// scroll clear of it.
double YTMACEStickyInsetAdded(void) {
    return YTMACETabBarOwnGlass() ? 82.0 : 0.0;
}

static IMP OriginalStickyBottomInset;
static double YTMACEStickyBottomInset(id self, SEL _cmd) {
    double inset = OriginalStickyBottomInset ? ((double (*)(id, SEL))OriginalStickyBottomInset)(self, _cmd) : 0.0;
    return inset + YTMACEStickyInsetAdded();
}

// Mini player as a floating glass capsule above the tab bar.
static NSString * const YTMACEMiniGlassKey = @"YTMACE.Preference.Glass.MiniPlayer";
static const NSInteger YTMACEMiniGlassTag = 0x4D474C53;

static BOOL YTMACEMiniGlassOn(void) {
    return YTMACELiquidGlassAvailable() && YTMACEFeatureEnabled(YTMACEMiniGlassKey);
}

static IMP OriginalMiniSetBackground;
static void YTMACEMiniSetBackground(UIView *self, SEL _cmd, UIColor *color) {
    if (YTMACEMiniGlassOn()) color = UIColor.clearColor;
    ((void (*)(id, SEL, id))OriginalMiniSetBackground)(self, _cmd, color);
}


extern void YTMACEHideCastIn(UIView *view);

static NSHashTable<UIView *> *YTMACEMiniRoundedViews(void) {
    static NSHashTable<UIView *> *rounded;
    if (rounded == nil) rounded = [NSHashTable weakObjectsHashTable];
    return rounded;
}

static void YTMACEMiniUnroundArtwork(void) {
    NSHashTable<UIView *> *rounded = YTMACEMiniRoundedViews();
    if (rounded.count == 0) return;
    YTMACEDebugLog(@"glass", @"mini artwork unrounded %lu views", (unsigned long)rounded.count);
    for (UIView *v in rounded.allObjects) {
        v.layer.cornerRadius = 0.0;
        v.layer.masksToBounds = NO;
    }
    [rounded removeAllObjects];
}

static __weak UIView *YTMACEMiniView;

extern void YTMACERefreshBarGlass(void);
extern BOOL YTMACEBarHasGlass(UIView *bar);

// iOS draws glass from a shared layer. Letting go of the player after pulling
// it up part way can leave the glass out of it: still there, but not drawn.
// Setting the effect again puts it back.
void YTMACERefreshGlass(UIVisualEffectView *glass) {
    if (![glass isKindOfClass:UIVisualEffectView.class] || glass.effect == nil || glass.window == nil) return;
    if (glass.layer.superlayer != glass.superview.layer) return;
    [UIView performWithoutAnimation:^{
        UIVisualEffect *effect = glass.effect;
        glass.effect = nil;
        glass.effect = effect;
    }];
    YTMACEDebugLog(@"glass", @"glass drawn again in %@", NSStringFromClass(glass.superview.class));
}

// iOS blurs a scroll view's edges next to glass. The song title in the mini
// player is one small scroll view, so all of it got blurred.
static void YTMACEHideEdgeEffects(UIView *view) {
    if (![view isKindOfClass:UIScrollView.class]) return;
    for (NSString *name in @[@"topEdgeEffect", @"bottomEdgeEffect", @"leftEdgeEffect", @"rightEdgeEffect"]) {
        SEL getter = NSSelectorFromString(name);
        if (![view respondsToSelector:getter]) continue;
        id effect = ((id (*)(id, SEL))objc_msgSend)(view, getter);
        if ([effect respondsToSelector:@selector(setHidden:)])
            ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, @selector(setHidden:), YES);
    }
}

// Music fades the mini player and tab bar to 0 while the player is pulled up.
// iOS stops drawing glass at 0 and, if the player is let go early, doesn't
// start again. Under 0.01 counts as 0, so they stay just above that, too faint
// to see, and ignore touches meanwhile as a view at 0 would.
static const CGFloat YTMACEGlassFaintAlpha = 0.012;
static IMP OriginalMiniSetAlpha, OriginalBarSetAlpha, OriginalMiniPointInside, OriginalBarPointInside;

static BOOL YTMACEMiniPointInside(UIView *self, SEL _cmd, CGPoint point, UIEvent *event) {
    if (self.alpha <= YTMACEGlassFaintAlpha + 0.001) return NO;
    return ((BOOL (*)(id, SEL, CGPoint, id))OriginalMiniPointInside)(self, _cmd, point, event);
}

static BOOL YTMACEBarPointInside(UIView *self, SEL _cmd, CGPoint point, UIEvent *event) {
    if (self.alpha <= YTMACEGlassFaintAlpha + 0.001) return NO;
    return ((BOOL (*)(id, SEL, CGPoint, id))OriginalBarPointInside)(self, _cmd, point, event);
}

static void YTMACEMiniSetAlpha(UIView *self, SEL _cmd, CGFloat alpha) {
    if (alpha <= 0.0 && [self viewWithTag:YTMACEMiniGlassTag] != nil) alpha = YTMACEGlassFaintAlpha;
    ((void (*)(id, SEL, CGFloat))OriginalMiniSetAlpha)(self, _cmd, alpha);
}

static void YTMACEBarSetAlpha(UIView *self, SEL _cmd, CGFloat alpha) {
    if (alpha <= 0.0 && YTMACEBarHasGlass(self)) alpha = YTMACEGlassFaintAlpha;
    ((void (*)(id, SEL, CGFloat))OriginalBarSetAlpha)(self, _cmd, alpha);
}

static void YTMACERefreshMiniGlassSoon(void) {
    static NSUInteger latest;
    const NSUInteger request = ++latest;
    for (NSNumber *delay in @[@0.05, @0.3, @0.8]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (request != latest) return;
            YTMACERefreshGlass([YTMACEMiniView viewWithTag:YTMACEMiniGlassTag]);
            YTMACERefreshBarGlass();
        });
    }
}

// The mini player doesn't lay out in step with the artwork's animation, so
// the corners follow the player view's own size: off when it grows, and the
// mini player re-rounds them once it has shrunk back.
static IMP OriginalPlayerViewLayout;
static void YTMACEPlayerViewLayout(UIView *self, SEL _cmd) {
    if (OriginalPlayerViewLayout != NULL) ((void (*)(id, SEL))OriginalPlayerViewLayout)(self, _cmd);
    UIView *mini = YTMACEMiniView;
    if (mini != nil && YTMACEMiniGlassOn() && CGRectGetHeight(self.bounds) <= CGRectGetHeight(mini.bounds) &&
        self.layer.cornerRadius < 1.0) {
        SEL playerGetter = NSSelectorFromString(@"playerView");
        if ([mini respondsToSelector:playerGetter] && ((id (*)(id, SEL))objc_msgSend)(mini, playerGetter) == self) {
            YTMACEDebugLog(@"glass", @"mini artwork shrank, re-rounding");
            [mini setNeedsLayout];
            YTMACERefreshMiniGlassSoon();
        }
    }
    if (CGRectGetHeight(self.bounds) > 80.0 && [YTMACEMiniRoundedViews() containsObject:self]) {
        YTMACEDebugLog(@"glass", @"mini artwork player grew %@", NSStringFromCGRect(self.bounds));
        YTMACEMiniUnroundArtwork();
    }
}

static IMP OriginalMiniLayout;
static void YTMACEMiniLayout(UIView *self, SEL _cmd) {
    if (OriginalMiniLayout != NULL) ((void (*)(id, SEL))OriginalMiniLayout)(self, _cmd);
    YTMACEMiniView = self;
    YTMACEHideCastIn(self);
    UIVisualEffectView *glass = [self viewWithTag:YTMACEMiniGlassTag];
    if (!YTMACEMiniGlassOn()) {
        [glass removeFromSuperview];
        return;
    }
    if (self.backgroundColor != nil && ![self.backgroundColor isEqual:UIColor.clearColor]) {
        ((void (*)(id, SEL, id))OriginalMiniSetBackground)(self, @selector(setBackgroundColor:), UIColor.clearColor);
    }
    if (glass == nil) {
        Class effectClass = NSClassFromString(@"UIGlassEffect");
        UIVisualEffect *effect = [effectClass new];
        SEL interactive = NSSelectorFromString(@"setInteractive:");
        if ([effect respondsToSelector:interactive]) ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, interactive, YES);
        glass = [[UIVisualEffectView alloc] initWithEffect:effect];
        glass.tag = YTMACEMiniGlassTag;
        glass.userInteractionEnabled = NO;
        glass.layer.cornerCurve = kCACornerCurveContinuous;
        glass.clipsToBounds = YES;
        [self insertSubview:glass atIndex:0];
    }
    CGRect frame = CGRectInset(self.bounds, 4.0, 1.0);
    CGFloat radius = CGRectGetHeight(frame) / 2.0;
    glass.frame = frame;
    glass.layer.cornerRadius = radius;
    [self sendSubviewToBack:glass];
    // Progress line just inside the capsule's flat bottom edge.
    SEL scrubberGetter = NSSelectorFromString(@"miniPlayerProgressBar");
    UIView *scrubber = [self respondsToSelector:scrubberGetter] ? ((id (*)(id, SEL))objc_msgSend)(self, scrubberGetter) : nil;
    if ([scrubber isKindOfClass:UIView.class]) {
        scrubber.frame = CGRectMake(CGRectGetMinX(frame) + radius, CGRectGetMaxY(frame) - 5.0,
                                    CGRectGetWidth(frame) - radius * 2.0, 2.0);
        scrubber.layer.cornerRadius = 1.0;
        scrubber.clipsToBounds = YES;
    }
    SEL playerGetter = NSSelectorFromString(@"playerView");
    UIView *player = [self respondsToSelector:playerGetter] ? ((id (*)(id, SEL))objc_msgSend)(self, playerGetter) : nil;
    if ([player isKindOfClass:UIView.class]) {
        BOOL small = CGRectGetHeight(player.bounds) <= CGRectGetHeight(self.bounds);
        player.layer.cornerCurve = kCACornerCurveContinuous;
        player.layer.cornerRadius = small ? 8.0 : 0.0;
        player.layer.masksToBounds = small;
        // Music stacks several artwork-sized views here (player, image,
        // overlays), not all inside the player view; round every one while
        // mini and put them back to square when the player opens.
        NSHashTable<UIView *> *rounded = YTMACEMiniRoundedViews();
        if (small && self.window != nil) {
            CGRect art = [player convertRect:player.bounds toView:self.window];
            CGPoint corner = CGPointMake(CGRectGetMinX(art) + 1.0, CGRectGetMinY(art) + 1.0);
            NSMutableArray *stack = [NSMutableArray arrayWithObject:self.window];
            while (stack.count) {
                UIView *v = stack.lastObject; [stack removeLastObject];
                if (v.hidden || v.alpha < 0.01) continue;
                CGRect r = [v convertRect:v.bounds toView:self.window];
                if (!CGRectContainsPoint(r, corner)) continue;
                if (fabs(CGRectGetWidth(r) - CGRectGetWidth(art)) < 2.0 && fabs(CGRectGetHeight(r) - CGRectGetHeight(art)) < 2.0) {
                    v.layer.cornerCurve = kCACornerCurveContinuous;
                    v.layer.cornerRadius = 8.0;
                    v.layer.masksToBounds = YES;
                    [rounded addObject:v];
                }
                [stack addObjectsFromArray:v.subviews];
            }
        } else if (!small) {
            YTMACEMiniUnroundArtwork();
        }
        YTMACEDebugLog(@"glass", @"mini artwork %@ small=%d window=%d rounded=%lu", NSStringFromCGRect([player convertRect:player.bounds toView:self]), small, self.window != nil, (unsigned long)rounded.count);
    }
    // The queue carousel's cells draw their own copy of the artwork under the
    // player view; round those too.
    SEL carouselGetter = NSSelectorFromString(@"queueCarouselView");
    UIView *carousel = [self respondsToSelector:carouselGetter] ? ((id (*)(id, SEL))objc_msgSend)(self, carouselGetter) : nil;
    if ([carousel isKindOfClass:UIView.class]) {
        YTMACEHideEdgeEffects(carousel);
        NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithArray:carousel.subviews];
        while (stack.count) {
            UIView *v = stack.lastObject;
            [stack removeLastObject];
            YTMACEHideEdgeEffects(v);
            CGSize size = v.bounds.size;
            if (size.width >= 36.0 && size.width <= 60.0 && fabs(size.width - size.height) < 1.0) {
                v.layer.cornerCurve = kCACornerCurveContinuous;
                v.layer.cornerRadius = 8.0;
                v.layer.masksToBounds = YES;
                continue;
            }
            [stack addObjectsFromArray:v.subviews];
        }
    }
    UIView *thumb = [self respondsToSelector:@selector(thumbnailView)]
        ? ((id (*)(id, SEL))objc_msgSend)(self, @selector(thumbnailView)) : nil;
    if ([thumb isKindOfClass:UIView.class]) {
        thumb.layer.cornerRadius = 8.0;
        thumb.layer.cornerCurve = kCACornerCurveContinuous;
        thumb.clipsToBounds = YES;
    }
}

// The view Music puts behind the mini player: no gray fill or gradient while
// it's mini sized. Music recolors it on play/pause and song changes without
// a layout pass, so every color setter goes through here too. It can grow
// into the player's background, so the colors come back when it's big.
static const void *YTMACEMiniBackdropColorAssociation = &YTMACEMiniBackdropColorAssociation;
static const void *YTMACEMiniStripColorAssociation = &YTMACEMiniStripColorAssociation;
static IMP OriginalGradientSetBackground;

static const void *YTMACEMiniShadowAssociation = &YTMACEMiniShadowAssociation;

static void YTMACEApplyMiniBackdrop(UIView *self) {
    Class mini = NSClassFromString(@"YTMMiniPlayerView");
    BOOL hasMini = NO;
    for (UIView *child in self.subviews) if (mini != Nil && [child isKindOfClass:mini]) hasMini = YES;
    if (!hasMini) return;
    BOOL clear = YTMACEMiniGlassOn() && CGRectGetHeight(self.bounds) <= 100.0;
    Ivar gradientIvar = class_getInstanceVariable(self.class, "_gradientView");
    UIView *gradient = gradientIvar ? object_getIvar(self, gradientIvar) : nil;
    if ([gradient isKindOfClass:UIView.class]) gradient.hidden = clear;
    if (clear) {
        if (self.backgroundColor != nil && ![self.backgroundColor isEqual:UIColor.clearColor]) {
            objc_setAssociatedObject(self, YTMACEMiniBackdropColorAssociation, self.backgroundColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            ((void (*)(id, SEL, id))OriginalGradientSetBackground)(self, @selector(setBackgroundColor:), UIColor.clearColor);
            YTMACEDebugLog(@"glass", @"mini backdrop cleared");
        }
    } else {
        UIColor *saved = objc_getAssociatedObject(self, YTMACEMiniBackdropColorAssociation);
        if (saved != nil) {
            ((void (*)(id, SEL, id))OriginalGradientSetBackground)(self, @selector(setBackgroundColor:), saved);
            objc_setAssociatedObject(self, YTMACEMiniBackdropColorAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    // And the dark shadow around it, which showed as a glow around the glass.
    UIView *watch = self.superview;
    NSMutableArray<CALayer *> *shadowed = [NSMutableArray array];
    for (CALayer *layer in watch.layer.sublayers) [shadowed addObject:layer];
    for (UIView *sibling in watch.subviews) if (sibling != self) [shadowed addObject:sibling.layer];
    for (CALayer *layer in shadowed) {
        NSNumber *saved = objc_getAssociatedObject(layer, YTMACEMiniShadowAssociation);
        if (clear && layer.shadowOpacity > 0.0) {
            objc_setAssociatedObject(layer, YTMACEMiniShadowAssociation, @(layer.shadowOpacity), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            layer.shadowOpacity = 0.0;
        } else if (!clear && saved != nil) {
            layer.shadowOpacity = saved.floatValue;
            objc_setAssociatedObject(layer, YTMACEMiniShadowAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    // Plus the black strip the watch view keeps right under it.
    for (UIView *sibling in self.superview.subviews) {
        if (sibling == self || sibling.class != UIView.class) continue;
        if (!CGRectEqualToRect(sibling.frame, self.frame) && objc_getAssociatedObject(sibling, YTMACEMiniStripColorAssociation) == nil) continue;
        if (clear) {
            if (sibling.backgroundColor != nil && ![sibling.backgroundColor isEqual:UIColor.clearColor]) {
                objc_setAssociatedObject(sibling, YTMACEMiniStripColorAssociation, sibling.backgroundColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                sibling.backgroundColor = UIColor.clearColor;
                YTMACEDebugLog(@"glass", @"mini black strip cleared");
            }
        } else {
            UIColor *saved = objc_getAssociatedObject(sibling, YTMACEMiniStripColorAssociation);
            if (saved != nil) {
                sibling.backgroundColor = saved;
                objc_setAssociatedObject(sibling, YTMACEMiniStripColorAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }
}

static IMP OriginalGradientLayout;
static void YTMACEGradientLayout(UIView *self, SEL _cmd) {
    if (OriginalGradientLayout != NULL) ((void (*)(id, SEL))OriginalGradientLayout)(self, _cmd);
    YTMACEApplyMiniBackdrop(self);
}

static void YTMACEGradientSetBackground(UIView *self, SEL _cmd, UIColor *color) {
    ((void (*)(id, SEL, id))OriginalGradientSetBackground)(self, _cmd, color);
    if (color != nil && ![color isEqual:UIColor.clearColor]) {
        objc_setAssociatedObject(self, YTMACEMiniBackdropColorAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    YTMACEApplyMiniBackdrop(self);
}

static IMP OriginalGradientSetColors;
static void YTMACEGradientSetColors(UIView *self, SEL _cmd, id colors) {
    ((void (*)(id, SEL, id))OriginalGradientSetColors)(self, _cmd, colors);
    YTMACEApplyMiniBackdrop(self);
}

static IMP OriginalGradientSetScheme;
static void YTMACEGradientSetScheme(UIView *self, SEL _cmd, id scheme) {
    ((void (*)(id, SEL, id))OriginalGradientSetScheme)(self, _cmd, scheme);
    YTMACEApplyMiniBackdrop(self);
}

static IMP OriginalGradientSetFrame;
static void YTMACEGradientSetFrame(UIView *self, SEL _cmd, CGRect frame) {
    ((void (*)(id, SEL, CGRect))OriginalGradientSetFrame)(self, _cmd, frame);
    YTMACEApplyMiniBackdrop(self);
}

// YouTube Music has no light mode, but iOS light mode still turned its glass
// (tab bar, mini player, sheets) and YTMACE's pages light. Keep its windows dark.
static void YTMACEKeepWindowDark(NSNotification *note) {
    UIWindow *window = note.object;
    if (YTMACEMusicLightThemeOn()) return;
    if ([window isKindOfClass:UIWindow.class] && window.overrideUserInterfaceStyle != UIUserInterfaceStyleDark)
        window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
}

void YTMACEInstallMusicInterfaceHooks(void) {
    [NSNotificationCenter.defaultCenter addObserverForName:UIWindowDidBecomeVisibleNotification object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) { YTMACEKeepWindowDark(note); }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIWindowDidBecomeKeyNotification object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) { YTMACEKeepWindowDark(note); }];
    YTMACEInstallInstanceHook(@"YTMMiniPlayerView", @"setBackgroundColor:",
                              (IMP)YTMACEMiniSetBackground, &OriginalMiniSetBackground);
    YTMACEInstallInstanceHook(@"YTMMiniPlayerView", @"setAlpha:", (IMP)YTMACEMiniSetAlpha, &OriginalMiniSetAlpha);
    YTMACEInstallInstanceHook(@"YTPivotBarView", @"setAlpha:", (IMP)YTMACEBarSetAlpha, &OriginalBarSetAlpha);
    YTMACEInstallInstanceHook(@"YTMMiniPlayerView", @"pointInside:withEvent:", (IMP)YTMACEMiniPointInside, &OriginalMiniPointInside);
    YTMACEInstallInstanceHook(@"YTPivotBarView", @"pointInside:withEvent:", (IMP)YTMACEBarPointInside, &OriginalBarPointInside);
    YTMACEInstallInstanceHook(@"YTMMiniPlayerView", @"layoutSubviews", (IMP)YTMACEMiniLayout, &OriginalMiniLayout);
    YTMACEInstallInstanceHook(@"YTPlayerView", @"layoutSubviews",
                              (IMP)YTMACEPlayerViewLayout, &OriginalPlayerViewLayout);
    YTMACEInstallInstanceHook(@"YTMGradientBackgroundView", @"layoutSubviews",
                              (IMP)YTMACEGradientLayout, &OriginalGradientLayout);
    YTMACEInstallInstanceHook(@"YTMGradientBackgroundView", @"setBackgroundColor:",
                              (IMP)YTMACEGradientSetBackground, &OriginalGradientSetBackground);
    YTMACEInstallInstanceHook(@"YTMGradientBackgroundView", @"setGradientBackgroundColors:",
                              (IMP)YTMACEGradientSetColors, &OriginalGradientSetColors);
    YTMACEInstallInstanceHook(@"YTMGradientBackgroundView", @"setColorScheme:",
                              (IMP)YTMACEGradientSetScheme, &OriginalGradientSetScheme);
    YTMACEInstallInstanceHook(@"YTMGradientBackgroundView", @"setFrame:",
                              (IMP)YTMACEGradientSetFrame, &OriginalGradientSetFrame);
    YTMACEInstallInstanceHook(@"YTMPageInsetsProviderImpl", @"additionalStickyBottomInset",
                              (IMP)YTMACEStickyBottomInset, &OriginalStickyBottomInset);
    YTMACEInstallInstanceHook(@"YTTouchFeedbackView", @"setHidden:", (IMP)YTMACEFeedbackSetHidden, &OriginalFeedbackSetHidden);
    YTMACEInstallInstanceHook(@"YTTouchFeedbackView", @"layoutSubviews", (IMP)YTMACEFeedbackLayout, &OriginalFeedbackLayout);
    YTMACEInstallInstanceHook(@"MDCInkTouchController", @"gestureRecognizerShouldBegin:",
                              (IMP)YTMACEInkShouldBegin, &OriginalInkShouldBegin);
    YTMACEInstallInstanceHook(@"MDCRippleTouchController", @"gestureRecognizerShouldBegin:",
                              (IMP)YTMACERippleShouldBegin, &OriginalRippleShouldBegin);
    YTMACEInstallInstanceHook(@"MDCInkView", @"startTouchBeganAnimationAtPoint:completion:",
                              (IMP)YTMACEInkBeganAnimation, &OriginalInkBeganAnimation);
    YTMACEInstallInstanceHook(@"MDCInkView", @"startTouchBeganAtPoint:animated:withCompletion:",
                              (IMP)YTMACEInkBegan, &OriginalInkBegan);
    YTMACEInstallInstanceHook(@"QTMButton", @"setupInkViewWithColor:", (IMP)YTMACESetupInk, &OriginalSetupInk);
    YTMACEInstallInstanceHook(@"YTPivotBarItemView", @"layoutSubviews", (IMP)YTMACEPivotItemLayout, &OriginalPivotItemLayout);
    YTMACEInstallInstanceHook(@"YTMContentView", @"layoutSubviews", (IMP)YTMACEContentLayout, &OriginalContentLayout);
    BOOL history = YTMACEInstallInstanceHook(@"YTMBaseInnerTubeViewController", @"maybeAddHistoryButton",
                                             (IMP)YTMACEAddHistory, &OriginalAddHistory);
    history = YTMACEInstallInstanceHook(@"YTMBaseInnerTubeViewController", @"viewWillLayoutSubviews",
                                        (IMP)YTMACEInnerTubeLayout, &OriginalInnerTubeLayout) && history;
    YTMACEInstallInstanceHook(@"YTMBrowseResponseViewController",
        @"maybeRegisterTooltipForHistoryOnHeaderHistoryButton:", (IMP)YTMACEHeaderHistory, &OriginalHeaderHistory);
    YTMACEInstallInstanceHook(@"YTMNavigationBarView", @"addRightButton:", (IMP)YTMACEAddRight, &OriginalAddRight);
    YTMACEInstallInstanceHook(@"YTMNavigationBarView", @"resetRightButtons", (IMP)YTMACEResetRight, &OriginalResetRight);
    BOOL route = YTMACEInstallInstanceHook(@"MDXPlaybackRouteButtonController",
        @"registerPlaybackRouteButton:withColor:responder:", (IMP)YTMACERegisterRoute, &OriginalRegisterRoute);
    BOOL newRoute = YTMACEInstallInstanceHook(@"MDXPlaybackRouteButtonController",
        @"newRegisteredPlaybackRouteButtonWithColor:responder:", (IMP)YTMACENewRoute, &OriginalNewRoute);
    BOOL chips = YTMACEInstallInstanceHook(@"YTMChipCloudView", @"layoutSubviews",
                                           (IMP)YTMACEChipsLayout, &OriginalChipsLayout) &&
        YTMACEInstallInstanceHook(@"YTMChipCloudView", @"setEntry:",
                                  (IMP)YTMACESetChipsEntry, &OriginalSetChipsEntry);
    BOOL promo = YTMACEInstallInstanceHook(@"YTMNavigationDrawerPromoView", @"loadModel:",
                                           (IMP)YTMACEPromoLoad, &OriginalPromoLoad);
    YTMACEDownloadLog(@"music", @"interface hooks history=%d route=%d/%d chips=%d promo=%d",
                      history, route, newRoute, chips, promo);
}
