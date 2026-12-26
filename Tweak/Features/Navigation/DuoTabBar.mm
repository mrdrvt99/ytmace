// YouTube Music's tabs in the iPhone Duo's system vertical tab bar.
//
// On the Duo (iOS 27.1 and later) the system draws a tab bar controller's tabs
// in the vertical bar beside the status items: a glass column that expands
// with labels when held or dragged. YouTube Music keeps its own bottom bar
// (YTPivotBarView) there instead, under the status column.
//
// While the vertical bar shows, YouTube's tabs are mirrored into the system bar
// with DuoKit's DUOMirroredTabBar (Vendor/DuoKit). Choosing a tab presses
// YouTube's own tab, so YouTube's navigation runs unchanged; YouTube's column
// stays laid out but is not drawn or touchable. Unfolded portrait has no
// vertical bar, so there the tabs go to the system's floating bottom tab bar.
// On other iPhones nothing changes.
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "DuoKit.h"
#import "../../YTMACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadLog.h"

void YTMACESelectPivotItem(UIView *item);

NSString * const YTMACEDuoNativeTabBarKey = @"YTMACE.Preference.Tabs.DuoNativeBar";

// YTMACE draws some tabs' icons and labels in its own views, with YouTube's
// button image and title hidden or empty (TabBarHooks.mm): its own tab with
// the first pair of tags, and added tabs such as History with the second.
static const NSInteger YTMACETabIconTags[] = {0x59414345, 0x59414349};
static const NSInteger YTMACETabLabelTags[] = {0x59414347, 0x5941434A};

#pragma mark - Reading YouTube's tabs

static void YTMACECollectItems(UIView *view, NSMutableArray<UIView *> *items) {
    for (UIView *subview in view.subviews) {
        if ([NSStringFromClass(subview.class) isEqualToString:@"YTPivotBarItemView"]) {
            if (!subview.hidden && CGRectGetWidth(subview.bounds) > 0.0) [items addObject:subview];
            continue;
        }
        YTMACECollectItems(subview, items);
    }
}

static NSArray<UIView *> *YTMACEBarItems(UIView *bar) {
    NSMutableArray<UIView *> *items = [NSMutableArray array];
    YTMACECollectItems(bar, items);
    [items sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGRect fa = [a convertRect:a.bounds toView:bar];
        CGRect fb = [b convertRect:b.bounds toView:bar];
        if (fabs(CGRectGetMinY(fa) - CGRectGetMinY(fb)) > 1.0) {
            return CGRectGetMinY(fa) < CGRectGetMinY(fb) ? NSOrderedAscending : NSOrderedDescending;
        }
        return CGRectGetMinX(fa) < CGRectGetMinX(fb) ? NSOrderedAscending : NSOrderedDescending;
    }];
    return items;
}

static UIButton *YTMACEItemButton(UIView *item) {
    SEL selector = NSSelectorFromString(@"navigationButton");
    id button = [item respondsToSelector:selector] ? ((id (*)(id, SEL))objc_msgSend)(item, selector) : nil;
    return [button isKindOfClass:UIButton.class] ? button : nil;
}

static NSString *YTMACEItemTitle(UIView *item) {
    for (NSInteger tag : YTMACETabLabelTags) {
        UILabel *custom = (UILabel *)[item viewWithTag:tag];
        if ([custom isKindOfClass:UILabel.class] && custom.text.length) return custom.text;
    }
    NSString *title = YTMACEItemButton(item).titleLabel.text;
    if (title.length) return title;
    for (UIView *subview in item.subviews) {
        if (subview.accessibilityLabel.length) return subview.accessibilityLabel;
    }
    return item.accessibilityLabel ?: @"";
}

static UIImage *YTMACEItemImage(UIView *item) {
    for (NSInteger tag : YTMACETabIconTags) {
        UIImageView *custom = (UIImageView *)[item viewWithTag:tag];
        if ([custom isKindOfClass:UIImageView.class] && !custom.hidden && custom.image) return custom.image;
    }
    UIButton *button = YTMACEItemButton(item);
    return button.imageView.image ?: button.currentImage;
}

static BOOL YTMACEItemSelected(UIView *item) {
    SEL selector = NSSelectorFromString(@"isSelected");
    if ([item respondsToSelector:selector] && ((BOOL (*)(id, SEL))objc_msgSend)(item, selector)) return YES;
    return (item.accessibilityTraits & UIAccessibilityTraitSelected) != 0;
}

