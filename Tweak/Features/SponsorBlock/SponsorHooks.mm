#import "SponsorClient.h"
#import "SponsorPreferences.h"
#import "../../YTMACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../../UI/Notice.h"
#import "../../Runtime/Localization.h"
#import "../Downloads/DownloadLog.h"
#import "../../UI/Assets.h"
#import "../Interface/AiSList.h"

#import <QuartzCore/QuartzCore.h>
#import <AudioToolbox/AudioToolbox.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>

static IMP OriginalDidActivateVideo;
static IMP OriginalSingleVideoTimeChanged;
static IMP OriginalMutatedVideoTimeChanged;
static IMP OriginalPlayerBarLayout;
static IMP OriginalMiniplayerBarLayout;

static const void *YTMACESponsorSegmentsAssociation = &YTMACESponsorSegmentsAssociation;
static const void *YTMACESponsorVideoAssociation = &YTMACESponsorVideoAssociation;
static const void *YTMACESponsorSkippedAssociation = &YTMACESponsorSkippedAssociation;
static const void *YTMACESponsorMarkerAssociation = &YTMACESponsorMarkerAssociation;
static const void *YTMACESponsorRenderedSegmentsAssociation = &YTMACESponsorRenderedSegmentsAssociation;
static const void *YTMACESponsorMarkerBoundsAssociation = &YTMACESponsorMarkerBoundsAssociation;
static const void *YTMACESponsorMarkerDurationAssociation = &YTMACESponsorMarkerDurationAssociation;
static __weak id YTMACECurrentSponsorController;
static const void *YTMACESponsorWhitelistedAssociation = &YTMACESponsorWhitelistedAssociation;
static const void *YTMACESponsorHandleAssociation = &YTMACESponsorHandleAssociation;
static NSString * const YTMACESponsorWhitelistKey = @"YTMACE.Preference.SponsorBlock.Whitelist";
static NSHashTable<UIView *> *YTMACESponsorBars;
static BOOL YTMACESponsorTimeUpdatesEnabled;
static BOOL YTMACEPlaybackTimeNotificationsNeeded;
static id YTMACEPlaybackPreferenceObserver;

static void YTMACERefreshPlaybackTimePreferenceState(void) {
    YTMACESponsorTimeUpdatesEnabled =
        YTMACEFeatureEnabled(YTMACESponsorBlockKey);
    YTMACEPlaybackTimeNotificationsNeeded =
        YTMACEFeatureEnabled(@"shortsProgress") ||
        YTMACEFeatureEnabled(@"autoSkipShorts") ||
        YTMACEFeatureEnabled(YTMACESpeedKey) ||
        YTMACEFeatureEnabled(YTMACESleepTimerKey) ||
        YTMACEFeatureEnabled(YTMACELoopKey) ||
        YTMACEFeatureEnabled(@"YTMACE.Preference.Playback.LocalQueue") ||
        YTMACEFeatureEnabled(@"YTMACE.Preference.Player.ExitFullscreenAtEnd");
}

static void YTMACEPublishPlaybackTime(id receiver, double time) {
    YTMACENoteAppPlayerTime(time);
    if (!YTMACEPlaybackTimeNotificationsNeeded) return;
    [NSNotificationCenter.defaultCenter
        postNotificationName:@"YTMACEPlaybackTimeDidChange"
        object:receiver
        userInfo:@{@"time": @(time)}];
}

static id YTMACEObjectMessage(id receiver, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (receiver == nil || ![receiver respondsToSelector:selector]) {
        return nil;
    }
    return ((id (*)(id, SEL))objc_msgSend)(receiver, selector);
}

static double YTMACEDoubleMessage(id receiver, NSArray<NSString *> *selectorNames) {
    for (NSString *selectorName in selectorNames) {
        SEL selector = NSSelectorFromString(selectorName);
        if ([receiver respondsToSelector:selector]) {
            return ((double (*)(id, SEL))objc_msgSend)(receiver, selector);
        }
    }
    return 0.0;
}

static NSString *YTMACEVideoIDFromObject(id object) {
    if ([object isKindOfClass:NSString.class]) {
        return object;
    }
    for (NSString *selector in @[@"videoID", @"videoId", @"currentVideoID", @"identifier"]) {
        id value = YTMACEObjectMessage(object, selector);
        if ([value isKindOfClass:NSString.class] && [value length] != 0) {
            return value;
        }
    }
    id details = YTMACEObjectMessage(object, @"videoDetails");
    if (details != nil && details != object) {
        return YTMACEVideoIDFromObject(details);
    }
    return nil;
}

