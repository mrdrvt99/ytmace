#import "DownloadProgressView.h"
#import "../../Runtime/Preferences.h"
#import "../../Runtime/Localization.h"
#import "../../UI/Notice.h"
#import "DownloadLog.h"

#import <UIKit/UIKit.h>
#import <math.h>
#import <objc/message.h>

@interface YTMACEDownloadProgressItem : NSObject
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy) NSString *stage;
@property(nonatomic, strong, nullable) NSURL *thumbnailURL;
@property(nonatomic, strong, nullable) UIImage *thumbnail;
@property(nonatomic, assign) double progress;
@property(nonatomic, assign) int64_t downloadedBytes;
@property(nonatomic, assign) int64_t totalBytes;
@property(nonatomic, assign) BOOL failed;
@property(nonatomic, copy, nullable) NSString *detail;
@property(nonatomic, assign) BOOL paused;
@end

// Only the transfer itself can pause; preparing, merging and converting can't.
static BOOL YTMACEDownloadStagePausable(NSString *stage) {
    return [stage isEqualToString:YTMACELocalized(@"Downloading audio")] ||
        [stage isEqualToString:YTMACELocalized(@"Downloading video")];
}

static BOOL YTMACEDownloadItemPausable(YTMACEDownloadProgressItem *item) {
    return item != nil && !item.failed && YTMACEDownloadStagePausable(item.stage);
}

NSNotificationName const YTMACEDownloadJobsDidChangeNotification = @"YTMACEDownloadJobsDidChangeNotification";

@implementation YTMACEDownloadProgressItem
@end

@interface YTMACEDownloadProgressView () <UIGestureRecognizerDelegate>
@property(nonatomic, strong) UIView *card;
@property(nonatomic, strong) UIView *dimView;
@property(nonatomic, strong) UIImageView *thumbnailView;
@property(nonatomic, strong) UILabel *titleLabel;
@property(nonatomic, strong) UILabel *statusLabel;
@property(nonatomic, strong) UILabel *detailLabel;
@property(nonatomic, strong) UILabel *percentLabel;
@property(nonatomic, strong) UIProgressView *progressView;
@property(nonatomic, strong) UIButton *cancelButton;
@property(nonatomic, strong) UIButton *retryButton;
@property(nonatomic, strong) UIButton *pauseButton;
@property(nonatomic, strong) NSMutableDictionary<NSString *, YTMACEDownloadProgressItem *> *items;
@property(nonatomic, strong) NSMutableArray<NSString *> *activeIdentifiers;
@property(nonatomic, copy, nullable) NSString *visibleIdentifier;
@property(nonatomic, copy, nullable) NSString *renderedIdentifier;
@property(nonatomic, strong) NSTimer *positionTimer;
@property(nonatomic, assign) BOOL userHidden;
@property(nonatomic, assign) BOOL dragging;
@property(nonatomic, weak) UIView *watchView;
@property(nonatomic, assign) BOOL overPlayer;
@end

static const CGFloat YTMACEDownloadCardHeight = 64.0;

static BOOL YTMACEWatchViewExpanded(UIView *view) {
    if (view.window == nil || ![view respondsToSelector:@selector(isExpanded)]) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(view, @selector(isExpanded));
}

@implementation YTMACEDownloadProgressView