#pragma mark - Mirroring

static DUOMirroredTabBar *YTMACEDuoTabs;
static __weak UIView *YTMACEDuoBar;
static NSPointerArray *YTMACEDuoItems;
// YouTube shows a filled icon on the selected tab only, so each tab's outline
// and filled icons are remembered by title as they appear.
static NSMutableDictionary<NSString *, UIImage *> *YTMACEDuoIcons;
static NSMutableDictionary<NSString *, UIImage *> *YTMACEDuoSelectedIcons;

// With YTMACE's debug logs on, records each change in what one bar decided
// and why, so a case seen only on a phone can be read back from its log.
static void YTMACELogDuoDecision(UIView *bar, NSString *decision) {
    static NSMapTable<UIView *, NSString *> *last;
    if (last == nil) last = [NSMapTable weakToStrongObjectsMapTable];
    if ([[last objectForKey:bar] isEqualToString:decision]) return;
    [last setObject:decision forKey:bar];
    YTMACEDebugLog(@"duo-tabs", @"bar %p %@ frame=%@ window=%@ %@", bar, decision,
                   NSStringFromCGRect([bar convertRect:bar.bounds toView:nil]),
                   NSStringFromClass(bar.window.class), NSStringFromCGRect(bar.window.bounds));
}

// While the system bar has the tabs, Music's own bar is parked just below the
// screen (YTMACEContentPivotFrame), so "showing" means only that Music itself
// hasn't hidden it.
static const void *YTMACEDuoParkedKey = &YTMACEDuoParkedKey;
// The player's layout, from YTMWatchView: 1 mini player, 6 nothing playing,
// 0 not known yet. Anything else is the player itself, which covers the tabs.
static const void *YTMACEWatchLayoutKey = &YTMACEWatchLayoutKey;

static BOOL YTMACEPlayerCoversTabs(UIView *bar) {
    for (UIView *view in bar.superview.subviews) {
        if (![NSStringFromClass(view.class) isEqualToString:@"YTMWatchView"]) continue;
        long long layout = [objc_getAssociatedObject(view, YTMACEWatchLayoutKey) longLongValue];
        return layout != 0 && layout != 1 && layout != 6;
    }
    return NO;
}

static BOOL YTMACEDuoBarShowing(UIView *bar) {
    // Music hides its bar while the full player is open.
    UIView *content = bar.superview;
    if ([content respondsToSelector:@selector(pivotBarVisible)] &&
        !((BOOL (*)(id, SEL))objc_msgSend)(content, @selector(pivotBarVisible))) return NO;
    if (YTMACEPlayerCoversTabs(bar)) return NO;
    if (![objc_getAssociatedObject(bar, YTMACEDuoParkedKey) boolValue]) return DUOViewShowing(bar);
    if (bar.window == nil) return NO;
    for (UIView *current = bar; current != nil; current = current.superview) {
        if (current.hidden || current.alpha < 0.01) return NO;
    }
    return YES;
}