static BOOL YTMACESponsorFeedbackEnabled(void) {
    return YTMACEFeatureEnabled(@"YTMACE.Preference.SponsorBlock.AudioFeedback");
}

static NSString *YTMACESponsorCategoryTitle(NSString *category) {
    for (NSDictionary *definition in YTMACESponsorCategoryDefinitions()) {
        if ([definition[@"id"] isEqualToString:category]) return definition[@"title"];
    }
    return YTMACELocalized(@"Sponsor");
}

static UIViewController *YTMACETopController(void) {
    UIWindow *window = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] ||
            scene.activationState != UISceneActivationStateForegroundActive) {
            continue;
        }
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (candidate.isKeyWindow) {
                window = candidate;
                break;
            }
        }
    }
    UIViewController *controller = window.rootViewController;
    while (controller.presentedViewController != nil) {
        controller = controller.presentedViewController;
    }
    if ([controller isKindOfClass:UINavigationController.class]) {
        controller = ((UINavigationController *)controller).visibleViewController;
    } else if ([controller isKindOfClass:UITabBarController.class]) {
        controller = ((UITabBarController *)controller).selectedViewController;
    }
    return controller;
}

static void YTMACESeekToTime(id controller, double time) {
    YTMACEDebugLog(@"sponsor", @"seek to %.1f responds=%d", time,
                   [controller respondsToSelector:NSSelectorFromString(@"seekToTime:")]);
    SEL selector = NSSelectorFromString(@"seekToTime:");
    if ([controller respondsToSelector:selector]) {
        ((void (*)(id, SEL, double))objc_msgSend)(controller, selector, time);
    }
}

static UIVisualEffectView *YTMACESponsorBannerGlass(UIView *banner) {
    for (UIView *subview in banner.subviews) {
        if ([subview isKindOfClass:UIVisualEffectView.class]) return (UIVisualEffectView *)subview;
    }
    return nil;
}

static const void *YTMACESponsorBannerExpired = &YTMACESponsorBannerExpired;

static void YTMACEFadeOutSponsorBanner(UIView *banner) {
    if (banner == nil || banner.superview == nil) return;
    for (UIGestureRecognizer *gesture in banner.gestureRecognizers) {
        if (gesture.state == UIGestureRecognizerStateBegan || gesture.state == UIGestureRecognizerStateChanged) {
            objc_setAssociatedObject(banner, YTMACESponsorBannerExpired, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }
    }
    UIVisualEffectView *glass = YTMACESponsorBannerGlass(banner);
    [UIView animateWithDuration:0.25 delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseIn
                     animations:^{
        banner.alpha = 0.0;
        banner.transform = CGAffineTransformScale(banner.transform, 0.96, 0.96);
        glass.effect = nil;
    } completion:^(__unused BOOL finished) {
        [banner removeFromSuperview];
    }];
}

static void YTMACEFadeInSponsorBanner(UIView *banner) {
    UIVisualEffectView *glass = YTMACESponsorBannerGlass(banner);
    UIVisualEffect *effect = glass.effect;
    [banner.superview layoutIfNeeded];
    banner.alpha = 0.0;
    banner.transform = CGAffineTransformMakeScale(0.96, 0.96);
    glass.effect = nil;
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:0.3 delay:0.0
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            banner.alpha = 1.0;
            banner.transform = CGAffineTransformIdentity;
            glass.effect = effect;
        } completion:nil];
    });
}

@interface YTMACESponsorBannerSwipe : NSObject
+ (instancetype)shared;
- (void)panned:(UIPanGestureRecognizer *)pan;
@end