- (void)applyTheme {
    self.overPlayer = YTMACEWatchViewExpanded(self.watchView);
    // The player is dark in both themes, so the card is too while it's there.
    UITraitCollection *traits = self.overPlayer
        ? [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark]
        : (self.keyWindow.traitCollection ?: UIScreen.mainScreen.traitCollection);
    self.card.overrideUserInterfaceStyle = self.overPlayer ? UIUserInterfaceStyleDark : UIUserInterfaceStyleUnspecified;
    self.dimView.alpha = self.overPlayer ? 1.0 : 0.0;
    BOOL oled = YTMACEOLEDActive(traits);
    BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
    self.card.backgroundColor = oled ? UIColor.blackColor :
        (dark ? YTMACEInterfaceSurfaceColor(traits) : UIColor.systemBackgroundColor);
    self.thumbnailView.backgroundColor = YTMACEInterfaceSurfaceColor(traits);
    self.titleLabel.textColor = UIColor.labelColor;
    self.detailLabel.textColor = UIColor.tertiaryLabelColor;
    self.percentLabel.textColor = UIColor.labelColor;
    self.cancelButton.tintColor = UIColor.tertiaryLabelColor;
    self.retryButton.tintColor = UIColor.systemRedColor;
    self.pauseButton.tintColor = UIColor.secondaryLabelColor;
    self.progressView.trackTintColor = oled
        ? [UIColor colorWithWhite:0.18 alpha:1.0]
        : UIColor.systemGray4Color;
    self.card.layer.borderWidth = dark ? 0.0 : 0.5;
    self.card.layer.borderColor = UIColor.separatorColor.CGColor;
    if (YTMACEApplyGlassBackground(self.card, NO)) {
        self.card.layer.borderWidth = 0.0;
        self.card.clipsToBounds = YES;
    } else {
        self.card.clipsToBounds = NO;
        self.card.layer.shadowOpacity = 0.24;
    }
    [self layoutCard];
}

+ (instancetype)sharedView {
    static YTMACEDownloadProgressView *view;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ view = [YTMACEDownloadProgressView new]; });
    return view;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _items = [NSMutableDictionary dictionary];
        _activeIdentifiers = [NSMutableArray array];
        [self makeUI];
    }
    return self;
}

- (void)makeUI {
    self.card = [[UIView alloc] initWithFrame:CGRectMake(12.0, 0.0, 360.0, 72.0)];
    self.card.layer.cornerRadius = 12.0;
    self.card.layer.shadowColor = UIColor.blackColor.CGColor;
    self.card.layer.shadowOpacity = 0.24;
    self.card.layer.shadowRadius = 12.0;
    self.card.layer.shadowOffset = CGSizeMake(0.0, 4.0);
    self.card.alpha = 0.0;
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(cycleTapped)];
    tap.cancelsTouchesInView = NO;
    tap.delegate = self;
    [self.card addGestureRecognizer:tap];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(cardPanned:)];
    pan.delegate = self;
    [self.card addGestureRecognizer:pan];

    // Keeps the text readable on glass over bright artwork.
    self.dimView = [[UIView alloc] initWithFrame:self.card.bounds];
    self.dimView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.dimView.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];
    self.dimView.layer.cornerRadius = self.card.layer.cornerRadius;
    self.dimView.userInteractionEnabled = NO;
    self.dimView.alpha = 0.0;
    [self.card addSubview:self.dimView];

    self.thumbnailView = [UIImageView new];
    self.thumbnailView.contentMode = UIViewContentModeScaleAspectFill;
    self.thumbnailView.clipsToBounds = YES;
    self.thumbnailView.layer.cornerRadius = 8.0;
    [self.card addSubview:self.thumbnailView];

    self.titleLabel = [UILabel new];
    self.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    self.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.card addSubview:self.titleLabel];

    self.statusLabel = [UILabel new];
    self.statusLabel.font = [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightRegular];
    self.statusLabel.adjustsFontSizeToFitWidth = YES;
    self.statusLabel.minimumScaleFactor = 0.75;
    [self.card addSubview:self.statusLabel];

    self.detailLabel = [UILabel new];
    self.detailLabel.font = [UIFont monospacedDigitSystemFontOfSize:11.0 weight:UIFontWeightRegular];
    self.detailLabel.adjustsFontSizeToFitWidth = YES;
    self.detailLabel.minimumScaleFactor = 0.8;
    [self.card addSubview:self.detailLabel];

    self.percentLabel = [UILabel new];
    self.percentLabel.font = [UIFont monospacedDigitSystemFontOfSize:13.0 weight:UIFontWeightSemibold];
    self.percentLabel.textAlignment = NSTextAlignmentRight;
    [self.card addSubview:self.percentLabel];

    self.cancelButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImage *close = [UIImage systemImageNamed:@"xmark.circle.fill"];
    [self.cancelButton setImage:close forState:UIControlStateNormal];
    [self.cancelButton addTarget:self action:@selector(cancelTapped)
                forControlEvents:UIControlEventTouchUpInside];
    [self.card addSubview:self.cancelButton];

    self.retryButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.retryButton setImage:[UIImage systemImageNamed:@"arrow.clockwise.circle.fill"] forState:UIControlStateNormal];
    self.retryButton.hidden = YES;
    [self.retryButton addTarget:self action:@selector(retryTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.card addSubview:self.retryButton];

    self.pauseButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.pauseButton setImage:[UIImage systemImageNamed:@"pause.circle.fill"] forState:UIControlStateNormal];
    self.pauseButton.hidden = YES;
    [self.pauseButton addTarget:self action:@selector(pauseTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.card addSubview:self.pauseButton];

    self.progressView = [[UIProgressView alloc]
        initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.progressView.progressTintColor = UIColor.systemBlueColor;
    self.progressView.transform = CGAffineTransformMakeScale(1.0, 2.4);
    [self.card addSubview:self.progressView];
    [self applyTheme];
}

- (UIWindow *)keyWindow {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] ||
            scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow) return window;
        }
    }
    return nil;
}