static void YTMACESetDuoParked(UIView *bar, BOOL parked) {
    if ([objc_getAssociatedObject(bar, YTMACEDuoParkedKey) boolValue] == parked) return;
    objc_setAssociatedObject(bar, YTMACEDuoParkedKey, @(parked), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [bar.superview setNeedsLayout];
    // The player lays its minimized frame out for the current layout again.
    for (UIView *view in bar.superview.subviews) {
        if (![NSStringFromClass(view.class) isEqualToString:@"YTMWatchView"]) continue;
        [view setNeedsLayout];
        SEL relayout = @selector(layoutMiniPlayerFramesForLayout:);
        id layout = [view respondsToSelector:@selector(currentLayout)] ? [view valueForKey:@"currentLayout"] : nil;
        if (layout != nil && [view respondsToSelector:relayout])
            ((void (*)(id, SEL, long long))objc_msgSend)(view, relayout, [layout longLongValue]);
    }
}

static void YTMACEUpdateDuoTabs(UIView *bar) {
    BOOL enabled = YTMACEFeatureEnabled(YTMACEDuoNativeTabBarKey);
    BOOL showing = YTMACEDuoBarShowing(bar);
    NSArray<UIView *> *items = enabled && showing ? YTMACEBarItems(bar) : @[];
    NSInteger edge = DUOVerticalBarEdge(bar.window);
    // Unfolded portrait has no vertical bar; on a Duo the system's floating
    // bottom tab bar takes YouTube's tabs there, so every pose has the same
    // bar. Other iPhones keep YouTube's own bar.
    DUOObserveHinge(bar);
    BOOL bottomBar = DUOIsDuo();
    if (items.count == 0 || (edge == 0 && !bottomBar)) {
        YTMACELogDuoDecision(bar, [NSString stringWithFormat:@"youtube column: enabled=%d showing=%d items=%lu edge=%ld alpha=%.2f hidden=%d",
                                   enabled, showing, (unsigned long)items.count, (long)edge, bar.alpha, bar.hidden]);
        if (YTMACEDuoBar == bar || YTMACEDuoBar == nil) [YTMACEDuoTabs hide];
        DUOSetViewCovered(bar, NO);
        YTMACESetDuoParked(bar, NO);
        return;
    }
    if (YTMACEDuoTabs == nil) {
        YTMACEDuoIcons = [NSMutableDictionary dictionary];
        YTMACEDuoSelectedIcons = [NSMutableDictionary dictionary];
        YTMACEDuoTabs = [[DUOMirroredTabBar alloc] initWithSelectHandler:^(NSUInteger index) {
            UIView *item = index < YTMACEDuoItems.count
                ? (__bridge UIView *)[YTMACEDuoItems pointerAtIndex:index] : nil;
            if (item != nil) YTMACESelectPivotItem(item);
        }];
    }
    YTMACEDuoBar = bar;
    YTMACEDuoItems = [NSPointerArray weakObjectsPointerArray];
    NSMutableArray<DUOMirroredTab *> *tabs = [NSMutableArray array];
    NSUInteger selectedIndex = NSNotFound;
    for (UIView *item in items) {
        NSString *title = YTMACEItemTitle(item);
        BOOL selected = YTMACEItemSelected(item);
        if (selected) selectedIndex = tabs.count;
        UIImage *image = YTMACEItemImage(item);
        if (image != nil) (selected ? YTMACEDuoSelectedIcons : YTMACEDuoIcons)[title] = image;
        [tabs addObject:[DUOMirroredTab tabWithTitle:title
                                               image:YTMACEDuoIcons[title]
                                       selectedImage:YTMACEDuoSelectedIcons[title]]];
        [YTMACEDuoItems addPointer:(__bridge void *)item];
    }
    YTMACEDuoTabs.showsBottomBar = bottomBar;
    BOOL shown = [YTMACEDuoTabs showTabs:tabs selectedIndex:selectedIndex inWindow:bar.window];
    YTMACELogDuoDecision(bar, [NSString stringWithFormat:@"%@: %lu tabs, edge=%ld",
                               shown ? @"system bar" : @"youtube column (system bar refused)",
                               (unsigned long)tabs.count, (long)edge]);
    DUOSetViewCovered(bar, shown);
    YTMACESetDuoParked(bar, shown);
}

// Layout runs often; update once per run loop turn.
static void YTMACEScheduleDuoTabs(UIView *bar) {
    static NSHashTable<UIView *> *pending;
    if (pending == nil) pending = [NSHashTable weakObjectsHashTable];
    if ([pending containsObject:bar]) return;
    [pending addObject:bar];
    __weak UIView *weakBar = bar;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *strongBar = weakBar;
        if (strongBar == nil) return;
        [pending removeObject:strongBar];
        YTMACEUpdateDuoTabs(strongBar);
    });
}

static UIView *YTMACEFloatingBarAncestor(UIView *view) {
    for (UIView *current = view; current != nil; current = current.superview) {
        if ([NSStringFromClass(current.class) isEqualToString:@"YTPivotBarView"]) return current;
    }
    return nil;
}

#pragma mark - Hooks

static IMP YTMACEOrigFloatingLayout;
static IMP YTMACEOrigFloatingMoveToWindow;

static void YTMACEFloatingLayout(UIView *self, SEL _cmd) {
    ((void (*)(id, SEL))YTMACEOrigFloatingLayout)(self, _cmd);
    YTMACEScheduleDuoTabs(self);
}

static void YTMACEFloatingMoveToWindow(UIView *self, SEL _cmd) {
    if (YTMACEOrigFloatingMoveToWindow) ((void (*)(id, SEL))YTMACEOrigFloatingMoveToWindow)(self, _cmd);
    YTMACEScheduleDuoTabs(self);
}