@implementation YTMACESponsorBannerSwipe
+ (instancetype)shared {
    static YTMACESponsorBannerSwipe *shared;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ shared = [YTMACESponsorBannerSwipe new]; });
    return shared;
}
- (void)panned:(UIPanGestureRecognizer *)pan {
    UIView *banner = pan.view;
    CGPoint move = [pan translationInView:banner.superview];
    CGFloat dx = move.x;
    CGFloat dy = MAX(move.y, 0.0);
    if (pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged) {
        CGFloat distance = MAX(fabs(dx), dy);
        banner.transform = CGAffineTransformMakeTranslation(dx, dy);
        banner.alpha = MAX(0.2, 1.0 - distance / 160.0);
        return;
    }
    if (pan.state != UIGestureRecognizerStateEnded && pan.state != UIGestureRecognizerStateCancelled) return;
    CGPoint velocity = [pan velocityInView:banner.superview];
    BOOL sideways = fabs(dx) > 70.0 || fabs(velocity.x) > 600.0;
    BOOL down = dy > 30.0 || velocity.y > 400.0;
    if (pan.state == UIGestureRecognizerStateEnded && (sideways || down)) {
        CGAffineTransform away = sideways
            ? CGAffineTransformMakeTranslation((dx < 0 ? -1.0 : 1.0) * banner.superview.bounds.size.width, dy)
            : CGAffineTransformMakeTranslation(dx, dy + 120.0);
        banner.userInteractionEnabled = NO;
        [UIView animateWithDuration:0.22 delay:0.0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            banner.transform = away;
            banner.alpha = 0.0;
        } completion:^(__unused BOOL finished) {
            [banner removeFromSuperview];
        }];
        return;
    }
    if ([objc_getAssociatedObject(banner, YTMACESponsorBannerExpired) boolValue]) {
        YTMACEFadeOutSponsorBanner(banner);
        return;
    }
    [UIView animateWithDuration:0.35 delay:0.0 usingSpringWithDamping:0.75 initialSpringVelocity:0.0
                        options:UIViewAnimationOptionAllowUserInteraction animations:^{
        banner.transform = CGAffineTransformIdentity;
        banner.alpha = 1.0;
    } completion:nil];
}
@end

static void YTMACEAddSponsorBannerSwipe(UIView *banner) {
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
        initWithTarget:YTMACESponsorBannerSwipe.shared action:@selector(panned:)];
    pan.cancelsTouchesInView = YES;
    [banner addGestureRecognizer:pan];
}

@interface YTMACESponsorUndoTarget : NSObject
+ (instancetype)sharedTarget;
@property(nonatomic, weak) id controller;
@property(nonatomic, assign) double startTime;
@property(nonatomic, weak) UIView *banner;
- (void)unskip;
@end

@implementation YTMACESponsorUndoTarget
+ (instancetype)sharedTarget {
    static YTMACESponsorUndoTarget *target;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ target = [YTMACESponsorUndoTarget new]; });
    return target;
}
- (void)unskip {
    id controller = self.controller;
    if (controller != nil) {
        YTMACESeekToTime(controller, self.startTime);
    }
    YTMACEFadeOutSponsorBanner(self.banner);
}
@end

static void YTMACEShowSponsorSkippedHUD(id controller, double start, NSString *category) {
    NSInteger notificationMode = YTMACESponsorNotificationMode();
    if (notificationMode == 2) {
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *presenter = YTMACETopController();
        if (presenter.view.window == nil) {
            return;
        }
        YTMACESponsorUndoTarget *target = YTMACESponsorUndoTarget.sharedTarget;
        YTMACEFadeOutSponsorBanner(target.banner);
        UIView *banner = [UIView new];
        banner.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.94];
        banner.layer.cornerRadius = 12.0;
        banner.translatesAutoresizingMaskIntoConstraints = NO;
        UILabel *label = [UILabel new];
        label.text = [NSString stringWithFormat:@"%@ %@",
                      YTMACESponsorCategoryTitle(category),
                      YTMACELocalized(@"segment skipped")];
        label.textColor = UIColor.whiteColor;
        label.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
        UIButton *undo = [UIButton buttonWithType:UIButtonTypeSystem];
        [undo setTitle:YTMACELocalized(@"Unskip") forState:UIControlStateNormal];
        [undo setTitleColor:YTMACEAccentColor() forState:UIControlStateNormal];
        undo.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
        [undo addTarget:target action:@selector(unskip)
            forControlEvents:UIControlEventTouchUpInside];
        NSArray *views = notificationMode == 0 ? @[label, undo] : @[label];
        UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:views];
        content.axis = UILayoutConstraintAxisHorizontal;
        content.alignment = UIStackViewAlignmentCenter;
        content.spacing = 18.0;
        content.translatesAutoresizingMaskIntoConstraints = NO;
        [banner addSubview:content];
        YTMACEApplyGlassBackground(banner, YES);
        [presenter.view addSubview:banner];
        UILayoutGuide *safe = presenter.view.safeAreaLayoutGuide;
        [NSLayoutConstraint activateConstraints:@[
            [banner.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
            [banner.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-54.0],
            [banner.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-28.0],
            [content.topAnchor constraintEqualToAnchor:banner.topAnchor constant:11.0],
            [content.leadingAnchor constraintEqualToAnchor:banner.leadingAnchor constant:16.0],
            [content.trailingAnchor constraintEqualToAnchor:banner.trailingAnchor constant:-12.0],
            [content.bottomAnchor constraintEqualToAnchor:banner.bottomAnchor constant:-11.0]
        ]];
        target.controller = controller;
        target.startTime = start;
        target.banner = banner;
        YTMACEAddSponsorBannerSwipe(banner);
        YTMACEFadeInSponsorBanner(banner);
        NSTimeInterval duration = notificationMode == 0
            ? YTMACESponsorUnskipAlertDuration()
            : YTMACESponsorSkipAlertDuration();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(duration * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
                if (target.banner == banner) {
                    YTMACEFadeOutSponsorBanner(banner);
                }
            });
    });
}