static UIView *YTMACEPlayerHeaderIn(UIView *view, NSUInteger depth) {
    if ([NSStringFromClass(view.class) isEqualToString:@"YTMPlayerHeaderView"]) return view;
    if (depth == 0) return nil;
    for (UIView *child in view.subviews) {
        UIView *found = YTMACEPlayerHeaderIn(child, depth - 1);
        if (found != nil) return found;
    }
    return nil;
}

- (void)playerDidLayout:(UIView *)watchView {
    self.watchView = watchView;
    if (self.card.superview == nil || self.dragging) return;
    UIWindow *window = self.card.window;
    if (window == nil || (YTMACEWatchViewExpanded(watchView) == self.overPlayer &&
        fabs([self cardTopInWindow:window] - (self.card.center.y - CGRectGetHeight(self.card.bounds) * 0.5)) < 1.0)) return;
    [UIView animateWithDuration:0.4 delay:0.0 usingSpringWithDamping:0.86 initialSpringVelocity:0.0
        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
        animations:^{ [self applyTheme]; } completion:nil];
}

- (CGFloat)cardTopInWindow:(UIWindow *)window {
    CGFloat screen = CGRectGetHeight(window.bounds);
    CGFloat usual = screen - window.safeAreaInsets.bottom - 52.0 - YTMACEDownloadCardHeight - 8.0;
    UIView *watch = self.watchView;
    if (watch.window != window) return usual;
    if (YTMACEWatchViewExpanded(watch)) {
        // Over the artwork, just under the player's top buttons.
        UIView *header = YTMACEPlayerHeaderIn(watch, 6);
        CGFloat top = window.safeAreaInsets.top + 52.0;
        if (header.window == window)
            top = MAX(window.safeAreaInsets.top, CGRectGetMaxY([header convertRect:header.bounds toView:window]));
        return top < screen * 0.4 ? top + 8.0 : usual;
    }
    // Above the mini player when it's showing.
    UIView *mini = [watch respondsToSelector:@selector(miniPlayerView)]
        ? ((UIView *(*)(id, SEL))objc_msgSend)(watch, @selector(miniPlayerView)) : nil;
    if (mini.window != window) return usual;
    for (UIView *view = mini; view != nil; view = view.superview) if (view.hidden || view.alpha < 0.01) return usual;
    CGFloat top = CGRectGetMinY([mini convertRect:mini.bounds toView:window]);
    if (top < screen * 0.5 || top > screen - 20.0) return usual;
    return MIN(usual, top - YTMACEDownloadCardHeight - 8.0);
}