// Music lays its pages and mini player out above its bar; with the bar parked
// below the screen they take the space it used.
static IMP YTMACEOrigContentPivotFrame;
static CGRect YTMACEContentPivotFrame(UIView *self, SEL _cmd) {
    CGRect frame = ((CGRect (*)(id, SEL))YTMACEOrigContentPivotFrame)(self, _cmd);
    UIView *bar = [self respondsToSelector:@selector(pivotBarView)]
        ? ((UIView *(*)(id, SEL))objc_msgSend)(self, @selector(pivotBarView)) : nil;
    if (bar != nil && [objc_getAssociatedObject(bar, YTMACEDuoParkedKey) boolValue]) {
        frame.origin.y = CGRectGetHeight(self.bounds);
    }
    return frame;
}

static UIView *YTMACEContentPivotBar(UIView *content) {
    UIView *bar = [content respondsToSelector:@selector(pivotBarView)]
        ? ((UIView *(*)(id, SEL))objc_msgSend)(content, @selector(pivotBarView)) : nil;
    return [objc_getAssociatedObject(bar, YTMACEDuoParkedKey) boolValue] ? bar : nil;
}

static IMP YTMACEOrigContentInsets;
static UIEdgeInsets YTMACEContentInsets(UIView *self, SEL _cmd) {
    UIEdgeInsets insets = ((UIEdgeInsets (*)(id, SEL))YTMACEOrigContentInsets)(self, _cmd);
    UIView *bar = YTMACEContentPivotBar(self);
    if (bar != nil) insets.bottom = MAX(0.0, insets.bottom - CGRectGetHeight(bar.bounds));
    return insets;
}

// With pages under the column, lists still keep its inset and center their
// full-width rows in what's left. Cancel it on the sides.
static BOOL YTMACEDuoPagesFullWidth(UIView *view) {
    if (!DUOIsDuo() || !YTMACEFeatureEnabled(@"YTMACE.Preference.Music.DuoLayout")) return NO;
    if (view.window == nil || DUOVerticalBarEdge(view.window) == 0) return NO;
    for (UIView *current = view.superview; current != nil; current = current.superview) {
        if ([NSStringFromClass(current.class) isEqualToString:@"YTMContentView"])
            return YTMACEContentPivotBar(current) == nil;
    }
    return NO;
}

static IMP YTMACEOrigListLayout;
static void YTMACEListLayout(UIScrollView *self, SEL _cmd) {
    ((void (*)(id, SEL))YTMACEOrigListLayout)(self, _cmd);
    if (!YTMACEDuoPagesFullWidth(self)) return;
    UIEdgeInsets safe = self.safeAreaInsets;
    UIEdgeInsets inset = self.contentInset;
    if (inset.left != -safe.left || inset.right != -safe.right) {
        inset.left = -safe.left;
        inset.right = -safe.right;
        self.contentInset = inset;
    }
}

