#import "../../YTMACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

// Low Contrast: in dark mode, Music's bright text and icons are toned down,
// either dimmed toward gray or swapped for a color you pick. Covers the color
// palette (top bar, menus, player, settings), the feed's text and its icons.
// Pure white is left alone (text over thumbnails and video), except in Shorts:
// the Shorts player and the Shorts shelf are nearly all white text and icons.

static NSString * const YTMACELowContrastModeKey = @"YTMACE.Preference.Appearance.LowContrastMode";
static NSString * const YTMACELowContrastLevelKey = @"YTMACE.Preference.Appearance.LowContrastLevel";
static NSString * const YTMACELowContrastColorKey = @"YTMACE.Preference.Appearance.LowContrastColor";

static NSMutableDictionary<NSString *, NSValue *> *YTMACELowContrastOriginals;
static IMP OriginalTextNodeSetAttributedText;
static IMP OriginalImageNodeSetTintColor;
static IMP OriginalPivotBarMoveToWindow;
static IMP OriginalTextNodeEnterVisible;
static IMP OriginalImageNodeEnterVisible;
static const void *YTMACEShortsNodeKey = &YTMACEShortsNodeKey;
// Whether the app is in dark mode, kept up to date from the palette colors as
// they resolve (on the main thread), for colors resolved without a trait.
static BOOL YTMACELowContrastDark;

// The tab bar keeps full contrast: dimmed tabs on glass over a bright thumbnail
// get hard to read. A custom trait (iOS 17) on the bar tells the colors inside it.
// Runtime calls throughout: the CI SDK predates the trait APIs.
@interface YTMACEFullContrastTrait : NSObject
@end

@implementation YTMACEFullContrastTrait
+ (id)defaultValue { return nil; }
+ (NSString *)name { return @"YTMACEFullContrast"; }
+ (NSString *)identifier { return @"com.ytmace.trait.fullContrast"; }
@end

static BOOL YTMACEFullContrastTraitReady(void) {
    static BOOL ready;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Protocol *definition = objc_getProtocol("UIObjectTraitDefinition");
        if (definition == NULL) return;
        class_addProtocol(YTMACEFullContrastTrait.class, definition);
        ready = [UITraitCollection instancesRespondToSelector:NSSelectorFromString(@"objectForTrait:")];
    });
    return ready;
}

static BOOL YTMACEWantsFullContrast(UITraitCollection *traits) {
    if (!YTMACEFullContrastTraitReady() || traits == nil) return NO;
    return ((id (*)(id, SEL, Class))objc_msgSend)(traits, NSSelectorFromString(@"objectForTrait:"),
                                                  YTMACEFullContrastTrait.class) != nil;
}

static void YTMACEPivotBarMoveToWindow(UIView *receiver, SEL selector) {
    ((void (*)(id, SEL))OriginalPivotBarMoveToWindow)(receiver, selector);
    SEL overridesGetter = NSSelectorFromString(@"traitOverrides");
    if (!YTMACEFullContrastTraitReady() || ![receiver respondsToSelector:overridesGetter]) return;
    id overrides = ((id (*)(id, SEL))objc_msgSend)(receiver, overridesGetter);
    SEL setter = NSSelectorFromString(@"setObject:forTrait:");
    if ([overrides respondsToSelector:setter]) {
        ((void (*)(id, SEL, id, Class))objc_msgSend)(overrides, setter, @YES, YTMACEFullContrastTrait.class);
    }
}

// 0 off, 1 gray, 2 custom color.
static NSInteger YTMACELowContrastMode(void) {
    if (!YTMACEMasterEnabled()) return 0;
    NSInteger mode = [YTMACEPreferenceObject(YTMACELowContrastModeKey) integerValue];
    return mode >= 0 && mode <= 2 ? mode : 0;
}

// The gray YouTube's primary text becomes, by intensity (the same levels as
// YTLowContrastMode): Default, Slightly Darker, Darker, Softer, Almost White.
static CGFloat YTMACELowContrastGray(void) {
    static const CGFloat levels[] = {0.68, 0.62, 0.56, 0.74, 0.80};
    NSInteger level = [YTMACEPreferenceObject(YTMACELowContrastLevelKey) integerValue];
    return levels[level >= 0 && level <= 4 ? level : 0];
}