- (void)layoutCard {
    UIWindow *window = [self keyWindow];
    if (window == nil || self.card.superview == nil) return;
    self.overPlayer = YTMACEWatchViewExpanded(self.watchView);
    CGFloat width = MIN(CGRectGetWidth(window.bounds) - 24.0, 400.0);
    CGFloat height = YTMACEDownloadCardHeight;
    CGFloat x = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad
        ? 12.0 : (CGRectGetWidth(window.bounds) - width) * 0.5;
    CGRect target = CGRectMake(x, [self cardTopInWindow:window], width, height);
    self.card.bounds = CGRectMake(0.0, 0.0, width, height);
    self.card.center = CGPointMake(CGRectGetMidX(target), CGRectGetMidY(target));
    self.thumbnailView.frame = CGRectMake(8.0, 8.0, 85.0, 48.0);
    self.thumbnailView.layer.cornerRadius = 7.0;
    self.cancelButton.frame = CGRectMake(width - 32.0, 19.0, 26.0, 26.0);
    self.retryButton.frame = CGRectMake(width - 60.0, 19.0, 26.0, 26.0);
    self.pauseButton.frame = self.retryButton.frame;
    CGFloat textX = 103.0;
    CGFloat rightEdge = self.retryButton.hidden && self.pauseButton.hidden ? width - 38.0 : width - 66.0;
    self.percentLabel.frame = CGRectMake(rightEdge - 44.0, 9.0, 42.0, 18.0);
    CGFloat titleRight = self.percentLabel.hidden ? rightEdge : rightEdge - 48.0;
    self.titleLabel.frame = CGRectMake(textX, 9.0, MAX(40.0, titleRight - textX), 18.0);
    self.statusLabel.frame = CGRectMake(textX, 29.0, MAX(40.0, rightEdge - textX), 15.0);
    self.detailLabel.hidden = YES;
    self.progressView.frame = CGRectMake(textX, 50.0, MAX(0.0, rightEdge - textX), 3.0);
    self.progressView.layer.cornerRadius = 1.5;
    self.progressView.clipsToBounds = YES;
}

- (void)hideCardAnimated {
    [self.positionTimer invalidate];
    self.positionTimer = nil;
    [UIView animateWithDuration:0.22 delay:0.0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.card.alpha = 0.0;
        self.card.transform = CGAffineTransformMakeTranslation(0.0, self.overPlayer ? -40.0 : 40.0);
    } completion:^(BOOL finished) {
        (void)finished;
        if (self.card.alpha > 0.01) return;
        [self.card removeFromSuperview];
        self.card.transform = CGAffineTransformIdentity;
    }];
}

- (void)setPlaylistRunning:(BOOL)running {
    if (_playlistRunning == running) return;
    _playlistRunning = running;
    if (running) return;
    self.userHidden = NO;
    if (self.items.count != 0) [self renderItem:self.items[self.visibleIdentifier] ?: self.items[self.activeIdentifiers.firstObject]];
}

- (void)setSuppressed:(BOOL)suppressed {
    if (_suppressed == suppressed) return;
    _suppressed = suppressed;
    if (suppressed) {
        [self hideCardAnimated];
    } else if (self.items.count != 0 && !self.userHidden) {
        [self renderItem:self.items[self.visibleIdentifier] ?: self.items[self.activeIdentifiers.firstObject]];
    }
}

- (void)cardPanned:(UIPanGestureRecognizer *)pan {
    // Swiped toward the nearest edge: up over the player, down otherwise.
    CGFloat direction = self.overPlayer ? -1.0 : 1.0;
    CGFloat dy = [pan translationInView:self.card.superview].y * direction;
    if (pan.state == UIGestureRecognizerStateBegan) self.dragging = YES;
    if (pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged) {
        self.card.transform = CGAffineTransformMakeTranslation(0.0, MAX(0.0, dy) * direction);
        self.card.alpha = 1.0 - MIN(0.6, MAX(0.0, dy) / 120.0);
        return;
    }
    if (pan.state != UIGestureRecognizerStateEnded && pan.state != UIGestureRecognizerStateCancelled) return;
    self.dragging = NO;
    if (dy > 40.0 || [pan velocityInView:self.card.superview].y * direction > 500.0) {
        self.userHidden = YES;
        YTMACEDownloadLog(@"progress", @"card hidden by swipe active=%lu", (unsigned long)self.items.count);
        [self hideCardAnimated];
        return;
    }
    [UIView animateWithDuration:0.25 animations:^{
        self.card.alpha = 1.0;
        self.card.transform = CGAffineTransformIdentity;
    }];
}