// Called after YTMContentView's layout (hooked in MusicInterfaceHooks.mm).
extern "C" void YTMACEDuoContentLayout(UIView *self) {
    if (!DUOIsDuo() || DUOVerticalBarEdge(self.window) == 0) return;
    BOOL parked = YTMACEContentPivotBar(self) != nil;
    // The side tabs need the layout; with Music's own bar it's a setting.
    if (!parked && !YTMACEFeatureEnabled(@"YTMACE.Preference.Music.DuoLayout")) {
        return;
    }
    UIView *browse = [self respondsToSelector:@selector(browseView)]
        ? ((UIView *(*)(id, SEL))objc_msgSend)(self, @selector(browseView)) : nil;
    UIView *container = browse.superview == self ? browse : nil;
    for (UIView *view in self.subviews) {
        if ([NSStringFromClass(view.class) isEqualToString:@"YTMBrowseContainerView"]) container = view;
    }
    if (container == nil) return;
    NSInteger edge = DUOVerticalBarEdge(self.window);
    // Music sizes rows to the page width but lays them out inside the safe
    // area, so with the column as a safe-area inset every row hung half the
    // column off each side.
    if (parked) {
        // The side tabs fill the column, so pages stop at it.
        CGRect frame = self.bounds;
        if (edge == 2) frame.size.width -= DUOVerticalBarColumnWidth;
        else if (edge == 1) { frame.origin.x += DUOVerticalBarColumnWidth; frame.size.width -= DUOVerticalBarColumnWidth; }
        if (!CGRectEqualToRect(container.frame, frame)) container.frame = frame;
    } else {
        // Pages run the full width, under the column, without its inset.
        CGRect frame = container.frame;
        frame.origin.x = 0.0;
        frame.size.width = CGRectGetWidth(self.bounds);
        if (!CGRectEqualToRect(container.frame, frame)) container.frame = frame;
    }
    UIViewController *pages = nil;
    for (UIResponder *responder = container.subviews.firstObject; responder != nil; responder = responder.nextResponder) {
        if ([responder isKindOfClass:[UIViewController class]]) { pages = (UIViewController *)responder; break; }
    }
    UIEdgeInsets extra = UIEdgeInsetsZero;
    if (!parked && edge == 2) extra.right = -DUOVerticalBarColumnWidth;
    else if (!parked && edge == 1) extra.left = -DUOVerticalBarColumnWidth;
    if (pages != nil && !UIEdgeInsetsEqualToEdgeInsets(pages.additionalSafeAreaInsets, extra))
        pages.additionalSafeAreaInsets = extra;
    YTMACEDebugLog(@"duo-tabs", @"content insets %@ browse %@", NSStringFromUIEdgeInsets(YTMACEContentInsets(self, @selector(contentInsets))),
                   NSStringFromCGRect(container.frame));
}

// The player's minimized frame: no bar to sit above, and it stops short of the
// vertical bar's column.
static BOOL YTMACEWatchBarParked(UIView *watch) {
    UIView *bar = [watch respondsToSelector:@selector(pivotBarView)]
        ? ((UIView *(*)(id, SEL))objc_msgSend)(watch, @selector(pivotBarView)) : nil;
    return [objc_getAssociatedObject(bar, YTMACEDuoParkedKey) boolValue];
}

static IMP YTMACEOrigWatchPivotHeight;
static double YTMACEWatchPivotHeight(UIView *self, SEL _cmd) {
    if (YTMACEWatchBarParked(self)) return 0.0;
    return ((double (*)(id, SEL))YTMACEOrigWatchPivotHeight)(self, _cmd);
}

// Where the lowered mini player's top edge is (window points), or 0 when the
// mini player wasn't lowered. Pages' "+ New" button keeps clear of it.
static CGFloat YTMACELoweredMiniTop;

// Music places the mini player at miniPlayerBottomOffset: the view's height
// minus pivotBarHeight, the mini player's 64, the network bar, the page
// insets provider's additionalStickyBottomInset (when _enablePebblesSupport
// is on) and 8 more for the floating mini player style. With the floating
// tab bar the provider's inset is the bar again, so the bar is counted twice
// and the mini player sits a whole bar too high. Give that inset back.
static BOOL YTMACEMiniCorrected;

static BOOL YTMACEWatchBoolIvar(id view, const char *name) {
    Ivar ivar = class_getInstanceVariable(object_getClass(view), name);
    if (ivar == NULL) return NO;
    const char *type = ivar_getTypeEncoding(ivar);
    if (type == NULL || (type[0] != 'B' && type[0] != 'c')) return NO;
    return *((unsigned char *)(__bridge void *)view + ivar_getOffset(ivar)) != 0;
}

// What MusicInterfaceHooks.mm adds to additionalStickyBottomInset.
extern double YTMACEStickyInsetAdded(void);