static void YTMACEPerformSponsorSkip(id controller, double start, double end,
                                     NSString *category) {
    YTMACESeekToTime(controller, end);
    YTMACEShowSponsorSkippedHUD(controller, start, category);
    if (YTMACESponsorFeedbackEnabled()) {
        AudioServicesPlaySystemSound(1057);
        UINotificationFeedbackGenerator *feedback =
            [UINotificationFeedbackGenerator new];
        [feedback notificationOccurred:UINotificationFeedbackTypeSuccess];
    }
}

@interface YTMACESponsorSkipTarget : NSObject
+ (instancetype)sharedTarget;
@property(nonatomic, weak) id controller;
@property(nonatomic, assign) double startTime;
@property(nonatomic, assign) double endTime;
@property(nonatomic, copy) NSString *category;
@property(nonatomic, weak) UIView *banner;
- (void)skip;
@end

@implementation YTMACESponsorSkipTarget
+ (instancetype)sharedTarget {
    static YTMACESponsorSkipTarget *target;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ target = [YTMACESponsorSkipTarget new]; });
    return target;
}
- (void)skip {
    id controller = self.controller;
    [self.banner removeFromSuperview];
    if (controller != nil) {
        YTMACEPerformSponsorSkip(controller, self.startTime, self.endTime, self.category);
    }
}
@end

static void YTMACEAskToSkipSponsor(id controller, double start, double end,
                                   NSString *category) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *presenter = YTMACETopController();
        if (presenter.view.window == nil) {
            return;
        }
        YTMACESponsorSkipTarget *target = YTMACESponsorSkipTarget.sharedTarget;
        YTMACEFadeOutSponsorBanner(target.banner);
        UIView *banner = [UIView new];
        banner.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.94];
        banner.layer.cornerRadius = 12.0;
        banner.translatesAutoresizingMaskIntoConstraints = NO;
        UILabel *label = [UILabel new];
        label.text = [NSString stringWithFormat:@"%@ segment detected",
                      YTMACESponsorCategoryTitle(category)];
        label.textColor = UIColor.whiteColor;
        label.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
        UIButton *skip = [UIButton buttonWithType:UIButtonTypeSystem];
        [skip setTitle:YTMACELocalized(@"Skip") forState:UIControlStateNormal];
        [skip setTitleColor:YTMACEAccentColor() forState:UIControlStateNormal];
        skip.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
        [skip addTarget:target action:@selector(skip)
            forControlEvents:UIControlEventTouchUpInside];
        UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[
            label, skip
        ]];
        content.axis = UILayoutConstraintAxisHorizontal;
        content.alignment = UIStackViewAlignmentCenter;
        content.spacing = 18.0;
        content.translatesAutoresizingMaskIntoConstraints = NO;
        [banner addSubview:content];
        YTMACEApplyGlassBackground(banner, YES);
        [presenter.view addSubview:banner];
        UILayoutGuide *safe = presenter.view.safeAreaLayoutGuide;
        [NSLayoutConstraint activateConstraints:@[
            [banner.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
            [banner.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-54.0],
            [banner.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-28.0],
            [content.topAnchor constraintEqualToAnchor:banner.topAnchor constant:11.0],
            [content.leadingAnchor constraintEqualToAnchor:banner.leadingAnchor constant:16.0],
            [content.trailingAnchor constraintEqualToAnchor:banner.trailingAnchor constant:-12.0],
            [content.bottomAnchor constraintEqualToAnchor:banner.bottomAnchor constant:-11.0]
        ]];
        target.controller = controller;
        target.startTime = start;
        target.endTime = end;
        target.category = category;
        target.banner = banner;
        YTMACEAddSponsorBannerSwipe(banner);
        YTMACEFadeInSponsorBanner(banner);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(YTMACESponsorSkipAlertDuration() * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
                if (target.banner == banner) {
                    YTMACEFadeOutSponsorBanner(banner);
                }
            });
    });
}