- (void)attach {
    UIWindow *window = [self keyWindow];
    if (window == nil || self.suppressed || self.userHidden) return;
    if (self.card.superview != window) {
        [self.card removeFromSuperview];
        [window addSubview:self.card];
    }
    [window bringSubviewToFront:self.card];
    [self applyTheme];
    [self layoutCard];
    [self.positionTimer invalidate];
    __weak YTMACEDownloadProgressView *weakSelf = self;
    self.positionTimer = [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:YES
        block:^(NSTimer *timer) {
            (void)timer;
            [weakSelf layoutCard];
        }];
    if (self.card.alpha < 1.0 && !self.dragging) {
        self.card.transform = CGAffineTransformMakeTranslation(0.0, self.overPlayer ? -18.0 : 18.0);
        [UIView animateWithDuration:0.32 delay:0.0
            usingSpringWithDamping:0.82 initialSpringVelocity:0.2
            options:UIViewAnimationOptionBeginFromCurrentState animations:^{
                self.card.alpha = 1.0;
                self.card.transform = CGAffineTransformIdentity;
            } completion:nil];
    }
}

- (void)renderItem:(YTMACEDownloadProgressItem *)item {
    if (item == nil) return;
    [self attach];
    [self applyTheme];
    self.titleLabel.text = item.title;
    NSString *count = @"";
    if (self.activeIdentifiers.count > 1) {
        NSUInteger failed = 0;
        for (NSString *identifier in self.activeIdentifiers) {
            if (self.items[identifier].failed) failed++;
        }
        NSUInteger running = self.activeIdentifiers.count - failed;
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        if (running != 0) [parts addObject:[NSString stringWithFormat:YTMACELocalized(@"%lu downloading"), (unsigned long)running]];
        if (failed != 0) [parts addObject:[NSString stringWithFormat:YTMACELocalized(@"%lu failed"), (unsigned long)failed]];
        count = [@"  •  " stringByAppendingString:[parts componentsJoinedByString:@" · "]];
    }
    NSString *bytes = @"";
    if (item.downloadedBytes > 0) {
        NSString *done = [NSByteCountFormatter stringFromByteCount:item.downloadedBytes
            countStyle:NSByteCountFormatterCountStyleFile];
        if (item.totalBytes > 0) {
            NSString *total = [NSByteCountFormatter stringFromByteCount:item.totalBytes
                countStyle:NSByteCountFormatterCountStyleFile];
            bytes = [NSString stringWithFormat:@"  •  %@ / %@", done, total];
        } else {
            bytes = [NSString stringWithFormat:@"  •  %@", done];
        }
    }
    if (item.failed) bytes = @"";
    NSString *stageText = item.failed && item.detail.length != 0
        ? [NSString stringWithFormat:@"%@ · %@", item.stage, item.detail] : item.stage;
    if (item.paused) stageText = YTMACELocalized(@"Paused");
    self.statusLabel.textColor = item.failed ? UIColor.systemRedColor : UIColor.secondaryLabelColor;
    NSString *detail = [bytes stringByReplacingOccurrencesOfString:@"  •  " withString:@""];
    NSString *summary = [count stringByReplacingOccurrencesOfString:@"  •  " withString:@""];
    NSMutableArray<NSString *> *details = [NSMutableArray array];
    if (detail.length != 0) [details addObject:detail];
    if (summary.length != 0) [details addObject:summary];
    [details insertObject:stageText atIndex:0];
    self.statusLabel.text = [details componentsJoinedByString:@" · "];
    self.retryButton.hidden = !item.failed || self.retryHandler == nil;
    self.pauseButton.hidden = self.pauseHandler == nil || !YTMACEDownloadItemPausable(item);
    [self.pauseButton setImage:[UIImage systemImageNamed:item.paused ? @"play.circle.fill" : @"pause.circle.fill"]
                      forState:UIControlStateNormal];
    self.percentLabel.hidden = item.failed;
    [self layoutCard];
    double progress = isfinite(item.progress)
        ? MIN(MAX(item.progress, 0.0), 1.0) : 0.0;
    self.percentLabel.text = [NSString stringWithFormat:@"%.0f%%", progress * 100.0];
    BOOL sameItem = [self.renderedIdentifier isEqualToString:item.identifier];
    if (sameItem && progress > self.progressView.progress) {
        [UIView animateWithDuration:0.35 delay:0.0
                            options:UIViewAnimationOptionCurveLinear |
                                    UIViewAnimationOptionBeginFromCurrentState |
                                    UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            [self.progressView setProgress:(float)progress animated:NO];
            [self.progressView layoutIfNeeded];
        } completion:nil];
    } else {
        [self.progressView setProgress:(float)progress animated:NO];
    }
    self.renderedIdentifier = [item.identifier copy];
    self.thumbnailView.image = item.thumbnail;
    self.cancelButton.hidden = !item.failed && ([item.stage isEqualToString:YTMACELocalized(@"Merging")] ||
        [item.stage isEqualToString:YTMACELocalized(@"Complete")] ||
        [item.stage isEqualToString:YTMACELocalized(@"Cancelled")]);
    if ([item.stage isEqualToString:YTMACELocalized(@"Downloading audio")]) {
        self.progressView.progressTintColor = UIColor.systemPurpleColor;
    } else if ([item.stage isEqualToString:YTMACELocalized(@"Downloading video")]) {
        self.progressView.progressTintColor = UIColor.systemBlueColor;
    } else if ([item.stage isEqualToString:YTMACELocalized(@"Merging")]) {
        self.progressView.progressTintColor = UIColor.systemOrangeColor;
    } else if ([item.stage isEqualToString:YTMACELocalized(@"Complete")]) {
        self.progressView.progressTintColor = UIColor.systemGreenColor;
    }
    if (item.paused) self.progressView.progressTintColor = UIColor.systemGrayColor;
    if (item.failed) self.progressView.progressTintColor = UIColor.systemRedColor;
}