static UIColor *YTMACELowContrastCustomColor(void) {
    static NSString *cachedValue;
    static UIColor *cachedColor;
    id stored = YTMACEPreferenceObject(YTMACELowContrastColorKey);
    NSString *value = [stored isKindOfClass:NSString.class] ? stored : @"#8F8F8F";
    if ([value isEqualToString:cachedValue]) return cachedColor;
    NSString *hex = [[value stringByReplacingOccurrencesOfString:@"#" withString:@""] uppercaseString];
    unsigned int rgb = 0x8F8F8F;
    if (hex.length == 6) [[NSScanner scannerWithString:hex] scanHexInt:&rgb];
    cachedValue = value;
    cachedColor = [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0 green:((rgb >> 8) & 0xFF) / 255.0
                                   blue:(rgb & 0xFF) / 255.0 alpha:1.0];
    return cachedColor;
}

// Bright, unsaturated colors: light gray up to YouTube's off-white, and pure
// white only where asked (the palette's own text colors).
static BOOL YTMACEIsSoftenable(CGFloat red, CGFloat green, CGFloat blue, BOOL allowWhite) {
    CGFloat high = MAX(red, MAX(green, blue)), low = MIN(red, MIN(green, blue));
    if (high < 0.55 || high - low > 0.12) return NO;
    return allowWhite || high <= 0.99;
}

// The toned-down version of a resolved color, or nil to keep it.
static UIColor *YTMACESoftened(UIColor *resolved, UITraitCollection *traits, BOOL allowWhite) {
    NSInteger mode = YTMACELowContrastMode();
    if (mode == 0 || YTMACEWantsFullContrast(traits)) return nil;
    BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleUnspecified
        ? YTMACELowContrastDark : traits.userInterfaceStyle == UIUserInterfaceStyleDark;
    if (!dark) return nil;
    CGFloat red = 0.0, green = 0.0, blue = 0.0, alpha = 0.0;
    if (![resolved getRed:&red green:&green blue:&blue alpha:&alpha] ||
        !YTMACEIsSoftenable(red, green, blue, allowWhite)) return nil;
    if (mode == 2) {
        // The picked color for primary text; dimmer grays get a matching shade of it.
        CGFloat scale = MIN(1.0, MAX(red, MAX(green, blue)) / 0.94);
        CGFloat r = 0.0, g = 0.0, b = 0.0, a = 0.0;
        [YTMACELowContrastCustomColor() getRed:&r green:&g blue:&b alpha:&a];
        return [UIColor colorWithRed:r * scale green:g * scale blue:b * scale alpha:alpha];
    }
    // Primary text (YouTube's off-white) lands on the chosen gray; dimmer text keeps its ratio.
    CGFloat keep = MIN(1.0, YTMACELowContrastGray() / 0.94);
    return [UIColor colorWithRed:red * keep green:green * keep blue:blue * keep alpha:alpha];
}

// A color that tones itself down only while dark and enabled, so a theme or
// setting change doesn't leave anything stuck.
static UIColor *YTMACESoftenable(UIColor *base, BOOL allowWhite) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        if (traits.userInterfaceStyle != UIUserInterfaceStyleUnspecified) {
            YTMACELowContrastDark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
        }
        UIColor *resolved = [base resolvedColorWithTraitCollection:traits];
        return YTMACESoftened(resolved, traits, allowWhite) ?: resolved;
    }];
}

static UIColor *YTMACELowContrastColor(id receiver, SEL selector) {
    // Originals are kept per class; look up the receiver's class or the nearest hooked superclass.
    NSValue *stored = nil;
    BOOL classMethod = object_isClass(receiver);
    for (Class cls = classMethod ? (Class)receiver : object_getClass(receiver); cls != Nil && stored == nil;
         cls = class_getSuperclass(cls)) {
        stored = YTMACELowContrastOriginals[[NSString stringWithFormat:@"%@%@.%@", classMethod ? @"+" : @"-",
                                             NSStringFromClass(cls), NSStringFromSelector(selector)]];
    }
    IMP original = NULL;
    [stored getValue:&original];
    UIColor *base = original == NULL ? nil : ((id (*)(id, SEL))original)(receiver, selector);
    if (base == nil || YTMACELowContrastMode() == 0) return base;
    return YTMACESoftenable(base, YES);
}