static IMP YTMACEOrigMiniBottomOffset;
static double YTMACEMiniBottomOffset(UIView *self, SEL _cmd) {
    double offset = ((double (*)(id, SEL))YTMACEOrigMiniBottomOffset)(self, _cmd);
    YTMACEMiniCorrected = NO;
    if (YTMACEWatchBarParked(self) || !YTMACEWatchBoolIvar(self, "_enablePebblesSupport")) return offset;
    Ivar providerIvar = class_getInstanceVariable(object_getClass(self), "_pageInsetsProvider");
    id provider = providerIvar != NULL ? object_getIvar(self, providerIvar) : nil;
    SEL stickySel = NSSelectorFromString(@"additionalStickyBottomInset");
    if (![provider respondsToSelector:stickySel] || ![self respondsToSelector:@selector(pivotBarHeight)]) return offset;
    double sticky = ((double (*)(id, SEL))objc_msgSend)(provider, stickySel);
    double bar = ((double (*)(id, SEL))objc_msgSend)(self, @selector(pivotBarHeight));
    static double lastSticky = -1;
    if (fabs(sticky - lastSticky) > 0.5) {
        YTMACEDebugLog(@"miniplayer", @"bottom offset %.0f, bar %.0f, sticky inset %.0f, floating mini %d",
                       offset, bar, sticky, YTMACEWatchBoolIvar(self, "_enableFloatingMiniPlayer"));
        lastSticky = sticky;
    }
    // Our own padding always comes back in full: the bar's height varies by
    // phone and Display Zoom, so it can't be matched against the padding.
    double extra = bar > 0.0 ? YTMACEStickyInsetAdded() : 0.0;
    double rest = sticky - extra;
    if (bar > 0.0 && fabs(rest - bar) < 1.0) extra += rest;
    if (extra <= 0.0) return offset;
    YTMACEMiniCorrected = YES;
    return offset + extra;
}

static IMP YTMACEOrigWatchMinimizedFrame;
static CGRect YTMACEWatchMinimizedFrame(UIView *self, SEL _cmd, long long layout) {
    CGRect frame = ((CGRect (*)(id, SEL, long long))YTMACEOrigWatchMinimizedFrame)(self, _cmd, layout);
    if (!YTMACEWatchBarParked(self)) {
        // Remember where the corrected mini player sits, for Library's
        // "+ New" button below.
        if (layout == 1) YTMACELoweredMiniTop = YTMACEMiniCorrected ? CGRectGetMinY([self convertRect:frame toView:nil]) : 0;
        return frame;
    }
    NSInteger edge = DUOVerticalBarEdge(self.window);
    if (edge == 2) frame.size.width -= DUOVerticalBarColumnWidth;
    else if (edge == 1) { frame.origin.x += DUOVerticalBarColumnWidth; frame.size.width -= DUOVerticalBarColumnWidth; }
    // Clear of the home indicator now that no bar sits under it.
    frame.origin.y -= self.window.safeAreaInsets.bottom;
    return frame;
}