- (void)postChange {
    [NSNotificationCenter.defaultCenter postNotificationName:YTMACEDownloadJobsDidChangeNotification object:self];
}

- (NSArray<NSDictionary *> *)jobSnapshot {
    NSMutableArray<NSDictionary *> *jobs = [NSMutableArray array];
    for (NSString *identifier in self.activeIdentifiers) {
        YTMACEDownloadProgressItem *item = self.items[identifier];
        if (item == nil) continue;
        [jobs addObject:@{
            @"identifier": item.identifier,
            @"title": item.title ?: @"",
            @"stage": item.stage ?: @"",
            @"progress": @(item.progress),
            @"downloadedBytes": @(item.downloadedBytes),
            @"totalBytes": @(item.totalBytes),
            @"failed": @(item.failed),
            @"paused": @(item.paused),
            @"pausable": @(self.pauseHandler != nil && YTMACEDownloadItemPausable(item)),
            @"detail": item.detail ?: @"",
            @"thumbnail": item.thumbnail ?: (id)NSNull.null
        }];
    }
    return jobs;
}

- (void)removeItem:(NSString *)identifier {
    if (self.items[identifier] == nil) return;
    NSUInteger removedIndex = [self.activeIdentifiers indexOfObject:identifier];
    [self.items removeObjectForKey:identifier];
    [self.activeIdentifiers removeObject:identifier];
    [self postChange];
    if (self.items.count != 0) {
        if ([self.visibleIdentifier isEqualToString:identifier] ||
            self.items[self.visibleIdentifier] == nil) {
            NSUInteger nextIndex = removedIndex == NSNotFound ? 0 :
                MIN(removedIndex, self.activeIdentifiers.count - 1);
            self.visibleIdentifier = self.activeIdentifiers[nextIndex];
        }
        [self renderItem:self.items[self.visibleIdentifier]];
        [self layoutCard];
        return;
    }
    self.visibleIdentifier = nil;
    if (!self.playlistRunning) self.userHidden = NO;
    [self.positionTimer invalidate];
    self.positionTimer = nil;
    [UIView animateWithDuration:0.22 animations:^{
        self.card.alpha = 0.0;
        self.card.transform = CGAffineTransformMakeTranslation(0.0, self.overPlayer ? -14.0 : 14.0);
    } completion:^(BOOL finished) {
        (void)finished;
        if (self.items.count != 0) return;
        [self.card removeFromSuperview];
        self.card.transform = CGAffineTransformIdentity;
    }];
}