static void YTMACEEvaluateSponsorTime(id controller, double time) {
    if (!YTMACESponsorBlockEnabled()) {
        return;
    }
    if ([objc_getAssociatedObject(controller, YTMACESponsorWhitelistedAssociation) boolValue]) {
        return;
    }

    NSArray<NSDictionary<NSString *, id> *> *segments =
        objc_getAssociatedObject(controller, YTMACESponsorSegmentsAssociation);
    NSMutableSet<NSNumber *> *skipped =
        objc_getAssociatedObject(controller, YTMACESponsorSkippedAssociation);
    if (skipped == nil) {
        skipped = [NSMutableSet set];
        objc_setAssociatedObject(controller,
                                 YTMACESponsorSkippedAssociation,
                                 skipped,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    const double minimum = YTMACESponsorMinimumSegmentLength();
    [segments enumerateObjectsUsingBlock:
        ^(NSDictionary<NSString *, id> *segment, NSUInteger index, BOOL *stop) {
            double start = [segment[@"start"] doubleValue];
            double end = [segment[@"end"] doubleValue];
            NSString *category = [segment[@"category"] isKindOfClass:NSString.class]
                ? segment[@"category"] : @"sponsor";
            NSInteger behavior = YTMACESponsorCategoryBehavior(category);
            if (behavior == 2 || behavior == 3) return;
            // Segments shorter than the minimum just play.
            if (end - start < minimum) return;
            NSNumber *token = @(index);
            if (time < start - 1.0) {
                [skipped removeObject:token];
            }
            if (time >= start && time < end - 0.25 && ![skipped containsObject:token]) {
                [skipped addObject:token];
                if (behavior == 1) {
                    YTMACEAskToSkipSponsor(controller, start, end, category);
                } else {
                    YTMACEPerformSponsorSkip(controller, start, end, category);
                }
                *stop = YES;
            }
        }];
}

static __weak id YTMACELastPlayerController;

id YTMACESponsorActiveController(void) {
    return YTMACELastPlayerController;
}

NSString *YTMACESponsorActiveVideoID(void) {
    return objc_getAssociatedObject(YTMACELastPlayerController, YTMACESponsorVideoAssociation);
}

NSArray *YTMACESponsorActiveSegments(void) {
    id segments = objc_getAssociatedObject(YTMACELastPlayerController, YTMACESponsorSegmentsAssociation);
    return [segments isKindOfClass:NSArray.class] ? segments : @[];
}

double YTMACESponsorActiveTime(void) {
    return YTMACEDoubleMessage(YTMACELastPlayerController, @[@"currentVideoMediaTime"]);
}

double YTMACESponsorActiveDuration(void) {
    return YTMACEDoubleMessage(YTMACELastPlayerController, @[@"currentVideoTotalMediaTime",
                                                            @"currentVideoDuration", @"totalMediaTime"]);
}

void YTMACESponsorSeekActive(double time) {
    YTMACESeekToTime(YTMACELastPlayerController, time);
}

NSString *YTMACESponsorActiveHandle(void) {
    return objc_getAssociatedObject(YTMACELastPlayerController, YTMACESponsorHandleAssociation);
}

void YTMACESponsorSetActiveHandle(NSString *handle) {
    id controller = YTMACELastPlayerController;
    if (controller == nil || handle.length == 0) return;
    objc_setAssociatedObject(controller, YTMACESponsorHandleAssociation, handle, OBJC_ASSOCIATION_COPY_NONATOMIC);
    NSArray *whitelist = [NSUserDefaults.standardUserDefaults arrayForKey:YTMACESponsorWhitelistKey];
    objc_setAssociatedObject(controller, YTMACESponsorWhitelistedAssociation,
                             @([whitelist containsObject:handle.lowercaseString]), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void YTMACEPauseYouTubePlayer(void) {
    id controller = YTMACELastPlayerController;
    SEL pause = NSSelectorFromString(@"pause");
    if ([controller respondsToSelector:pause]) {
        ((void (*)(id, SEL))objc_msgSend)(controller, pause);
    }
}

static void YTMACEDidActivateVideo(id receiver,
                                   SEL selector,
                                   id playbackController,
                                   id video,
                                   id playbackData) {
    if (OriginalDidActivateVideo != NULL) {
        ((void (*)(id, SEL, id, id, id))OriginalDidActivateVideo)(
            receiver, selector, playbackController, video, playbackData
        );
    }

    YTMACELastPlayerController = receiver;

    if (!YTMACESponsorBlockEnabled()) {
        objc_setAssociatedObject(receiver,
                                 YTMACESponsorSegmentsAssociation,
                                 nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    NSString *videoID =
        YTMACEVideoIDFromObject(receiver) ?:
        YTMACEVideoIDFromObject(video) ?:
        YTMACEVideoIDFromObject(playbackData);
    YTMACEDebugLog(@"sponsor", @"activated video=%@ player=%@", videoID ?: @"-", NSStringFromClass([receiver class]));
    if (videoID.length == 0) {
        return;
    }

    objc_setAssociatedObject(receiver,
                             YTMACESponsorVideoAssociation,
                             videoID,
                             OBJC_ASSOCIATION_COPY_NONATOMIC);
    objc_setAssociatedObject(receiver,
                             YTMACESponsorSegmentsAssociation,
                             @[],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(receiver,
                             YTMACESponsorSkippedAssociation,
                             [NSMutableSet set],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMACECurrentSponsorController = receiver;
    objc_setAssociatedObject(receiver, YTMACESponsorWhitelistedAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(receiver, YTMACESponsorHandleAssociation, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
    NSArray *whitelist = [NSUserDefaults.standardUserDefaults arrayForKey:YTMACESponsorWhitelistKey];
    if (whitelist.count != 0) {
        __weak id weakController = receiver;
        YTMACELookupChannelHandle(videoID, ^(NSString *handle, __unused NSString *channel, __unused NSString *title) {
            id strongController = weakController;
            NSString *current = objc_getAssociatedObject(strongController, YTMACESponsorVideoAssociation);
            if (strongController == nil || ![current isEqualToString:videoID] || handle.length == 0) return;
            objc_setAssociatedObject(strongController, YTMACESponsorHandleAssociation, handle,
                                     OBJC_ASSOCIATION_COPY_NONATOMIC);
            BOOL listed = [whitelist containsObject:handle.lowercaseString];
            objc_setAssociatedObject(strongController, YTMACESponsorWhitelistedAssociation, @(listed),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            YTMACEDebugLog(@"sponsor", @"whitelist check %@ listed=%d", handle, listed);
        });
    }

    __weak id weakReceiver = receiver;
    [YTMACESponsorClient.sharedClient segmentsForVideoID:videoID
                                             completion:^(NSArray *segments) {
        id strongReceiver = weakReceiver;
        NSString *current =
            objc_getAssociatedObject(strongReceiver, YTMACESponsorVideoAssociation);
        if (strongReceiver == nil || ![current isEqualToString:videoID]) {
            return;
        }
        objc_setAssociatedObject(strongReceiver,
                                 YTMACESponsorSegmentsAssociation,
                                 segments,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        for (UIView *bar in YTMACESponsorBars.allObjects) {
            [bar setNeedsLayout];
            [bar layoutIfNeeded];
        }
    }];
}

static void YTMACESingleVideoTimeChanged(id receiver,
                                         SEL selector,
                                         id video,
                                         double time) {
    if (OriginalSingleVideoTimeChanged != NULL) {
        ((void (*)(id, SEL, id, double))OriginalSingleVideoTimeChanged)(
            receiver, selector, video, time
        );
    }
    double current = YTMACEDoubleMessage(receiver, @[@"currentVideoMediaTime"]);
    double resolved = current > 0.0 ? current : time;
    if (YTMACESponsorTimeUpdatesEnabled) {
        YTMACEEvaluateSponsorTime(receiver, resolved);
    }
    YTMACEPublishPlaybackTime(receiver, resolved);
}

static void YTMACEMutatedVideoTimeChanged(id receiver,
                                          SEL selector,
                                          id video,
                                          double time) {
    if (OriginalMutatedVideoTimeChanged != NULL) {
        ((void (*)(id, SEL, id, double))OriginalMutatedVideoTimeChanged)(
            receiver, selector, video, time
        );
    }
    double current = YTMACEDoubleMessage(receiver, @[@"currentVideoMediaTime"]);
    double resolved = current > 0.0 ? current : time;
    if (YTMACESponsorTimeUpdatesEnabled) {
        YTMACEEvaluateSponsorTime(receiver, resolved);
    }
    YTMACEPublishPlaybackTime(receiver, resolved);
}

static BOOL YTMACETrackGeometry(UIView *target, CGFloat *thickness,
                                CGFloat *offset) {
    CGFloat width = CGRectGetWidth(target.bounds);
    if (width <= 0.0) return NO;
    CGFloat bestWidth = 0.0;
    CGFloat bestHeight = 0.0;
    CGFloat bestY = 0.0;
    BOOL found = NO;
    NSMutableArray<UIView *> *pending = [NSMutableArray arrayWithObject:target];
    NSUInteger visited = 0;
    while (pending.count != 0 && visited < 60) {
        UIView *node = pending.firstObject;
        [pending removeObjectAtIndex:0];
        visited++;
        if (node != target && !node.hidden && node.alpha > 0.05) {
            CGRect frame = [node convertRect:node.bounds toView:target];
            CGFloat nodeWidth = CGRectGetWidth(frame);
            CGFloat nodeHeight = CGRectGetHeight(frame);
            if (nodeWidth >= width * 0.55 && nodeHeight > 0.5 && nodeHeight <= 16.0) {
                BOOL better = !found;
                if (!better && nodeWidth > bestWidth + 2.0) better = YES;
                else if (!better && nodeWidth >= bestWidth - 2.0) {
                    if (CGRectGetMinY(frame) > bestY + 0.5) better = YES;
                    else if (fabs(CGRectGetMinY(frame) - bestY) <= 0.5 &&
                             nodeHeight > bestHeight) better = YES;
                }
                if (better) {
                    bestWidth = nodeWidth;
                    bestHeight = nodeHeight;
                    bestY = CGRectGetMinY(frame);
                    found = YES;
                }
            }
        }
        [pending addObjectsFromArray:node.subviews];
    }
    if (!found) return NO;
    *thickness = bestHeight;
    *offset = bestY;
    return YES;
}

static void YTMACERenderSponsorMarkers(UIView *receiver, UIView *target,
                                       BOOL fullHeight) {
    CAShapeLayer *container =
        objc_getAssociatedObject(receiver, YTMACESponsorMarkerAssociation);
    if (container == nil) {
        container = [CAShapeLayer layer];
        container.name = @"YTMACESponsorMarkers";
        objc_setAssociatedObject(receiver,
                                 YTMACESponsorMarkerAssociation,
                                 container,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    BOOL reattached = NO;
    if (container.superlayer != target.layer) {
        [container removeFromSuperlayer];
        [target.layer addSublayer:container];
        reattached = YES;
    }
    container.frame = target.bounds;
    container.zPosition = 10000.0;

    id controller = YTMACECurrentSponsorController;
    NSArray<NSDictionary<NSString *, id> *> *segments =
        objc_getAssociatedObject(controller, YTMACESponsorSegmentsAssociation);
    double duration = YTMACEDoubleMessage(
        controller,
        @[@"currentVideoTotalMediaTime", @"currentVideoTotalTime",
          @"currentVideoDuration", @"totalMediaTime"]
    );
    BOOL enabled = YTMACESponsorBlockEnabled() && duration > 0.0 && segments.count != 0;
    container.hidden = !enabled;
    if (!enabled) return;

    CGFloat width = CGRectGetWidth(target.bounds);
    CGFloat height = CGRectGetHeight(target.bounds);
    NSArray *renderedSegments = objc_getAssociatedObject(
        receiver, YTMACESponsorRenderedSegmentsAssociation);
    BOOL rebuild = renderedSegments != segments || container.sublayers.count != segments.count;
    if (rebuild) {
        [container.sublayers makeObjectsPerformSelector:@selector(removeFromSuperlayer)];
        for (NSDictionary<NSString *, id> *segment in segments) {
            CALayer *marker = [CALayer layer];
            NSString *category = [segment[@"category"] isKindOfClass:NSString.class]
                ? segment[@"category"] : @"sponsor";
            marker.backgroundColor = YTMACESponsorCategoryColor(category).CGColor;
            marker.zPosition = 1.0;
            [container addSublayer:marker];
        }
        objc_setAssociatedObject(receiver,
                                 YTMACESponsorRenderedSegmentsAssociation,
                                 segments,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    CGFloat trackThickness = 2.0;
    CGFloat trackOffset = MAX(0.0, height - 2.0);
    if (!fullHeight) {
        CGFloat measured = 0.0;
        CGFloat measuredOffset = 0.0;
        if (YTMACETrackGeometry(target, &measured, &measuredOffset)) {
            trackThickness = measured;
            trackOffset = measuredOffset;
        }
    }
    CGRect previousBounds = [objc_getAssociatedObject(
        receiver, YTMACESponsorMarkerBoundsAssociation) CGRectValue];
    double previousDuration = [objc_getAssociatedObject(
        receiver, YTMACESponsorMarkerDurationAssociation) doubleValue];
    CGRect signature = CGRectMake(CGRectGetWidth(target.bounds),
                                  CGRectGetHeight(target.bounds),
                                  trackThickness, trackOffset);
    if (!rebuild && !reattached && CGRectEqualToRect(previousBounds, signature) &&
        fabs(previousDuration - duration) < 0.001) return;
    objc_setAssociatedObject(receiver,
                             YTMACESponsorMarkerBoundsAssociation,
                             [NSValue valueWithCGRect:signature],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(receiver,
                             YTMACESponsorMarkerDurationAssociation,
                             @(duration),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [segments enumerateObjectsUsingBlock:
        ^(NSDictionary<NSString *, id> *segment, NSUInteger index, __unused BOOL *stop) {
        double start = [segment[@"start"] doubleValue];
        double end = MIN([segment[@"end"] doubleValue], duration);
        CALayer *marker = container.sublayers[index];
        marker.hidden = end <= start;
        if (marker.hidden) return;
        CGFloat markerHeight = fullHeight ? MAX(height, 1.0) : trackThickness;
        marker.frame = CGRectMake((CGFloat)(start / duration) * width,
                                  fullHeight ? 0.0 : trackOffset,
                                  MAX(1.0, (CGFloat)((end - start) / duration) * width),
                                  markerHeight);
    }];
    [CATransaction commit];
}

static void YTMACEPlayerBarLayout(UIView *receiver, SEL selector) {
    if (OriginalPlayerBarLayout != NULL) {
        ((void (*)(id, SEL))OriginalPlayerBarLayout)(receiver, selector);
    }

    [YTMACESponsorBars addObject:receiver];
    UIView *target = receiver;
    for (UIView *subview in receiver.subviews) {
        if ([NSStringFromClass(subview.class) isEqualToString:@"YTModularPlayerBarView"]) {
            target = subview;
            break;
        }
    }
    YTMACERenderSponsorMarkers(receiver, target, NO);
}

static void YTMACEMiniplayerBarLayout(UIView *receiver, SEL selector) {
    if (OriginalMiniplayerBarLayout != NULL) {
        ((void (*)(id, SEL))OriginalMiniplayerBarLayout)(receiver, selector);
    }
    [YTMACESponsorBars addObject:receiver];
    YTMACEApplyProgressStyleToBar(receiver);
    YTMACERenderSponsorMarkers(receiver, receiver, YES);
}

void YTMACEInstallSponsorBlockHooks(void) {
    if (YTMACESponsorBars == nil) {
        YTMACESponsorBars = [NSHashTable weakObjectsHashTable];
    }
    YTMACERefreshPlaybackTimePreferenceState();
    if (YTMACEPlaybackPreferenceObserver == nil) {
        YTMACEPlaybackPreferenceObserver = [NSNotificationCenter.defaultCenter
            addObserverForName:YTMACEPreferencesDidChangeNotification
            object:nil
            queue:NSOperationQueue.mainQueue
            usingBlock:^(__unused NSNotification *notification) {
                YTMACERefreshPlaybackTimePreferenceState();
            }];
    }
    YTMACEInstallInstanceHook(@"YTPlayerViewController",
                              @"playbackController:didActivateVideo:withPlaybackData:",
                              (IMP)YTMACEDidActivateVideo,
                              &OriginalDidActivateVideo);
    YTMACEInstallInstanceHook(@"YTPlayerViewController",
                              @"singleVideo:currentVideoTimeDidChange:",
                              (IMP)YTMACESingleVideoTimeChanged,
                              &OriginalSingleVideoTimeChanged);
    YTMACEInstallInstanceHook(@"YTPlayerViewController",
                              @"potentiallyMutatedSingleVideo:currentVideoTimeDidChange:",
                              (IMP)YTMACEMutatedVideoTimeChanged,
                              &OriginalMutatedVideoTimeChanged);
    YTMACEInstallInstanceHook(@"YTInlinePlayerBarContainerView",
                              @"layoutSubviews",
                              (IMP)YTMACEPlayerBarLayout,
                              &OriginalPlayerBarLayout);
    YTMACEInstallInstanceHook(@"YTWatchFloatingMiniplayerProgressBarView",
                              @"layoutSubviews",
                              (IMP)YTMACEMiniplayerBarLayout,
                              &OriginalMiniplayerBarLayout);
}