// The mini player keeps its full width inside the shortened frame unless told.
static IMP YTMACEOrigWatchLayoutMini;
static void YTMACEWatchLayoutMini(UIView *self, SEL _cmd, long long layout) {
    ((void (*)(id, SEL, long long))YTMACEOrigWatchLayoutMini)(self, _cmd, layout);
    NSNumber *previous = objc_getAssociatedObject(self, YTMACEWatchLayoutKey);
    if (previous == nil || previous.longLongValue != layout) {
        objc_setAssociatedObject(self, YTMACEWatchLayoutKey, @(layout), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIView *bar = [self respondsToSelector:@selector(pivotBarView)]
            ? ((UIView *(*)(id, SEL))objc_msgSend)(self, @selector(pivotBarView)) : nil;
        if (bar != nil) YTMACEScheduleDuoTabs(bar);
    }
    if (!YTMACEWatchBarParked(self)) return;
    UIView *mini = [self respondsToSelector:@selector(miniPlayerView)]
        ? ((UIView *(*)(id, SEL))objc_msgSend)(self, @selector(miniPlayerView)) : nil;
    UIView *box = mini.superview;
    if (box != nil && CGRectGetWidth(mini.frame) > CGRectGetWidth(box.bounds)) {
        CGRect frame = mini.frame;
        frame.size.width = CGRectGetWidth(box.bounds);
        mini.frame = frame;
    }
}

static IMP YTMACEOrigContentSetPivotVisible;
static void YTMACEContentSetPivotVisible(UIView *self, SEL _cmd, BOOL visible) {
    ((void (*)(id, SEL, BOOL))YTMACEOrigContentSetPivotVisible)(self, _cmd, visible);
    UIView *bar = [self respondsToSelector:@selector(pivotBarView)]
        ? ((UIView *(*)(id, SEL))objc_msgSend)(self, @selector(pivotBarView)) : nil;
    if (bar != nil) YTMACEScheduleDuoTabs(bar);
}

// The full player fills the screen, but its top bar's right-hand buttons would
// sit under the camera and status items, so the bar stops at their column.
static UIView *YTMACEFindView(UIView *root, NSString *className, NSInteger depth) {
    if (depth < 0) return nil;
    for (UIView *view in root.subviews) {
        if ([NSStringFromClass(view.class) isEqualToString:className]) return view;
        UIView *found = YTMACEFindView(view, className, depth - 1);
        if (found != nil) return found;
    }
    return nil;
}

static IMP YTMACEOrigWatchLayoutHeader;
static void YTMACEWatchLayoutHeader(UIView *self, SEL _cmd, long long layout) {
    ((void (*)(id, SEL, long long))YTMACEOrigWatchLayoutHeader)(self, _cmd, layout);
    if (!DUOIsDuo() || !YTMACEFeatureEnabled(YTMACEDuoNativeTabBarKey)) return;
    NSInteger edge = DUOVerticalBarEdge(self.window);
    if (edge == 0) return;
    UIView *header = YTMACEFindView(self, @"YTMPlayerHeaderView", 4);
    if (header == nil) return;
    CGRect inWatch = [header.superview convertRect:header.frame toView:self];
    CGFloat column = DUOVerticalBarColumnWidth;
    CGRect frame = header.frame;
    if (edge == 2 && CGRectGetMaxX(inWatch) > CGRectGetWidth(self.bounds) - column) {
        frame.size.width -= CGRectGetMaxX(inWatch) - (CGRectGetWidth(self.bounds) - column);
    } else if (edge == 1 && CGRectGetMinX(inWatch) < column) {
        CGFloat shift = column - CGRectGetMinX(inWatch);
        frame.origin.x += shift;
        frame.size.width -= shift;
    }
    if (!CGRectEqualToRect(frame, header.frame)) header.frame = frame;
}

// Music leaves the "+ New" button on Library where its floating tab bar
// layout expects the mini player to sit higher. With the mini player back on
// the bar, lift the button above it, 20 points clear like Music's own layout.
static UIButton *YTMACEFindNewButton(UIView *root, int depth) {
    static Class button, wrapper;
    if (button == Nil) { button = NSClassFromString(@"MDCButton"); wrapper = NSClassFromString(@"UICollectionViewControllerWrapperView"); }
    if (root == nil || depth > 6) return nil;
    for (UIView *sub in root.subviews) {
        if (button != Nil && [sub isMemberOfClass:button] && [sub.superview isKindOfClass:wrapper] &&
            CGRectGetHeight(sub.bounds) <= 64.0) return (UIButton *)sub;
        UIButton *found = YTMACEFindNewButton(sub, depth + 1);
        if (found != nil) return found;
    }
    return nil;
}

static IMP YTMACEOrigNewButtonSetFrame;
static void YTMACENewButtonSetFrame(UIView *self, SEL _cmd, CGRect frame) {
    static Class wrapper;
    if (wrapper == Nil) wrapper = NSClassFromString(@"UICollectionViewControllerWrapperView");
    UIView *parent = self.superview;
    if (YTMACELoweredMiniTop > 0 && parent.window != nil && [parent isKindOfClass:wrapper] &&
        [self isMemberOfClass:NSClassFromString(@"MDCButton")] && CGRectGetHeight(frame) <= 64.0) {
        CGFloat bottom = CGRectGetMaxY([parent convertRect:frame toView:nil]);
        CGFloat limit = YTMACELoweredMiniTop - 20.0;
        if (bottom > limit + 0.5) {
            frame.origin.y -= bottom - limit;
            YTMACEDebugLog(@"miniplayer", @"new button set to y=%.0f (mini top %.0f)", CGRectGetMinY(frame), YTMACELoweredMiniTop);
        }
    }
    ((void (*)(id, SEL, CGRect))YTMACEOrigNewButtonSetFrame)(self, _cmd, frame);
}

static IMP YTMACEOrigTabViewLayout;
static void YTMACETabViewLayout(UIView *self, SEL _cmd) {
    ((void (*)(id, SEL))YTMACEOrigTabViewLayout)(self, _cmd);
    if (YTMACELoweredMiniTop <= 0 || self.window == nil) return;
    UIButton *newButton = YTMACEFindNewButton(self, 0);
    if (newButton == nil || newButton.hidden || newButton.superview == nil) return;
    CGRect inWindow = [newButton.superview convertRect:newButton.frame toView:nil];
    CGFloat limit = YTMACELoweredMiniTop - 20.0;
    if (CGRectGetMaxY(inWindow) <= limit + 0.5) return;
    CGRect frame = newButton.frame;
    frame.origin.y -= CGRectGetMaxY(inWindow) - limit;
    newButton.frame = frame;
    YTMACEDebugLog(@"miniplayer", @"new button lifted to y=%.0f (mini top %.0f)", CGRectGetMinY(frame), YTMACELoweredMiniTop);
}

// Called from TabBarHooks.mm's setSelected: hook (a method is hooked once).
void YTMACEDuoTabsSelectionChanged(UIView *item) {
    if (!DUOIsDuo()) return;
    UIView *bar = YTMACEFloatingBarAncestor(item);
    if (bar != nil) YTMACEScheduleDuoTabs(bar);
}

void YTMACEInstallDuoTabBarHooks(void) {
    if (NSClassFromString(@"YTPivotBarView") == Nil) return;
    if (!DUOIsDuo()) {
        // Only the mini player fix applies off the Duo.
        YTMACEInstallInstanceHook(@"YTMWatchView", @"minimizedContainerFrameForLayout:",
                                  (IMP)YTMACEWatchMinimizedFrame, &YTMACEOrigWatchMinimizedFrame);
        YTMACEInstallInstanceHook(@"YTMWatchView", @"miniPlayerBottomOffset",
                                  (IMP)YTMACEMiniBottomOffset, &YTMACEOrigMiniBottomOffset);
        YTMACEInstallInstanceHook(@"YTMTabView", @"layoutSubviews",
                                  (IMP)YTMACETabViewLayout, &YTMACEOrigTabViewLayout);
        YTMACEInstallInstanceHook(@"MDCButton", @"setFrame:",
                                  (IMP)YTMACENewButtonSetFrame, &YTMACEOrigNewButtonSetFrame);
        return;
    }
    YTMACEInstallInstanceHook(@"YTPivotBarView", @"layoutSubviews",
                              (IMP)YTMACEFloatingLayout, &YTMACEOrigFloatingLayout);
    YTMACEInstallInstanceHook(@"YTPivotBarView", @"didMoveToWindow",
                              (IMP)YTMACEFloatingMoveToWindow, &YTMACEOrigFloatingMoveToWindow);
    YTMACEInstallInstanceHook(@"YTMContentView", @"pivotBarFrame",
                              (IMP)YTMACEContentPivotFrame, &YTMACEOrigContentPivotFrame);
    YTMACEInstallInstanceHook(@"YTMWatchView", @"pivotBarHeight",
                              (IMP)YTMACEWatchPivotHeight, &YTMACEOrigWatchPivotHeight);
    YTMACEInstallInstanceHook(@"YTMWatchView", @"minimizedContainerFrameForLayout:",
                              (IMP)YTMACEWatchMinimizedFrame, &YTMACEOrigWatchMinimizedFrame);
    YTMACEInstallInstanceHook(@"YTMWatchView", @"miniPlayerBottomOffset",
                              (IMP)YTMACEMiniBottomOffset, &YTMACEOrigMiniBottomOffset);
    YTMACEInstallInstanceHook(@"YTMTabView", @"layoutSubviews",
                              (IMP)YTMACETabViewLayout, &YTMACEOrigTabViewLayout);
    YTMACEInstallInstanceHook(@"MDCButton", @"setFrame:",
                              (IMP)YTMACENewButtonSetFrame, &YTMACEOrigNewButtonSetFrame);
    YTMACEInstallInstanceHook(@"YTMWatchView", @"layoutMiniPlayerForLayout:",
                              (IMP)YTMACEWatchLayoutMini, &YTMACEOrigWatchLayoutMini);
    YTMACEInstallInstanceHook(@"YTMContentView", @"setPivotBarVisible:",
                              (IMP)YTMACEContentSetPivotVisible, &YTMACEOrigContentSetPivotVisible);
    YTMACEInstallInstanceHook(@"YTMWatchView", @"layoutHeaderForLayout:",
                              (IMP)YTMACEWatchLayoutHeader, &YTMACEOrigWatchLayoutHeader);
    YTMACEInstallInstanceHook(@"YTLightweightAsyncCollectionView", @"layoutSubviews",
                              (IMP)YTMACEListLayout, &YTMACEOrigListLayout);
    YTMACEInstallInstanceHook(@"YTMContentView", @"contentInsets",
                              (IMP)YTMACEContentInsets, &YTMACEOrigContentInsets);

}