- (void)cancelOrDismissJob:(NSString *)identifier {
    YTMACEDownloadProgressItem *item = self.items[identifier];
    if (item == nil) return;
    YTMACEDownloadLog(identifier, @"user %@ stage=%@", item.failed ? @"dismissed" : @"cancelled", item.stage);
    if (item.failed) {
        [self removeItem:identifier];
    } else if (self.cancelHandler != nil) {
        self.cancelHandler(identifier);
    }
}

- (void)dismissFailedJob:(NSString *)identifier {
    YTMACEDownloadProgressItem *item = identifier.length != 0 ? self.items[identifier] : nil;
    if (item.failed) [self removeItem:identifier];
}

- (void)retryJob:(NSString *)identifier {
    YTMACEDownloadProgressItem *item = self.items[identifier];
    if (item == nil || !item.failed || self.retryHandler == nil) return;
    [self removeItem:identifier];
    self.retryHandler(identifier);
}

- (void)togglePauseJob:(NSString *)identifier {
    YTMACEDownloadProgressItem *item = self.items[identifier];
    if (!YTMACEDownloadItemPausable(item) || self.pauseHandler == nil) return;
    BOOL pause = !item.paused;
    if (!self.pauseHandler(identifier, pause)) return;
    item.paused = pause;
    YTMACEDownloadLog(identifier, @"user %@", pause ? @"paused" : @"resumed");
    [[UISelectionFeedbackGenerator new] selectionChanged];
    if ([self.visibleIdentifier isEqualToString:identifier]) [self renderItem:item];
    [self postChange];
}

- (void)loadThumbnailForItem:(YTMACEDownloadProgressItem *)item {
    if (item.thumbnailURL == nil) return;
    NSString *identifier = item.identifier;
    NSURLSessionDataTask *task = [NSURLSession.sharedSession
        dataTaskWithURL:item.thumbnailURL completionHandler:^(NSData *data,
            NSURLResponse *response, NSError *error) {
        (void)response;
        if (error != nil || data.length == 0) return;
        UIImage *image = [UIImage imageWithData:data];
        if (image == nil) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            YTMACEDownloadProgressItem *current = self.items[identifier];
            current.thumbnail = image;
            if ([self.visibleIdentifier isEqualToString:identifier]) [self renderItem:current];
            [self postChange];
        });
    }];
    [task resume];
}

- (void)cancelPendingDismiss {
    if (self.suppressed || self.userHidden || self.dragging) return;
    [self.card.layer removeAllAnimations];
    self.card.alpha = 1.0;
    self.card.transform = CGAffineTransformIdentity;
}

- (void)beginJob:(NSString *)identifier
           title:(NSString *)title
    thumbnailURL:(NSURL *)thumbnailURL {
    dispatch_async(dispatch_get_main_queue(), ^{
        YTMACEDownloadProgressItem *item = [YTMACEDownloadProgressItem new];
        item.identifier = identifier;
        item.title = title.length != 0 ? title : YTMACELocalized(@"YouTube Download");
        item.stage = YTMACELocalized(@"Preparing");
        item.thumbnailURL = thumbnailURL;
        self.items[identifier] = item;
        [self.activeIdentifiers removeObject:identifier];
        [self.activeIdentifiers addObject:identifier];
        self.visibleIdentifier = identifier;
        if (!self.playlistRunning) self.userHidden = NO;
        [self cancelPendingDismiss];
        [self renderItem:item];
        [self layoutCard];
        [self loadThumbnailForItem:item];
        [self postChange];
    });
}