// YouTube's feed and most pages draw text with Texture text nodes, whose colors
// come in the attributed string.
static NSAttributedString *YTMACELowContrastText(NSAttributedString *text, BOOL allowWhite) {
    if (text.length == 0 || YTMACELowContrastMode() == 0) return text;
    __block NSMutableAttributedString *copy = nil;
    [text enumerateAttribute:NSForegroundColorAttributeName inRange:NSMakeRange(0, text.length) options:0
                  usingBlock:^(UIColor *color, NSRange range, __unused BOOL *stop) {
        CGFloat red = 0.0, green = 0.0, blue = 0.0, alpha = 0.0;
        if (![color isKindOfClass:UIColor.class] || ![color getRed:&red green:&green blue:&blue alpha:&alpha] ||
            !YTMACEIsSoftenable(red, green, blue, allowWhite)) return;
        if (copy == nil) copy = [text mutableCopy];
        [copy addAttribute:NSForegroundColorAttributeName value:YTMACESoftenable(color, allowWhite) range:range];
    }];
    return copy ?: text;
}

static BOOL YTMACEIsShortsNode(id node) {
    return [objc_getAssociatedObject(node, YTMACEShortsNodeKey) boolValue];
}

// Whether a node on screen sits in the Shorts player or a Shorts shelf item. Most of
// Shorts' nodes are layer-backed, so walk up to the first node with a view, then up the views.
static BOOL YTMACENodeInShorts(id node) {
    SEL supernodeSelector = NSSelectorFromString(@"supernode");
    SEL loadedSelector = NSSelectorFromString(@"isNodeLoaded");
    SEL layerBackedSelector = NSSelectorFromString(@"isLayerBacked");
    UIView *view = nil;
    for (id current = node; current != nil && view == nil;
         current = [current respondsToSelector:supernodeSelector] ? ((id (*)(id, SEL))objc_msgSend)(current, supernodeSelector) : nil) {
        if ([current respondsToSelector:loadedSelector] && ((BOOL (*)(id, SEL))objc_msgSend)(current, loadedSelector) &&
            [current respondsToSelector:layerBackedSelector] && !((BOOL (*)(id, SEL))objc_msgSend)(current, layerBackedSelector)) {
            view = [current valueForKey:@"view"];
        }
    }
    for (; view != nil; view = view.superview) {
        NSString *name = NSStringFromClass(view.class);
        if ([name hasPrefix:@"YTReel"] || [name hasPrefix:@"YTShorts"] ||
            [view.accessibilityIdentifier hasPrefix:@"short-item"]) return YES;
    }
    return NO;
}

static void YTMACETextNodeSetAttributedText(id receiver, SEL selector, NSAttributedString *text) {
    ((void (*)(id, SEL, id))OriginalTextNodeSetAttributedText)(receiver, selector,
        YTMACELowContrastText(text, YTMACEIsShortsNode(receiver)));
}