- (void)updateJob:(NSString *)identifier
            stage:(NSString *)stage
         progress:(double)progress
  downloadedBytes:(int64_t)downloadedBytes
       totalBytes:(int64_t)totalBytes {
    dispatch_async(dispatch_get_main_queue(), ^{
        YTMACEDownloadProgressItem *item = self.items[identifier];
        if (item == nil) return;
        BOOL sameStage = [item.stage isEqualToString:stage];
        item.stage = stage;
        // A new task (like the fallback downloader) starts running, so it's no longer paused.
        if (item.paused && !YTMACEDownloadStagePausable(stage)) item.paused = NO;
        double nextProgress = isfinite(progress)
            ? MIN(MAX(progress, 0.0), 1.0) : 0.0;
        int64_t nextBytes = MAX(downloadedBytes, 0);
        item.progress = sameStage ? MAX(item.progress, nextProgress) : nextProgress;
        item.downloadedBytes = sameStage ? MAX(item.downloadedBytes, nextBytes) : nextBytes;
        item.totalBytes = MAX(totalBytes, 0);
        if ([self.visibleIdentifier isEqualToString:identifier]) [self renderItem:item];
        [self postChange];
    });
}

- (void)finishJob:(NSString *)identifier
          success:(BOOL)success
          message:(NSString *)message {
    dispatch_async(dispatch_get_main_queue(), ^{
        YTMACEDownloadProgressItem *item = self.items[identifier];
        if (item == nil) return;
        BOOL cancelled = !success && [message isEqualToString:YTMACELocalized(@"Cancelled")];
        item.paused = NO;
        item.stage = success ? YTMACELocalized(@"Complete")
            : (cancelled ? YTMACELocalized(@"Cancelled") : YTMACELocalized(@"Failed"));
        item.failed = !success && !cancelled;
        if (item.failed && message.length != 0 && ![message isEqualToString:YTMACELocalized(@"Failed")]) item.detail = message;
        item.progress = success ? 1.0 : item.progress;
        if (item.failed) {
            YTMACEDownloadLog(identifier, @"kept failed job on card detail=%@", item.detail ?: @"");
            self.visibleIdentifier = identifier;
            if (!self.playlistRunning) self.userHidden = NO;
            [self renderItem:item];
            [self postChange];
            return;
        }
        if ([self.visibleIdentifier isEqualToString:identifier]) [self renderItem:item];
        [self postChange];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{
            if (self.items[identifier] == item) [self removeItem:identifier];
        });
    });
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (![gestureRecognizer isKindOfClass:UIPanGestureRecognizer.class]) return YES;
    CGPoint velocity = [(UIPanGestureRecognizer *)gestureRecognizer velocityInView:self.card];
    return velocity.y * (self.overPlayer ? -1.0 : 1.0) > fabs(velocity.x);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldReceiveTouch:(UITouch *)touch {
    (void)gestureRecognizer;
    return ![touch.view isDescendantOfView:self.cancelButton] &&
        ![touch.view isDescendantOfView:self.retryButton] &&
        ![touch.view isDescendantOfView:self.pauseButton];
}

- (void)cycleTapped {
    if (self.activeIdentifiers.count < 2) return;
    NSUInteger index = [self.activeIdentifiers indexOfObject:self.visibleIdentifier];
    NSUInteger nextIndex = index == NSNotFound ? 0 :
        (index + 1) % self.activeIdentifiers.count;
    self.visibleIdentifier = self.activeIdentifiers[nextIndex];
    [self renderItem:self.items[self.visibleIdentifier]];
    UISelectionFeedbackGenerator *feedback = [UISelectionFeedbackGenerator new];
    [feedback selectionChanged];
}

- (void)cancelTapped {
    NSString *identifier = self.visibleIdentifier;
    if (identifier.length != 0) [self cancelOrDismissJob:identifier];
}

- (void)retryTapped {
    NSString *identifier = self.visibleIdentifier;
    if (identifier.length != 0) [self retryJob:identifier];
}

- (void)pauseTapped {
    NSString *identifier = self.visibleIdentifier;
    if (identifier.length != 0) [self togglePauseJob:identifier];
}

@end