// Text is usually set before the node is on screen, so Shorts is only known here.
static void YTMACETextNodeEnterVisible(id receiver, SEL selector) {
    ((void (*)(id, SEL))OriginalTextNodeEnterVisible)(receiver, selector);
    if (YTMACELowContrastMode() == 0 || YTMACEIsShortsNode(receiver) || !YTMACENodeInShorts(receiver)) return;
    objc_setAssociatedObject(receiver, YTMACEShortsNodeKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SEL getter = NSSelectorFromString(@"attributedText");
    NSAttributedString *text = [receiver respondsToSelector:getter] ? ((id (*)(id, SEL))objc_msgSend)(receiver, getter) : nil;
    if (text.length != 0) YTMACETextNodeSetAttributedText(receiver, NSSelectorFromString(@"setAttributedText:"), text);
}

// The feed's icons (like, comment, save, more) are tinted image nodes.
static void YTMACEImageNodeSetTintColor(id receiver, SEL selector, UIColor *color) {
    CGFloat red = 0.0, green = 0.0, blue = 0.0, alpha = 0.0;
    if (YTMACELowContrastMode() != 0 && [color isKindOfClass:UIColor.class] &&
        [color getRed:&red green:&green blue:&blue alpha:&alpha] &&
        YTMACEIsSoftenable(red, green, blue, YTMACEIsShortsNode(receiver))) {
        color = YTMACESoftenable(color, YTMACEIsShortsNode(receiver));
    }
    ((void (*)(id, SEL, id))OriginalImageNodeSetTintColor)(receiver, selector, color);
}

static void YTMACEImageNodeEnterVisible(id receiver, SEL selector) {
    ((void (*)(id, SEL))OriginalImageNodeEnterVisible)(receiver, selector);
    if (YTMACELowContrastMode() == 0 || YTMACEIsShortsNode(receiver) || !YTMACENodeInShorts(receiver)) return;
    objc_setAssociatedObject(receiver, YTMACEShortsNodeKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SEL getter = NSSelectorFromString(@"tintColor");
    UIColor *tint = [receiver respondsToSelector:getter] ? ((id (*)(id, SEL))objc_msgSend)(receiver, getter) : nil;
    if (tint != nil) YTMACEImageNodeSetTintColor(receiver, NSSelectorFromString(@"setTintColor:"), tint);
}

void YTMACEInstallLowContrastHooks(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        YTMACELowContrastOriginals = [NSMutableDictionary dictionary];
        YTMACELowContrastDark = UIScreen.mainScreen.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
        YTMACEInstallInstanceHook(@"YTPivotBarView", @"didMoveToWindow",
                                  (IMP)YTMACEPivotBarMoveToWindow, &OriginalPivotBarMoveToWindow);
        YTMACEInstallInstanceHook(@"ASTextNode", @"setAttributedText:",
                                  (IMP)YTMACETextNodeSetAttributedText, &OriginalTextNodeSetAttributedText);
        YTMACEInstallInstanceHook(@"ASImageNode", @"setTintColor:",
                                  (IMP)YTMACEImageNodeSetTintColor, &OriginalImageNodeSetTintColor);
        YTMACEInstallInstanceHook(@"ASTextNode", @"didEnterVisibleState",
                                  (IMP)YTMACETextNodeEnterVisible, &OriginalTextNodeEnterVisible);
        YTMACEInstallInstanceHook(@"ASImageNode", @"didEnterVisibleState",
                                  (IMP)YTMACEImageNodeEnterVisible, &OriginalImageNodeEnterVisible);
        void (^hook)(NSString *, NSString *, BOOL) = ^(NSString *className, NSString *name, BOOL classMethod) {
            IMP original = NULL;
            BOOL installed = classMethod
                ? YTMACEInstallClassHook(className, name, (IMP)YTMACELowContrastColor, &original)
                : YTMACEInstallInstanceHook(className, name, (IMP)YTMACELowContrastColor, &original);
            if (!installed || original == NULL) return;
            YTMACELowContrastOriginals[[NSString stringWithFormat:@"%@%@.%@", classMethod ? @"+" : @"-", className, name]] =
                [NSValue value:&original withObjCType:@encode(IMP)];
        };
        for (NSString *name in @[@"textPrimary", @"textSecondary",
                                 @"iconActive", @"iconActiveOther", @"iconInactive",
                                 @"overlayTextPrimary", @"overlayTextSecondary",
                                 @"overlayIconActiveOther", @"overlayIconInactive"]) {
            hook(@"YTCommonColorPalette", name, NO);
        }
        // The newer token palette, used by YouTube's newer UI (the feed's buttons among it).
        for (NSString *name in @[@"textPrimary", @"textSecondary", @"overlayTextPrimary", @"overlayTextSecondary"]) {
            hook(@"YTTokensColorPalette", name, NO);
        }
        // YouTube's fixed white and light gray colors, used by many icons.
        for (NSString *name in @[@"white1", @"white2", @"white3", @"white4", @"white5", @"grey1", @"grey2"]) {
            hook(@"YTColor", name, YES);
        }
    });
}
