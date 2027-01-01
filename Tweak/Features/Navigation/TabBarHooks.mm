#import "../../YTMACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Localization.h"
#import "../../Runtime/Preferences.h"
#import "../../Settings/YTMACEDownloadsController.h"
#import "../../UI/Assets.h"
#import "../Interface/NavigationVisibility.h"
#import "../Downloads/DownloadLog.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

static IMP OriginalSetPivotRenderer;
static IMP OriginalSetFloatingPivotRenderer;
static IMP OriginalPivotItemLayout;
static IMP OriginalPivotItemSetSelected;
static IMP OriginalPivotItemTraitChanged;
static IMP OriginalPivotLabelSetHidden;
static IMP OriginalPivotLabelSetAlpha;
static IMP OriginalPivotButtonLayout;
static IMP OriginalPivotBarLayout;
static IMP OriginalPivotControllerAppear;
static IMP OriginalSetDefaultSelectedPivot;
static BOOL YTMACEStartupNative;
static IMP OriginalPivotBarStyleColors;
static IMP OriginalPivotBarSetBackgroundStyle;
static IMP OriginalAppViewDidLoad;
static IMP OriginalBrowseViewDidLoad;
static IMP OriginalBrowseResponseViewDidLoad;
static IMP OriginalWrapperViewDidLoad;
static const void *YTMACEDownloadsAssociation = &YTMACEDownloadsAssociation;
static const void *YTMACETabAssociation = &YTMACETabAssociation;
static const void *YTMACETabSelectedAssociation = &YTMACETabSelectedAssociation;
static const void *YTMACETabDragOutAssociation = &YTMACETabDragOutAssociation;
static const void *YTMACEBuiltTabAssociation = &YTMACEBuiltTabAssociation;

static id YTMACEValue(id receiver, NSString *selectorName);

// YouTube's own icon type for Subscriptions, so it draws the tab like its others.
static NSInteger YTMACESubscriptionsIconType(void) {
    static NSInteger value = -1;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class iconClass = NSClassFromString(@"YTIIcon");
        id descriptor = [iconClass respondsToSelector:@selector(descriptor)]
            ? ((id (*)(id, SEL))objc_msgSend)(iconClass, @selector(descriptor)) : nil;
        SEL fieldSelector = NSSelectorFromString(@"fieldWithName:");
        id field = [descriptor respondsToSelector:fieldSelector]
            ? ((id (*)(id, SEL, id))objc_msgSend)(descriptor, fieldSelector, @"iconType") : nil;
        id enumDescriptor = YTMACEValue(field, @"enumDescriptor");
        SEL lookup = NSSelectorFromString(@"getValue:forEnumTextFormatName:");
        if (![enumDescriptor respondsToSelector:lookup]) return;
        for (NSString *name in @[@"TAB_SUBSCRIPTIONS_CAIRO", @"TAB_SUBSCRIPTIONS"]) {
            int32_t found = 0;
            if (((BOOL (*)(id, SEL, int32_t *, id))objc_msgSend)(enumDescriptor, lookup, &found, name)) {
                value = found;
                break;
            }
        }
    });
    return value;
}
static BOOL YTMACEStencilRendering;
static NSString * const YTMACEPivotIdentifier = @"FEYTMACE";
static NSInteger const YTMACEExtraIconTag = 0x59414349;
static NSInteger const YTMACEExtraLabelTag = 0x5941434A;
static BOOL YTMACEStartupApplied;
static NSString *YTMACEFirstVisiblePivot;


static id YTMACEValue(id receiver, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    return receiver != nil && [receiver respondsToSelector:selector]
        ? ((id (*)(id, SEL))objc_msgSend)(receiver, selector)
        : nil;
}

static void YTMACESetValue(id receiver, NSString *selectorName, id value) {
    SEL selector = NSSelectorFromString(selectorName);
    if (receiver != nil && [receiver respondsToSelector:selector]) {
        ((void (*)(id, SEL, id))objc_msgSend)(receiver, selector, value);
    }
}

static id YTMACENew(NSString *className) {
    Class cls = NSClassFromString(className);
    return cls == Nil ? nil : [[cls alloc] init];
}

static id YTMACEMakePivotItem(void) {
    Class rendererClass = NSClassFromString(@"YTIPivotBarRenderer");
    SEL factory = NSSelectorFromString(@"pivotSupportedRenderersWithBrowseId:title:iconType:");
    if (rendererClass != Nil && [rendererClass respondsToSelector:factory]) {
        id renderer = ((id (*)(id, SEL, id, id, NSInteger))objc_msgSend)(
            rendererClass,
            factory,
            YTMACEPivotIdentifier,
            @"YTMACE",
            77
        );
        id item = YTMACEValue(renderer, @"pivotBarItemRenderer");
        if (item != nil) {
            YTMACESetValue(item, @"setPivotIdentifier:", YTMACEPivotIdentifier);
        }
        if (renderer != nil) {
            return renderer;
        }
    }
    id browseEndpoint = YTMACENew(@"YTIBrowseEndpoint");
    id command = YTMACENew(@"YTICommand");
    id itemRenderer = YTMACENew(@"YTIPivotBarItemRenderer");
    id supportedRenderer = YTMACENew(@"YTIPivotBarSupportedRenderers");
    Class formattedClass = NSClassFromString(@"YTIFormattedString");
    SEL formattedSelector = NSSelectorFromString(@"formattedStringWithString:");
    if (browseEndpoint == nil || command == nil || itemRenderer == nil ||
        supportedRenderer == nil || formattedClass == Nil ||
        ![formattedClass respondsToSelector:formattedSelector]) {
        return nil;
    }

    YTMACESetValue(browseEndpoint, @"setBrowseId:", YTMACEPivotIdentifier);
    YTMACESetValue(command, @"setBrowseEndpoint:", browseEndpoint);
    YTMACESetValue(itemRenderer, @"setPivotIdentifier:", YTMACEPivotIdentifier);
    YTMACESetValue(itemRenderer, @"setNavigationEndpoint:", command);
    id title = ((id (*)(id, SEL, id))objc_msgSend)(
        formattedClass,
        formattedSelector,
        @"YTMACE"
    );
    YTMACESetValue(itemRenderer, @"setTitle:", title);

    id icon = YTMACEValue(itemRenderer, @"icon");
    SEL iconSelector = NSSelectorFromString(@"setIconType:");
    if ([icon respondsToSelector:iconSelector]) {
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(icon, iconSelector, 77);
    }
    YTMACESetValue(
        supportedRenderer,
        @"setPivotBarItemRenderer:",
        itemRenderer
    );
    return supportedRenderer;
}

static id YTMACEMakeBrowsePivotItem(NSString *browseID,
                                    NSString *title,
                                    NSInteger iconType) {
    Class rendererClass = NSClassFromString(@"YTIPivotBarRenderer");
    SEL factory = NSSelectorFromString(@"pivotSupportedRenderersWithBrowseId:title:iconType:");
    if (rendererClass != Nil && [rendererClass respondsToSelector:factory]) {
        id renderer = ((id (*)(id, SEL, id, id, NSInteger))objc_msgSend)(
            rendererClass, factory, browseID, title, iconType
        );
        id item = YTMACEValue(renderer, @"pivotBarItemRenderer");
        if (item != nil) {
            YTMACESetValue(item, @"setPivotIdentifier:", browseID);
        }
        if (renderer != nil) {
            return renderer;
        }
    }
    id browseEndpoint = YTMACENew(@"YTIBrowseEndpoint");
    id command = YTMACENew(@"YTICommand");
    id itemRenderer = YTMACENew(@"YTIPivotBarItemRenderer");
    id supportedRenderer = YTMACENew(@"YTIPivotBarSupportedRenderers");
    Class formattedClass = NSClassFromString(@"YTIFormattedString");
    SEL formattedSelector = NSSelectorFromString(@"formattedStringWithString:");
    if (browseEndpoint == nil || command == nil || itemRenderer == nil ||
        supportedRenderer == nil || formattedClass == Nil ||
        ![formattedClass respondsToSelector:formattedSelector]) {
        return nil;
    }
    YTMACESetValue(browseEndpoint, @"setBrowseId:", browseID);
    YTMACESetValue(command, @"setBrowseEndpoint:", browseEndpoint);
    YTMACESetValue(itemRenderer, @"setPivotIdentifier:", browseID);
    YTMACESetValue(itemRenderer, @"setNavigationEndpoint:", command);
    id icon = YTMACEValue(itemRenderer, @"icon");
    SEL setIconType = NSSelectorFromString(@"setIconType:");
    if ([icon respondsToSelector:setIconType]) {
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(icon, setIconType, iconType);
    }
    id formatted = ((id (*)(id, SEL, id))objc_msgSend)(
        formattedClass, formattedSelector, title
    );
    YTMACESetValue(itemRenderer, @"setTitle:", formatted);
    YTMACESetValue(supportedRenderer, @"setPivotBarItemRenderer:", itemRenderer);
    return supportedRenderer;
}

static NSInteger YTMACEInteger(id receiver, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    return receiver != nil && [receiver respondsToSelector:selector]
        ? ((NSInteger (*)(id, SEL))objc_msgSend)(receiver, selector)
        : 0;
}

static NSString *YTMACEBrowseIdentifier(UIViewController *controller) {
    id endpoint = YTMACEValue(controller, @"navigationEndpoint");
    if (endpoint == nil) {
        endpoint = YTMACEValue(controller, @"navEndpoint");
    }
    if (endpoint == nil) {
        @try {
            endpoint = [controller valueForKey:@"_navEndpoint"];
        } @catch (__unused NSException *exception) {
        }
    }
    id browseEndpoint = YTMACEValue(endpoint, @"browseEndpoint");
    if (browseEndpoint == nil &&
        [endpoint respondsToSelector:NSSelectorFromString(@"browseId")]) {
        browseEndpoint = endpoint;
    }
    return YTMACEValue(browseEndpoint, @"browseId");
}

static void YTMACEAttachDownloads(UIViewController *controller) {
    if (!YTMACEMasterEnabled() ||
        ![YTMACEBrowseIdentifier(controller) isEqualToString:YTMACEPivotIdentifier] ||
        objc_getAssociatedObject(controller, YTMACEDownloadsAssociation) != nil) {
        return;
    }
    YTMACEDownloadsController *downloads = [YTMACEDownloadsController new];
    [controller addChildViewController:downloads];
    downloads.view.frame = controller.view.bounds;
    downloads.view.autoresizingMask = UIViewAutoresizingFlexibleWidth |
        UIViewAutoresizingFlexibleHeight;
    [controller.view addSubview:downloads.view];
    [downloads didMoveToParentViewController:controller];
    objc_setAssociatedObject(controller,
                             YTMACEDownloadsAssociation,
                             downloads,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void YTMACETryAttachDownloads(UIViewController *controller) {
    YTMACEAttachDownloads(controller);
    if (objc_getAssociatedObject(controller, YTMACEDownloadsAssociation) == nil) {
        dispatch_async(dispatch_get_main_queue(), ^{
            YTMACEAttachDownloads(controller);
        });
    }
}

static void YTMACEAppViewDidLoad(UIViewController *receiver, SEL selector) {
    if (OriginalAppViewDidLoad != NULL) {
        ((void (*)(id, SEL))OriginalAppViewDidLoad)(receiver, selector);
    }
    YTMACETryAttachDownloads(receiver);
}

static void YTMACEBrowseViewDidLoad(UIViewController *receiver, SEL selector) {
    if (OriginalBrowseViewDidLoad != NULL) {
        ((void (*)(id, SEL))OriginalBrowseViewDidLoad)(receiver, selector);
    }
    YTMACETryAttachDownloads(receiver);
}

static void YTMACEBrowseResponseViewDidLoad(UIViewController *receiver,
                                            SEL selector) {
    if (OriginalBrowseResponseViewDidLoad != NULL) {
        ((void (*)(id, SEL))OriginalBrowseResponseViewDidLoad)(receiver, selector);
    }
    YTMACETryAttachDownloads(receiver);
}

static void YTMACEWrapperViewDidLoad(UIViewController *receiver, SEL selector) {
    if (OriginalWrapperViewDidLoad != NULL) {
        ((void (*)(id, SEL))OriginalWrapperViewDidLoad)(receiver, selector);
    }
    YTMACETryAttachDownloads(receiver);
}

static id YTMACETabValue(id receiver, NSArray<NSString *> *selectors) {
    for (NSString *name in selectors) {
        SEL selector = NSSelectorFromString(name);
        if ([receiver respondsToSelector:selector]) {
            id value = ((id (*)(id, SEL))objc_msgSend)(receiver, selector);
            if (value != nil) {
                return value;
            }
        }
    }
    return nil;
}

static NSString *YTMACETabToken(id item) {
    for (NSString *selectorName in @[
        @"pivotIdentifier",
        @"tabIdentifier",
        @"browseId"
    ]) {
        id value = YTMACETabValue(item, @[selectorName]);
        if ([value isKindOfClass:NSString.class] && [value length] != 0) {
            return [value lowercaseString];
        }
    }
    NSArray<NSString *> *activeRenderers =
        YTMACEInteger(item, @"hasPivotBarItemRenderer") != 0
            ? @[@"pivotBarItemRenderer"]
            : (YTMACEInteger(item, @"hasPivotBarIconOnlyItemRenderer") != 0
                ? @[@"pivotBarIconOnlyItemRenderer"]
                : @[@"pivotBarItemRenderer", @"pivotBarIconOnlyItemRenderer"]);
    for (NSString *rendererName in activeRenderers) {
        id nested = YTMACETabValue(item, @[rendererName]);
        if (nested != nil && nested != item) {
            NSString *token = YTMACETabToken(nested);
            if (token.length != 0) {
                return token;
            }
        }
    }
    id renderer = YTMACETabValue(item, @[@"renderer"]);
    if (renderer != nil && renderer != item) {
        NSString *token = YTMACETabToken(renderer);
        if (token.length != 0) {
            return token;
        }
    }
    id endpoint = YTMACETabValue(item, @[@"navigationEndpoint", @"endpoint"]);
    id browseEndpoint = YTMACETabValue(endpoint, @[@"browseEndpoint"]);
    id browseID = YTMACETabValue(browseEndpoint ?: endpoint, @[@"browseId"]);
    if ([browseID isKindOfClass:NSString.class] && [browseID length] != 0) {
        return [browseID lowercaseString];
    }
    id identifier = YTMACETabValue(item, @[@"identifier"]);
    return [identifier isKindOfClass:NSString.class]
        ? [identifier lowercaseString]
        : @"";
}

static NSMutableDictionary<NSString *, NSString *> *YTMACEStartupIdentifiers;

static NSString *YTMACERawTabIdentifier(id item, NSUInteger depth) {
    if (item == nil || depth > 3) return nil;
    for (NSString *name in @[@"pivotIdentifier", @"tabIdentifier", @"browseId"]) {
        id value = YTMACETabValue(item, @[name]);
        if ([value isKindOfClass:NSString.class] && [value length] != 0) {
            return value;
        }
    }
    for (NSString *name in @[@"pivotBarItemRenderer", @"pivotBarIconOnlyItemRenderer",
                             @"renderer", @"navigationEndpoint", @"endpoint",
                             @"browseEndpoint"]) {
        id nested = YTMACETabValue(item, @[name]);
        if (nested == nil || nested == item) continue;
        NSString *found = YTMACERawTabIdentifier(nested, depth + 1);
        if (found.length != 0) return found;
    }
    return nil;
}

static void YTMACENoteStartupIdentifier(NSString *canonical, id item) {
    if (canonical.length == 0) return;
    NSString *identifier = YTMACERawTabIdentifier(item, 0);
    if (identifier.length == 0) return;
    if (YTMACEStartupIdentifiers == nil) {
        YTMACEStartupIdentifiers = [NSMutableDictionary dictionary];
    }
    if ([YTMACEStartupIdentifiers[canonical] isEqualToString:identifier]) return;
    YTMACEStartupIdentifiers[canonical] = identifier;
    [NSUserDefaults.standardUserDefaults
        setObject:YTMACEStartupIdentifiers.allKeys
           forKey:@"YTMACE.Preference.Tabs.Known"];
}

// The playlist picked for the Playlist tab, as a browse id (VL + playlist id).
static NSString *YTMACECustomPlaylistBrowseID(void) {
    id stored = [NSUserDefaults.standardUserDefaults objectForKey:@"YTMACE.Preference.Tabs.CustomPlaylist"];
    if (![stored isKindOfClass:NSString.class] || [stored length] == 0) return nil;
    return [@"VL" stringByAppendingString:stored];
}

// Playlist ids are random letters, so match the Playlist tab exactly and
// before the other tabs' substring checks.
static BOOL YTMACEIsCustomPlaylistToken(NSString *token) {
    NSString *browseID = YTMACECustomPlaylistBrowseID();
    return browseID != nil && [token isEqualToString:browseID.lowercaseString];
}

// YouTube Music tabs (9.49): Home, Search, Explore, Samples, Library, Upgrade.
static NSString *YTMACEMusicTabCanonical(NSString *token) {
    if ([token containsString:@"music_home"] || [token isEqualToString:@"home"]) return @"home";
    if ([token containsString:@"search"]) return @"search";
    if ([token containsString:@"explore"]) return @"explore";
    if ([token containsString:@"immersive"] || [token containsString:@"sample"]) return @"samples";
    if ([token containsString:@"library"]) return @"library";
    if ([token containsString:@"unlimited"] || [token containsString:@"upgrade"] ||
        [token containsString:@"premium"]) return @"upgrade";
    return nil;
}

static NSString *YTMACEHideKeyForToken(NSString *token) {
    NSString *music = YTMACEMusicTabCanonical(token);
    if (music == nil) return nil;
    NSDictionary *keys = @{
        @"home": @"YTMACE.Preference.Tabs.Hidden.Home",
        @"search": @"YTMACE.Preference.Tabs.Hidden.Search",
        @"explore": @"YTMACE.Preference.Tabs.Hidden.ExploreTab",
        @"samples": @"YTMACE.Preference.Tabs.Hidden.Samples",
        @"library": @"YTMACE.Preference.Tabs.Hidden.Library",
        @"upgrade": @"YTMACE.Preference.Tabs.Hidden.Upgrade"
    };
    return keys[music];
}

__attribute__((unused)) static NSString *YTMACEYouTubeHideKeyForToken(NSString *token) {
    if (YTMACEIsCustomPlaylistToken(token)) return @"YTMACE.Preference.Tabs.Hidden.CustomPlaylist";
    if ([token containsString:@"uc-9-kytw8zkzndhqj6fgpwq"] ||
        [token containsString:@"music_home"]) {
        return @"YTMACE.Preference.Tabs.Hidden.Music";
    }
    if ([token containsString:@"uc4r8dwomoi7cawx8_ljqhig"] ||
        [token containsString:@"trending_live"]) {
        return @"YTMACE.Preference.Tabs.Hidden.Live";
    }
    if ([token containsString:@"ucopncn46ubxvtpkmrmu4abg"] ||
        [token containsString:@"gaming"]) {
        return @"YTMACE.Preference.Tabs.Hidden.Gaming";
    }
    if ([token containsString:@"ucyfdidrxbb8qhf0nx7iooyw"] ||
        [token containsString:@"news"]) {
        return @"YTMACE.Preference.Tabs.Hidden.News";
    }
    if ([token containsString:@"fecommunity"] ||
        [token containsString:@"communit"] ||
        [token containsString:@"post"]) {
        return @"YTMACE.Preference.Tabs.Hidden.Posts";
    }
    if ([token containsString:@"ucegdi0xixxz-qjofpf4jskw"] ||
        [token containsString:@"sports"]) {
        return @"YTMACE.Preference.Tabs.Hidden.Sports";
    }
    if ([token containsString:@"uctfrv9o2ahqozjjynzrv-xg"] ||
        [token containsString:@"learning"]) {
        return @"YTMACE.Preference.Tabs.Hidden.Learning";
    }
    if ([token containsString:@"ucrpq4p1ql_hg8rkxikm1moq"] ||
        [token containsString:@"fashion"]) {
        return @"YTMACE.Preference.Tabs.Hidden.Fashion";
    }
    if ([token containsString:@"feplaylist_aggregation"] ||
        [token containsString:@"playlist_aggregation"]) {
        return @"YTMACE.Preference.Tabs.Hidden.Playlists";
    }
    if ([token containsString:@"fehistory"] ||
        [token isEqualToString:@"history"]) {
        return @"YTMACE.Preference.Tabs.Hidden.History";
    }
    if ([token containsString:@"fenotifications_inbox"] ||
        [token containsString:@"notifications_inbox"]) {
        return @"YTMACE.Preference.Tabs.Hidden.Notifs";
    }
    if ([token isEqualToString:@"vlwl"] ||
        [token containsString:@"watch_later"]) {
        return @"YTMACE.Preference.Tabs.Hidden.WatchLater";
    }
    if ([token containsString:@"short"]) {
        return @"YTMACE.Preference.Tabs.Hidden.Shorts";
    }
    if ([token containsString:@"subscription"]) {
        return @"YTMACE.Preference.Tabs.Hidden.Subscriptions";
    }
    if ([token containsString:@"library"] ||
        [token containsString:@"you_tab"] ||
        [token isEqualToString:@"you"]) {
        return @"YTMACE.Preference.Tabs.Hidden.Library";
    }
    if ([token containsString:@"create"] ||
        [token containsString:@"upload"] ||
        [token containsString:@"plus"]) {
        return @"YTMACE.Preference.Tabs.Hidden.Create";
    }
    if ([token containsString:@"home"] ||
        [token containsString:@"what_to_watch"]) {
        return @"YTMACE.Preference.Tabs.Hidden.Home";
    }
    return nil;
}

// Unknown tabs keep their own token, so new or Premium-only tabs never come back nil.
static NSString *YTMACECanonicalTabToken(NSString *token) {
    return YTMACEMusicTabCanonical(token) ?: (token.length != 0 ? token : @"unknown");
}

__attribute__((unused)) static NSString *YTMACEYouTubeCanonicalTabToken(NSString *token) {
    if (YTMACEIsCustomPlaylistToken(token)) return @"customplaylist";
    if ([token containsString:@"uc-9-kytw8zkzndhqj6fgpwq"] ||
        [token containsString:@"music_home"]) {
        return @"music";
    }
    if ([token containsString:@"uc4r8dwomoi7cawx8_ljqhig"] ||
        [token containsString:@"trending_live"]) {
        return @"live";
    }
    if ([token containsString:@"ucopncn46ubxvtpkmrmu4abg"] ||
        [token containsString:@"gaming"]) {
        return @"gaming";
    }
    if ([token containsString:@"ucyfdidrxbb8qhf0nx7iooyw"] ||
        [token containsString:@"news"]) {
        return @"news";
    }
    if ([token containsString:@"fecommunity"] ||
        [token containsString:@"communit"] ||
        [token containsString:@"post"]) {
        return @"posts";
    }
    if ([token containsString:@"ucegdi0xixxz-qjofpf4jskw"] ||
        [token containsString:@"sports"]) {
        return @"sports";
    }
    if ([token containsString:@"uctfrv9o2ahqozjjynzrv-xg"] ||
        [token containsString:@"learning"]) {
        return @"learning";
    }
    if ([token containsString:@"ucrpq4p1ql_hg8rkxikm1moq"] ||
        [token containsString:@"fashion"]) {
        return @"fashion";
    }
    if ([token containsString:@"feplaylist_aggregation"] ||
        [token containsString:@"playlist_aggregation"]) {
        return @"playlists";
    }
    if ([token containsString:@"fehistory"] ||
        [token isEqualToString:@"history"]) {
        return @"history";
    }
    if ([token containsString:@"fenotifications_inbox"] ||
        [token containsString:@"notifications_inbox"]) {
        return @"notifications";
    }
    if ([token isEqualToString:@"vlwl"] ||
        [token containsString:@"watch_later"]) {
        return @"watchlater";
    }
    if ([token containsString:@"short"] || [token containsString:@"reel"]) {
        return @"shorts";
    }
    if ([token containsString:@"subscription"]) {
        return @"subscriptions";
    }
    if ([token containsString:@"library"] ||
        [token containsString:@"you_tab"] ||
        [token isEqualToString:@"you"]) {
        return @"you";
    }
    if ([token containsString:@"create"] ||
        [token containsString:@"upload"] ||
        [token containsString:@"plus"]) {
        return @"create";
    }
    if ([token containsString:@"home"] ||
        [token containsString:@"what_to_watch"]) {
        return @"home";
    }
    return token;
}

static NSArray *YTMACETabItems(id renderer, NSString **setterName) {
    NSArray<NSString *> *getters = @[
        @"itemsArray",
        @"items",
        @"pivotBarItemsArray",
        @"pivotBarItems"
    ];
    NSArray<NSString *> *setters = @[
        @"setItemsArray:",
        @"setItems:",
        @"setPivotBarItemsArray:",
        @"setPivotBarItems:"
    ];
    for (NSUInteger index = 0; index < getters.count; index++) {
        id value = YTMACETabValue(renderer, @[getters[index]]);
        if ([value isKindOfClass:NSArray.class]) {
            if (setterName != NULL) {
                *setterName = setters[index];
            }
            return value;
        }
    }
    return nil;
}

static NSInteger YTMACETabOrderIndex(NSString *token, NSArray *order) {
    NSString *canonical = YTMACECanonicalTabToken(token);
    for (NSUInteger index = 0; index < order.count; index++) {
        id value = order[index];
        if (![value isKindOfClass:NSString.class]) continue;
        NSString *entry = [value lowercaseString];
        if ([canonical isEqualToString:entry] ||
            [canonical isEqualToString:YTMACECanonicalTabToken(entry)]) {
            return (NSInteger)index;
        }
    }
    for (NSUInteger index = 0; index < order.count; index++) {
        id value = order[index];
        if (![value isKindOfClass:NSString.class]) continue;
        if ([token containsString:[value lowercaseString]]) return (NSInteger)index;
    }
    return NSIntegerMax;
}

static void YTMACESetTabTitle(id target, NSString *text) {
    Class formattedClass = NSClassFromString(@"YTIFormattedString");
    SEL formattedSelector = NSSelectorFromString(@"formattedStringWithString:");
    id value = text;
    if (formattedClass != Nil && [formattedClass respondsToSelector:formattedSelector]) {
        value = ((id (*)(id, SEL, id))objc_msgSend)(
            formattedClass,
            formattedSelector,
            text
        );
    }
    SEL selector = NSSelectorFromString(@"setTitle:");
    if ([target respondsToSelector:selector]) {
        ((void (*)(id, SEL, id))objc_msgSend)(target, selector, value);
    }
}

static void YTMACEApplyTabName(id item, NSString *token) {
    NSDictionary *names =
        [NSUserDefaults.standardUserDefaults dictionaryForKey:@"YTMACE.Preference.Tabs.Names"];
    NSString *replacement = names[token] ?: names[YTMACECanonicalTabToken(token)];
    if (![replacement isKindOfClass:NSString.class] || replacement.length == 0) {
        return;
    }
    // Only touch the renderer that's set. Reading an unset one makes an empty
    // renderer, and setting its title replaces the real tab with a blank one.
    id target = item;
    if (YTMACEInteger(item, @"hasPivotBarItemRenderer") != 0) {
        target = YTMACETabValue(item, @[@"pivotBarItemRenderer"]);
    } else if (YTMACEInteger(item, @"hasPivotBarIconOnlyItemRenderer") != 0) {
        return; // icon-only tabs have no title
    }
    if (target == nil) return;
    YTMACESetTabTitle(target, replacement);
}

static BOOL YTMACETabFieldSet(id message, NSString *field) {
    NSString *suffix = [[field substringToIndex:1].uppercaseString stringByAppendingString:[field substringFromIndex:1]];
    SEL has = NSSelectorFromString([@"has" stringByAppendingString:suffix]);
    return ![message respondsToSelector:has] || ((BOOL (*)(id, SEL))objc_msgSend)(message, has);
}

static NSString *YTMACETabSetter(NSString *field) {
    return [NSString stringWithFormat:@"set%@%@:", [field substringToIndex:1].uppercaseString,
                                      [field substringFromIndex:1]];
}

static int32_t YTMACEOneofCase(id message, NSString *oneof) {
    SEL selector = NSSelectorFromString([oneof stringByAppendingString:@"OneOfCase"]);
    return [message respondsToSelector:selector] ? ((int32_t (*)(id, SEL))objc_msgSend)(message, selector) : 0;
}

static const int32_t YTMACEIconOnlyItemCase = 318370163;

static id YTMACELabeledTab(id item) {
    if (YTMACEFeatureEnabled(@"YTMACE.Preference.Tabs.LabelsHidden") ||
        YTMACEOneofCase(item, @"items") != YTMACEIconOnlyItemCase) {
        return item;
    }
    id iconOnly = YTMACEValue(item, @"pivotBarIconOnlyItemRenderer");
    id label = YTMACEValue(YTMACEValue(YTMACEValue(iconOnly, @"accessibility"), @"accessibilityData"), @"label");
    id renderer = YTMACENew(@"YTIPivotBarItemRenderer");
    id supported = YTMACENew(@"YTIPivotBarSupportedRenderers");
    if (![label isKindOfClass:NSString.class] || [label length] == 0 || renderer == nil || supported == nil) {
        return item;
    }
    for (NSString *field in @[@"pivotIdentifier", @"targetId", @"navigationEndpoint", @"accessibility",
                              @"presentationStyle", @"trackingParams", @"progressIndicator",
                              @"onSelected", @"onDeselected", @"indicator", @"onLongPress"]) {
        if (YTMACETabFieldSet(iconOnly, field)) {
            YTMACESetValue(renderer, YTMACETabSetter(field), YTMACEValue(iconOnly, field));
        }
    }
    NSString *image = @{@5: @"icon", @10: @"thumbnail", @16: @"avatar"}[@(YTMACEOneofCase(iconOnly, @"image"))];
    if (image != nil) {
        YTMACESetValue(renderer, YTMACETabSetter(image), YTMACEValue(iconOnly, image));
    }
    for (NSString *field in @[@"navigationType", @"notificationSelectionBehavior", @"isDisabled"]) {
        SEL getter = NSSelectorFromString(field);
        SEL setter = NSSelectorFromString(YTMACETabSetter(field));
        if (![iconOnly respondsToSelector:getter] || ![renderer respondsToSelector:setter] ||
            !YTMACETabFieldSet(iconOnly, field)) {
            continue;
        }
        if ([field isEqualToString:@"isDisabled"]) {
            BOOL value = ((BOOL (*)(id, SEL))objc_msgSend)(iconOnly, getter);
            ((void (*)(id, SEL, BOOL))objc_msgSend)(renderer, setter, value);
        } else {
            int32_t value = ((int32_t (*)(id, SEL))objc_msgSend)(iconOnly, getter);
            ((void (*)(id, SEL, int32_t))objc_msgSend)(renderer, setter, value);
        }
    }
    YTMACESetTabTitle(renderer, label);
    YTMACESetValue(supported, @"setPivotBarItemRenderer:", renderer);
    return supported;
}

static void YTMACEFillEmptyTabTitle(id item) {
    if (YTMACEFeatureEnabled(@"YTMACE.Preference.Tabs.LabelsHidden")) return;
    id renderer = YTMACEValue(item, @"pivotBarItemRenderer");
    if (renderer == nil) return;
    id title = YTMACEValue(YTMACEValue(renderer, @"title"), @"stringWithFormattingRemoved");
    if ([title isKindOfClass:NSString.class] && [title length] != 0) return;
    id label = YTMACEValue(YTMACEValue(YTMACEValue(renderer, @"accessibility"), @"accessibilityData"), @"label");
    if (![label isKindOfClass:NSString.class] || [label length] == 0) return;
    YTMACESetTabTitle(renderer, label);
}

static BOOL YTMACEIsDownloadTab(id item) {
    NSString *token = YTMACETabToken(item);
    if ([token containsString:@"ytmace"]) {
        return YES;
    }
    NSString *identifier = YTMACERawTabIdentifier(item, 0);
    if (identifier.length != 0) {
        return [[identifier lowercaseString] containsString:@"ytmace"];
    }
    NSString *description = [[item description] lowercaseString];
    return [description containsString:@"feytmace"] ||
        [description containsString:@"ytmace"];
}

static void YTMACESetPivotRenderer(id receiver, SEL selector, id renderer) {
    if (renderer != nil) {
        NSString *setterName = nil;
        NSArray *items = YTMACETabItems(renderer, &setterName);
        if (items != nil) {
            NSMutableArray *filtered = [NSMutableArray array];
            BOOL hasDownloadTab = NO;
            for (id item in items) {
                id candidate = item;
                NSString *token = YTMACETabToken(candidate);
                if (YTMACEIsDownloadTab(candidate)) {
                    BOOL duplicate = hasDownloadTab;
                    hasDownloadTab = YES;
                    YTMACENoteStartupIdentifier(@"ytmace", candidate);
                    if (!duplicate && YTMACEMasterEnabled() &&
                        ![NSUserDefaults.standardUserDefaults boolForKey:@"YTMACE.Preference.Tabs.Hidden.YTMACETab"]) {
                        [filtered addObject:candidate];
                    }
                    continue;
                }
                NSString *hideKey = YTMACEHideKeyForToken(token);
                YTMACEDebugLog(@"tabs", @"music tab token=%@ canonical=%@", token, YTMACECanonicalTabToken(token));
                YTMACENoteStartupIdentifier(YTMACECanonicalTabToken(token), candidate);
                if (YTMACEMasterEnabled() && hideKey != nil &&
                    [NSUserDefaults.standardUserDefaults boolForKey:hideKey]) {
                    continue;
                }
                if (YTMACEMasterEnabled()) {
                    candidate = YTMACELabeledTab(candidate);
                    YTMACEApplyTabName(candidate, token);
                }
                [filtered addObject:candidate];
            }

            NSMutableArray<NSDictionary *> *extraTabs = [@[
                @{@"token": @"music", @"id": @"UC-9-kyTW8ZkZNDHQJ6FgpwQ",
                  @"title": @"Music", @"key": @"YTMACE.Preference.Tabs.Hidden.Music", @"icon": @1001},
                @{@"token": @"live", @"id": @"UC4R8DWoMoI7CAwX8_LjQHig",
                  @"title": @"Live", @"key": @"YTMACE.Preference.Tabs.Hidden.Live", @"icon": @1002},
                @{@"token": @"gaming", @"id": @"UCOpNcN46UbXVtpKMrmU4Abg",
                  @"title": @"Gaming", @"key": @"YTMACE.Preference.Tabs.Hidden.Gaming", @"icon": @1003},
                @{@"token": @"news", @"id": @"UCYfdidRxbB8Qhf0Nx7ioOYw",
                  @"title": @"News", @"key": @"YTMACE.Preference.Tabs.Hidden.News", @"icon": @1004},
                @{@"token": @"sports", @"id": @"UCEgdi0XIXXZ-qJOFPf4JSKw",
                  @"title": @"Sports", @"key": @"YTMACE.Preference.Tabs.Hidden.Sports", @"icon": @1005},
                @{@"token": @"learning", @"id": @"UCtFRv9O2AHqOZjjynzrv-xg",
                  @"title": @"Learning", @"key": @"YTMACE.Preference.Tabs.Hidden.Learning", @"icon": @1006},
                @{@"token": @"fashion", @"id": @"UCrpQ4p1Ql_hG8rKXIKM1MOQ",
                  @"title": @"Fashion", @"key": @"YTMACE.Preference.Tabs.Hidden.Fashion", @"icon": @1007},
                @{@"token": @"playlists", @"id": @"FEplaylist_aggregation",
                  @"title": @"Playlists", @"key": @"YTMACE.Preference.Tabs.Hidden.Playlists", @"icon": @1008},
                @{@"token": @"history", @"id": @"FEhistory",
                  @"title": @"History", @"key": @"YTMACE.Preference.Tabs.Hidden.History", @"icon": @1009},
                @{@"token": @"notifications", @"id": @"FEnotifications_inbox",
                  @"title": @"Notifs", @"key": @"YTMACE.Preference.Tabs.Hidden.Notifs", @"icon": @1010},
                @{@"token": @"watchlater", @"id": @"VLWL",
                  @"title": @"WLater", @"key": @"YTMACE.Preference.Tabs.Hidden.WatchLater", @"icon": @1011},
                @{@"token": @"posts", @"id": @"FEpost_home",
                  @"title": @"Posts", @"key": @"YTMACE.Preference.Tabs.Hidden.Posts", @"icon": @1012},
                @{@"token": @"subscriptions", @"id": @"FEsubscriptions",
                  @"title": YTMACELocalized(@"Subscriptions"),
                  @"key": @"YTMACE.Preference.Tabs.Hidden.Subscriptions",
                  @"icon": @(YTMACESubscriptionsIconType() > 0 ? YTMACESubscriptionsIconType() : 1013)}
            ] mutableCopy];
            NSString *playlistBrowseID = YTMACECustomPlaylistBrowseID();
            if (playlistBrowseID != nil) {
                [extraTabs addObject:@{@"token": @"customplaylist", @"id": playlistBrowseID,
                    @"title": @"Playlist", @"key": @"YTMACE.Preference.Tabs.Hidden.CustomPlaylist", @"icon": @1014}];
            }
            NSMutableSet<NSString *> *present = [NSMutableSet set];
            for (id item in filtered) {
                [present addObject:YTMACECanonicalTabToken(YTMACETabToken(item))];
            }
            NSDictionary *customNames =
                [NSUserDefaults.standardUserDefaults dictionaryForKey:@"YTMACE.Preference.Tabs.Names"];
            [extraTabs removeAllObjects];
            // Explore, for accounts Music doesn't send it to. Only added once
            // it's turned on in Tabs, so accounts that already have it keep theirs.
            [extraTabs addObject:@{@"token": @"explore", @"id": @"FEmusic_explore",
                @"title": YTMACELocalized(@"Explore"), @"key": @"YTMACE.Preference.Tabs.Hidden.ExploreTab",
                @"icon": @1015, @"optIn": @YES}];
            for (NSDictionary *entry in extraTabs) {
                NSString *token = entry[@"token"];
                if ([NSUserDefaults.standardUserDefaults boolForKey:entry[@"key"]] ||
                    [present containsObject:token]) {
                    continue;
                }
                if ([entry[@"optIn"] boolValue] &&
                    [NSUserDefaults.standardUserDefaults objectForKey:entry[@"key"]] == nil) {
                    continue;
                }
                NSString *title = customNames[token] ?: entry[@"title"];
                id item = YTMACEMakeBrowsePivotItem(entry[@"id"],
                                                     title,
                                                     [entry[@"icon"] integerValue]);
                if (item != nil) {
                    id itemRenderer = YTMACEValue(item, @"pivotBarItemRenderer");
                    if (itemRenderer != nil) {
                        objc_setAssociatedObject(itemRenderer, YTMACEBuiltTabAssociation, @YES,
                                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    YTMACENoteStartupIdentifier(token, item);
                    [filtered addObject:item];
                    [present addObject:token];
                }
            }

            // No YTMACE downloads tab in Music.
            if (NO && YTMACEMasterEnabled() && !hasDownloadTab &&
                ![NSUserDefaults.standardUserDefaults boolForKey:@"YTMACE.Preference.Tabs.Hidden.YTMACETab"]) {
                id downloadItem = YTMACEMakePivotItem();
                if (downloadItem != nil) {
                    YTMACENoteStartupIdentifier(@"ytmace", downloadItem);
                    [filtered addObject:downloadItem];
                }
            }

            if (YTMACEMasterEnabled()) {
                for (id item in filtered) {
                    if (![YTMACECanonicalTabToken(YTMACETabToken(item)) isEqualToString:@"create"]) {
                        YTMACEFillEmptyTabTitle(item);
                    }
                }
            }

            NSArray *order =
                [NSUserDefaults.standardUserDefaults arrayForKey:@"YTMACE.Preference.Tabs.Order"];
            if (YTMACEMasterEnabled() && order.count != 0) {
                [filtered sortUsingComparator:^NSComparisonResult(id left, id right) {
                    NSInteger leftIndex =
                        YTMACETabOrderIndex(YTMACETabToken(left), order);
                    NSInteger rightIndex =
                        YTMACETabOrderIndex(YTMACETabToken(right), order);
                    if (leftIndex == rightIndex) {
                        return NSOrderedSame;
                    }
                    return leftIndex < rightIndex
                        ? NSOrderedAscending
                        : NSOrderedDescending;
                }];
            }

            NSMutableArray<NSString *> *finalTokens = [NSMutableArray array];
            for (id item in filtered) {
                NSString *token = YTMACETabToken(item);
                [finalTokens addObject:[NSString stringWithFormat:@"%@=%ld", YTMACECanonicalTabToken(token),
                    (long)YTMACETabOrderIndex(token, order ?: @[])]];
            }
            YTMACEDebugLog(@"tabbar", @"order %@ final %@", [order componentsJoinedByString:@","],
                           [finalTokens componentsJoinedByString:@","]);
            NSString *firstIdentifier = filtered.count != 0 ? YTMACERawTabIdentifier(filtered.firstObject, 0) : nil;
            if (firstIdentifier.length != 0) YTMACEFirstVisiblePivot = [firstIdentifier copy];
            SEL setter = NSSelectorFromString(setterName);
            if ([items isKindOfClass:NSMutableArray.class]) {
                [(NSMutableArray *)items setArray:filtered];
            } else if ([renderer respondsToSelector:setter]) {
                ((void (*)(id, SEL, id))objc_msgSend)(renderer, setter, filtered);
            }
        }
    }

    static Class floatingClass;
    if (floatingClass == Nil) floatingClass = NSClassFromString(@"YTFloatingPivotBarView");
    BOOL floating = floatingClass != Nil && [receiver isKindOfClass:floatingClass];
    if (floating) {
        NSArray *tabs = renderer != nil ? YTMACETabItems(renderer, NULL) : nil;
        YTMACEDebugLog(@"tabbar", @"floating bar renderer tabs=%lu", (unsigned long)tabs.count);
    }
    IMP original = floating ? OriginalSetFloatingPivotRenderer : OriginalSetPivotRenderer;
    if (original != NULL) {
        ((void (*)(id, SEL, id))original)(receiver, selector, renderer);
    }
}

static id YTMACEItemRenderer(UIView *view);

static BOOL YTMACEItemFlag(UIView *item, const char *name) {
    Ivar flag = class_getInstanceVariable(object_getClass(item), name);
    return flag != NULL && strcmp(ivar_getTypeEncoding(flag), @encode(BOOL)) == 0 &&
        *(BOOL *)((uint8_t *)(__bridge void *)item + ivar_getOffset(flag));
}

static IMP OriginalIsIconsOnly;

static BOOL YTMACEIsIconsOnly(id receiver, SEL selector) {
    if (!YTMACEFeatureEnabled(@"YTMACE.Preference.Tabs.LabelsHidden")) return NO;
    return OriginalIsIconsOnly != NULL && ((BOOL (*)(id, SEL))OriginalIsIconsOnly)(receiver, selector);
}

static BOOL YTMACEYouTubeDropsTabTitle(UIView *item) {
    if (!YTMACEItemFlag(item, "_enableIconOnlyBottomNav") && !YTMACEItemFlag(item, "_enableIconOnlyOfflinePivotBar")) {
        return NO;
    }
    id renderer = YTMACEItemRenderer(item);
    if (renderer == nil) return NO;
    id title = YTMACEValue(YTMACEValue(renderer, @"title"), @"stringWithFormattingRemoved");
    return ![title isKindOfClass:NSString.class] || [title length] == 0;
}

static BOOL YTMACEYouTubeHidesTabLabels(UIView *item) {
    if (YTMACEYouTubeDropsTabTitle(item)) return YES;
    SEL getter = NSSelectorFromString(@"hideLabel");
    if ([item respondsToSelector:getter] && ((BOOL (*)(id, SEL))objc_msgSend)(item, getter)) return YES;
    SEL barGetter = NSSelectorFromString(@"hideItemLabels");
    for (UIView *bar = item.superview; bar != nil; bar = bar.superview) {
        if ([bar respondsToSelector:barGetter]) return ((BOOL (*)(id, SEL))objc_msgSend)(bar, barGetter);
    }
    return NO;
}

static BOOL YTMACETabLabelsHidden(UIView *item) {
    BOOL hidden = YTMACEFeatureEnabled(@"YTMACE.Preference.Tabs.LabelsHidden");
    static Class floatingClass;
    if (floatingClass == Nil) floatingClass = NSClassFromString(@"YTFloatingPivotBarView");
    SEL getter = NSSelectorFromString(@"hideLabel");
    SEL setter = NSSelectorFromString(@"setHideLabel:");
    if (floatingClass == Nil || ![item respondsToSelector:getter] || ![item respondsToSelector:setter]) {
        return hidden || YTMACEYouTubeHidesTabLabels(item);
    }
    UIView *bar = item.superview;
    while (bar != nil && ![bar isKindOfClass:floatingClass]) bar = bar.superview;
    if (bar == nil) return hidden || YTMACEYouTubeHidesTabLabels(item);
    if (((BOOL (*)(id, SEL))objc_msgSend)(item, getter) != hidden) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(item, setter, hidden);
        [item setNeedsLayout];
    }
    return hidden || YTMACEYouTubeDropsTabTitle(item);
}

static void YTMACESetLabelsHidden(UIView *view, BOOL hidden) {
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:UILabel.class]) {
            subview.hidden = hidden;
            subview.alpha = hidden ? 0.0 : 1.0;
        }
        YTMACESetLabelsHidden(subview, hidden);
    }
}

static BOOL YTMACEInsidePivotItem(UIView *view) {
    for (UIView *current = view.superview; current != nil; current = current.superview) {
        if ([NSStringFromClass(current.class) containsString:@"PivotBarItemView"]) {
            return YES;
        }
    }
    return NO;
}

static UIView *YTMACEPivotItemAncestor(UIView *view) {
    for (UIView *current = view.superview; current != nil; current = current.superview) {
        if ([NSStringFromClass(current.class) containsString:@"PivotBarItemView"]) {
            return current;
        }
    }
    return nil;
}

static void YTMACEPivotLabelSetHidden(UILabel *receiver,
                                      SEL selector,
                                      BOOL hidden) {
    if (YTMACEFeatureEnabled(@"YTMACE.Preference.Tabs.LabelsHidden") &&
        YTMACEInsidePivotItem(receiver)) {
        hidden = YES;
    }
    if (OriginalPivotLabelSetHidden != NULL) {
        ((void (*)(id, SEL, BOOL))OriginalPivotLabelSetHidden)(
            receiver, selector, hidden
        );
    }
}

static void YTMACEPivotLabelSetAlpha(UILabel *receiver,
                                     SEL selector,
                                     CGFloat alpha) {
    if (YTMACEFeatureEnabled(@"YTMACE.Preference.Tabs.LabelsHidden") &&
        YTMACEInsidePivotItem(receiver)) {
        alpha = 0.0;
    }
    if (OriginalPivotLabelSetAlpha != NULL) {
        ((void (*)(id, SEL, CGFloat))OriginalPivotLabelSetAlpha)(
            receiver, selector, alpha
        );
    }
}

static UIImageView *YTMACEFindImageView(UIView *view);

static BOOL YTMACEContainsLabel(UIView *view) {
    if ([view isKindOfClass:UILabel.class]) return YES;
    for (UIView *child in view.subviews) {
        if (YTMACEContainsLabel(child)) return YES;
    }
    return NO;
}

static void YTMACECollectIconCandidates(UIView *view,
                                        UIView *root,
                                        NSMutableArray<UIView *> *candidates) {
    if (view != root && ![view isKindOfClass:UILabel.class]) {
        NSString *name = NSStringFromClass(view.class).lowercaseString;
        CGFloat width = CGRectGetWidth(view.bounds);
        CGFloat height = CGRectGetHeight(view.bounds);
        BOOL iconClass = [view isKindOfClass:UIImageView.class] ||
            [name containsString:@"icon"] || [name containsString:@"image"];
        BOOL iconSize = width >= 12.0 && height >= 12.0 &&
            width <= 64.0 && height <= 64.0;
        if ((view.tag == 0x59414345 || view.tag == YTMACEExtraIconTag ||
             iconClass) && iconSize) {
            [candidates addObject:view];
        }
    }
    for (UIView *child in view.subviews) {
        YTMACECollectIconCandidates(child, root, candidates);
    }
}

static UIView *YTMACEIconContainer(UIView *candidate, UIView *root) {
    UIView *container = candidate;
    while (container.superview != nil && container.superview != root) {
        UIView *parent = container.superview;
        if (YTMACEContainsLabel(parent) ||
            CGRectGetWidth(parent.bounds) > 80.0 ||
            CGRectGetHeight(parent.bounds) > 80.0) {
            break;
        }
        container = parent;
    }
    return container;
}

static void YTMACECenterPivotIcon(UIView *view, BOOL centered) {
    if (!centered) return;
    NSMutableArray<UIView *> *candidates = [NSMutableArray array];
    YTMACECollectIconCandidates(view, view, candidates);
    UIView *candidate = nil;
    CGFloat bestScore = CGFLOAT_MAX;
    CGPoint rootCenter = CGPointMake(CGRectGetMidX(view.bounds),
                                     CGRectGetMidY(view.bounds));
    for (UIView *item in candidates) {
        CGPoint center = [item.superview convertPoint:item.center toView:view];
        CGFloat score = fabs(center.x - rootCenter.x) +
            fabs(CGRectGetWidth(item.bounds) - 24.0) * 0.25 +
            (item.hidden ? 100.0 : 0.0);
        if (item.tag == 0x59414345 || item.tag == YTMACEExtraIconTag) {
            score -= 1000.0;
        }
        if (score < bestScore) {
            bestScore = score;
            candidate = item;
        }
    }
    UIView *iconView = candidate == nil ? nil : YTMACEIconContainer(candidate, view);
    if (iconView == nil || iconView.superview == nil) return;
    CGPoint target = [view convertPoint:CGPointMake(CGRectGetMidX(view.bounds),
                                                     CGRectGetMidY(view.bounds))
                                toView:iconView.superview];
    iconView.center = target;
}

static UILabel *YTMACEFindNativeLabel(UIView *view) {
    if ([view isKindOfClass:UILabel.class]) {
        return (view.tag == 0x59414347 || view.tag == YTMACEExtraLabelTag)
            ? nil : (UILabel *)view;
    }
    for (UIView *subview in view.subviews) {
        UILabel *label = YTMACEFindNativeLabel(subview);
        if (label != nil) {
            return label;
        }
    }
    return nil;
}

static UIColor *YTMACETabForegroundColor(UIView *view) {
    for (UIView *current = view.superview; current != nil; current = current.superview) {
        UIColor *color = [current.backgroundColor
            resolvedColorWithTraitCollection:view.traitCollection];
        CGFloat red = 0.0;
        CGFloat green = 0.0;
        CGFloat blue = 0.0;
        CGFloat alpha = 0.0;
        if ([color getRed:&red green:&green blue:&blue alpha:&alpha] &&
            alpha > 0.2) {
            CGFloat luminance = red * 0.2126 + green * 0.7152 + blue * 0.0722;
            return luminance < 0.5 ? UIColor.whiteColor : UIColor.blackColor;
        }
    }
    return [UIColor.labelColor
        resolvedColorWithTraitCollection:view.traitCollection];
}

static UIImageView *YTMACEFindImageView(UIView *view) {
    if ([view isKindOfClass:UIImageView.class]) {
        return (view.tag == 0x59414345 || view.tag == YTMACEExtraIconTag)
            ? nil : (UIImageView *)view;
    }
    for (UIView *subview in view.subviews) {
        UIImageView *imageView = YTMACEFindImageView(subview);
        if (imageView != nil) {
            return imageView;
        }
    }
    return nil;
}

static BOOL YTMACEViewIsVisible(UIView *view) {
    if (view.window == nil) {
        return NO;
    }
    for (UIView *current = view; current != nil; current = current.superview) {
        if (current.hidden || current.alpha < 0.01) {
            return NO;
        }
    }
    return YES;
}

static UIView *YTMACEFindDownloadsRoot(UIView *view) {
    if ([view.accessibilityIdentifier isEqualToString:@"YTMACEDownloadsRoot"]) {
        return view;
    }
    for (UIView *subview in view.subviews) {
        UIView *result = YTMACEFindDownloadsRoot(subview);
        if (result != nil) {
            return result;
        }
    }
    return nil;
}

static BOOL YTMACEDownloadsAreVisible(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) {
            continue;
        }
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            UIView *root = YTMACEFindDownloadsRoot(window);
            if (root != nil && YTMACEViewIsVisible(root)) {
                return YES;
            }
        }
    }
    return NO;
}

static BOOL YTMACENativeTabRows(UIView *view, CGRect *iconFrame, CGRect *labelFrame) {
    for (UIView *sibling in view.superview.subviews) {
        if (sibling == view || ![NSStringFromClass(sibling.class) containsString:@"PivotBarItemView"]) {
            continue;
        }
        UIButton *button = YTMACEValue(sibling, @"navigationButton");
        if (![button isKindOfClass:UIButton.class]) continue;
        UILabel *label = button.titleLabel;
        UIImageView *image = button.imageView;
        if (label.hidden || label.alpha < 0.01 || label.text.length == 0 || CGRectIsEmpty(label.frame) ||
            image == nil || image.hidden || CGRectIsEmpty(image.frame)) {
            continue;
        }
        // Measure the rows inside the sibling tab, not relative to this one:
        // tabs share a size, but on a vertical tab bar (iPhone Duo) they are
        // stacked, so converting to this tab would shift by the tab offset.
        *iconFrame = [button convertRect:image.frame toView:sibling];
        *labelFrame = [button convertRect:label.frame toView:sibling];
        return YES;
    }
    return NO;
}

static void YTMACELayoutTabIconAndLabel(UIView *view, UIView *icon, UILabel *label, BOOL hideLabel) {
    CGFloat width = CGRectGetWidth(view.bounds);
    CGFloat height = CGRectGetHeight(view.bounds);
    CGFloat size = 24.0;
    CGFloat labelHeight = ceil(label.font.lineHeight);
    CGFloat iconY = hideLabel ? (height - size) * 0.5 : (height - size - 2.0 - labelHeight) * 0.5;
    CGFloat labelY = iconY + size + 2.0;
    CGRect nativeIcon = CGRectZero;
    CGRect nativeLabel = CGRectZero;
    if (!hideLabel && YTMACENativeTabRows(view, &nativeIcon, &nativeLabel)) {
        iconY = CGRectGetMidY(nativeIcon) - size * 0.5;
        labelY = CGRectGetMinY(nativeLabel);
        labelHeight = CGRectGetHeight(nativeLabel);
    }
    icon.frame = CGRectMake((width - size) * 0.5, iconY, size, size);
    label.frame = CGRectMake(0.0, labelY, width, labelHeight);
}

static void YTMACERestorePivotItem(UIView *view,
                                   UILabel *nativeLabel,
                                   BOOL hideLabel) {
    [[view viewWithTag:0x59414347] removeFromSuperview];
    [[view viewWithTag:0x59414345] removeFromSuperview];
    objc_setAssociatedObject(view,
                             YTMACETabAssociation,
                             nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (nativeLabel != nil) {
        nativeLabel.hidden = hideLabel;
        nativeLabel.alpha = 1.0;
    }
    UIImageView *nativeImageView = YTMACEFindImageView(view);
    if (nativeImageView != nil) {
        nativeImageView.hidden = NO;
    }
}

static void YTMACEApplyDownloadIcon(UIView *view) {
    UILabel *nativeLabel = YTMACEFindNativeLabel(view);
    NSString *token = YTMACETabToken(view);
    NSString *text = nativeLabel.text ?: @"";
    BOOL exactIdentifier = [token isEqualToString:@"feytmace"];
    BOOL exactLabel = [text caseInsensitiveCompare:@"YTMACE"] == NSOrderedSame;
    BOOL associated = [objc_getAssociatedObject(
        view,
        YTMACETabAssociation
    ) boolValue];
    BOOL definiteOther = (token.length != 0 && !exactIdentifier) ||
        (text.length != 0 && !exactLabel);
    BOOL hideLabel = YTMACETabLabelsHidden(view);
    if (definiteOther) {
        YTMACERestorePivotItem(view, nativeLabel, hideLabel);
        return;
    }
    BOOL recognized = exactIdentifier || exactLabel || associated;
    if (!recognized) {
        return;
    }
    objc_setAssociatedObject(view,
                             YTMACETabAssociation,
                             @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIImageView *nativeImageView = YTMACEFindImageView(view);
    UIColor *tabColor = YTMACETabForegroundColor(view);
    UILabel *label = (UILabel *)[view viewWithTag:0x59414347];
    if (nativeLabel != nil) {
        nativeLabel.text = @"";
        nativeLabel.hidden = YES;
        nativeLabel.alpha = 0.0;
    }
    if (label == nil) {
        label = [[UILabel alloc] initWithFrame:CGRectZero];
        label.tag = 0x59414347;
        label.text = @"YTMACE";
        label.font = nativeLabel.font ?: [UIFont systemFontOfSize:10.0];
        label.textAlignment = NSTextAlignmentCenter;
        label.autoresizingMask = UIViewAutoresizingFlexibleWidth |
            UIViewAutoresizingFlexibleTopMargin;
        [view addSubview:label];
    }
    label.textColor = tabColor;
    label.hidden = hideLabel;
    label.alpha = 1.0;
    BOOL selected = [objc_getAssociatedObject(
        view,
        YTMACETabSelectedAssociation
    ) boolValue];
    SEL selectedSelector = NSSelectorFromString(@"isSelected");
    if ([view respondsToSelector:selectedSelector]) {
        selected = selected ||
            ((BOOL (*)(id, SEL))objc_msgSend)(view, selectedSelector);
    }
    selected = selected ||
        ((view.accessibilityTraits & UIAccessibilityTraitSelected) != 0) ||
        YTMACEDownloadsAreVisible();
    if ([objc_getAssociatedObject(view, YTMACETabDragOutAssociation) boolValue]) selected = NO;
    UIImage *image = YTMACEDownloadTabImage(selected);
    UIImageView *imageView = (UIImageView *)[view viewWithTag:0x59414345];
    if (imageView == nil) {
        imageView = [[UIImageView alloc] initWithFrame:CGRectZero];
        imageView.tag = 0x59414345;
        imageView.contentMode = UIViewContentModeScaleAspectFit;
        imageView.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
            UIViewAutoresizingFlexibleRightMargin |
            UIViewAutoresizingFlexibleBottomMargin;
        [view addSubview:imageView];
    }
    if (nativeImageView != nil && nativeImageView != imageView) {
        nativeImageView.hidden = YES;
    }
    imageView.image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    imageView.tintColor = tabColor;
    imageView.hidden = NO;
    YTMACELayoutTabIconAndLabel(view, imageView, label, hideLabel);
}

static NSDictionary *YTMACEExtraTabIcon(NSString *token) {
    static NSDictionary *icons;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        icons = @{
            @"music": @[@"yt_outline_music_24pt_3x_Normal",
                         @"music_24pt_3x_Normal",
                         @"music.note", @"music.note"],
            @"live": @[@"live_24pt_3x_Normal", @"ic_youtube_live_3x_Normal",
                        @"dot.radiowaves.left.and.right",
                        @"dot.radiowaves.left.and.right"],
            @"gaming": @[@"gaming_24pt_3x_Normal",
                          @"gaming_24pt_3x_Normal_fill",
                          @"gamecontroller", @"gamecontroller.fill"],
            @"news": @[@"news_24pt_3x_Normal", @"news_24pt_3x_Normal",
                        @"newspaper", @"newspaper.fill"],
            @"sports": @[@"G_sport", @"G_sport_fill",
                          @"trophy", @"trophy.fill"],
            @"learning": @[@"G_Learning", @"G_Learning_fill",
                            @"graduationcap", @"graduationcap.fill"],
            @"fashion": @[@"fashion_24pt_3x_Normal",
                           @"fashion_24pt_3x_Normal",
                           @"tshirt", @"tshirt.fill"],
            @"playlists": @[@"playlist", @"playlist_fill",
                             @"music.note.list", @"music.note.list"],
            @"history": @[@"history", @"history_fill",
                           @"clock.arrow.circlepath",
                           @"clock.arrow.circlepath"],
            @"notifications": @[@"ic_notifications_none_3x_Normal",
                                 @"ic_notifications_3x_Normal",
                                 @"bell", @"bell.fill"],
            @"explore": @[@"", @"", @"safari", @"safari.fill"],
            @"customplaylist": @[@"playlist", @"playlist_fill",
                                  @"list.bullet.rectangle", @"list.bullet.rectangle.fill"],
            @"watchlater": @[@"clock_24pt_3x_Normal",
                              @"yt_fill_clock_24pt_3x_Normal",
                              @"clock", @"clock.fill"],
            @"posts": @[@"", @"",
                         @"bubble.left.and.bubble.right",
                         @"bubble.left.and.bubble.right.fill"],
            @"subscriptions": @[@"youtube_outline/subscriptions_cairo_24pt", @"youtube_fill/subscriptions_cairo_24pt",
                                 @"rectangle.stack", @"rectangle.stack.fill"]
        };
    });
    NSArray *values = icons[token];
    return values == nil ? nil : @{
        @"normalAsset": values[0],
        @"selectedAsset": values[1],
        @"normalSymbol": values[2],
        @"selectedSymbol": values[3]
    };
}

static BOOL YTMACEPivotItemSelected(UIView *view) {
    if ([objc_getAssociatedObject(view, YTMACETabDragOutAssociation) boolValue]) return NO;
    BOOL selected = [objc_getAssociatedObject(
        view,
        YTMACETabSelectedAssociation
    ) boolValue];
    SEL selector = NSSelectorFromString(@"isSelected");
    if ([view respondsToSelector:selector]) {
        selected = selected ||
            ((BOOL (*)(id, SEL))objc_msgSend)(view, selector);
    }
    return selected ||
        ((view.accessibilityTraits & UIAccessibilityTraitSelected) != 0);
}

static id YTMACEItemRenderer(UIView *view) {
    id renderer = nil;
    @try {
        renderer = [view valueForKey:@"renderer"];
    } @catch (__unused NSException *exception) {
    }
    return renderer;
}

static BOOL YTMACEIsBuiltTab(id renderer) {
    if (renderer == nil) return NO;
    id nested = YTMACEValue(renderer, @"pivotBarItemRenderer");
    return objc_getAssociatedObject(renderer, YTMACEBuiltTabAssociation) != nil ||
        (nested != nil && objc_getAssociatedObject(nested, YTMACEBuiltTabAssociation) != nil);
}

static void YTMACEApplyExtraTabIcon(UIView *view) {
    NSString *token = YTMACECanonicalTabToken(YTMACETabToken(view));
    id renderer = token.length == 0 || [token isEqualToString:@"subscriptions"]
        ? YTMACEItemRenderer(view) : nil;
    if (token.length == 0) token = YTMACECanonicalTabToken(YTMACETabToken(renderer));
    NSDictionary *config = YTMACEExtraTabIcon(token);
    if (config == nil) {
        UILabel *nativeLabel = YTMACEFindNativeLabel(view);
        NSString *hint = [[NSString stringWithFormat:@"%@ %@ %@ %@",
            nativeLabel.text ?: @"", view.accessibilityLabel ?: @"",
            view.accessibilityIdentifier ?: @"", view.description ?: @""] lowercaseString];
        NSDictionary *aliases = @{
            @"music": @[@"music"],
            @"live": @[@"live"],
            @"gaming": @[@"gaming"],
            @"news": @[@"news"],
            @"sports": @[@"sports"],
            @"learning": @[@"learning"],
            @"fashion": @[@"fashion"],
            @"playlists": @[@"playlists", @"playlist"],
            @"history": @[@"history"],
            @"notifications": @[@"notifs", @"notifications"],
            @"watchlater": @[@"wlater", @"watch later"],
            @"posts": @[@"posts", @"post"]
        };
        for (NSString *candidate in aliases) {
            for (NSString *alias in aliases[candidate]) {
                if ([hint containsString:alias]) {
                    token = candidate;
                    config = YTMACEExtraTabIcon(token);
                    break;
                }
            }
            if (config != nil) break;
        }
    }
    if ([token isEqualToString:@"subscriptions"] &&
        (!YTMACEIsBuiltTab(renderer) || YTMACESubscriptionsIconType() > 0)) {
        config = nil;
    }
    if (config == nil) {
        [[view viewWithTag:YTMACEExtraIconTag] removeFromSuperview];
        [[view viewWithTag:YTMACEExtraLabelTag] removeFromSuperview];
        return;
    }
    UIImageView *nativeImage = YTMACEFindImageView(view);
    if (nativeImage != nil) {
        nativeImage.hidden = YES;
    }
    UIImageView *icon = (UIImageView *)[view viewWithTag:YTMACEExtraIconTag];
    if (icon == nil) {
        icon = [[UIImageView alloc] initWithFrame:CGRectZero];
        icon.tag = YTMACEExtraIconTag;
        icon.contentMode = UIViewContentModeScaleAspectFit;
        icon.userInteractionEnabled = NO;
        [view addSubview:icon];
    }
    BOOL selected = YTMACEPivotItemSelected(view);
    NSString *asset = config[selected ? @"selectedAsset" : @"normalAsset"];
    NSString *symbol = config[selected ? @"selectedSymbol" : @"normalSymbol"];
    UIImage *image = YTMACEAssetImage(asset, nil) ?:
        YTMACEYouTubeImage(asset.length != 0 ? @[asset] : @[], symbol);
    if (image == nil) {
        image = [UIImage systemImageNamed:@"circle"];
    }
    icon.image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    icon.tintColor = YTMACETabForegroundColor(view);
    icon.hidden = NO;
    BOOL hideLabel = YTMACETabLabelsHidden(view);
    UILabel *nativeLabel = YTMACEFindNativeLabel(view);
    UILabel *label = (UILabel *)[view viewWithTag:YTMACEExtraLabelTag];
    NSString *title = nativeLabel.text.length != 0
        ? nativeLabel.text : label.text;
    UIFont *font = nativeLabel.font ?: label.font;
    if (nativeLabel != nil) {
        nativeLabel.text = @"";
        nativeLabel.hidden = YES;
        nativeLabel.alpha = 0.0;
    }
    if (label == nil) {
        label = [[UILabel alloc] initWithFrame:CGRectZero];
        label.tag = YTMACEExtraLabelTag;
        label.textAlignment = NSTextAlignmentCenter;
        label.userInteractionEnabled = NO;
        [view addSubview:label];
    }
    label.text = title;
    label.font = font ?: [UIFont systemFontOfSize:10.0];
    label.textColor = icon.tintColor;
    label.hidden = hideLabel;
    label.alpha = hideLabel ? 0.0 : 1.0;
    YTMACELayoutTabIconAndLabel(view, icon, label, hideLabel);
}

static NSString *const YTMACETintModeKey = @"YTMACE.Preference.Tabs.SelectedTint";
static NSString *const YTMACETintColorKey = @"YTMACE.Preference.Tabs.SelectedTintColor";
static const void *YTMACENativeTextColorAssociation = &YTMACENativeTextColorAssociation;
static const void *YTMACENativeIconAssociation = &YTMACENativeIconAssociation;
static IMP OriginalPivotLabelSetTextColor;
static NSInteger YTMACETintMode;
static UIColor *YTMACETintColor;

static NSString *YTMACEPivotItemIdentifier(UIView *item);
static UIImageView *YTMACEFindPhotoView(UIView *view);

static BOOL YTMACERefreshTabTint(void) {
    NSInteger mode = [YTMACEPreferenceObject(YTMACETintModeKey) integerValue];
    id stored = YTMACEPreferenceObject(YTMACETintColorKey);
    NSString *value = [[([stored isKindOfClass:NSString.class] ? stored : @"#0A84FF")
        stringByReplacingOccurrencesOfString:@"#" withString:@""] uppercaseString];
    unsigned int rgb = 0x0A84FF;
    if (value.length == 6) [[NSScanner scannerWithString:value] scanHexInt:&rgb];
    UIColor *color = [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                                     green:((rgb >> 8) & 0xFF) / 255.0
                                      blue:(rgb & 0xFF) / 255.0
                                     alpha:1.0];
    BOOL changed = mode != YTMACETintMode || ![color isEqual:YTMACETintColor];
    YTMACETintMode = mode;
    YTMACETintColor = color;
    return changed;
}

static void YTMACESetLabelColor(UILabel *label, UIColor *color) {
    if (color == nil || [label.textColor isEqual:color]) return;
    if (OriginalPivotLabelSetTextColor != NULL) {
        ((void (*)(id, SEL, id))OriginalPivotLabelSetTextColor)(label, @selector(setTextColor:), color);
    } else {
        label.textColor = color;
    }
}

static void YTMACEPivotLabelSetTextColor(UILabel *receiver, SEL selector, UIColor *color) {
    // Light Theme turns Music's white text dark (this is the one UILabel hook).
    color = YTMACEMusicLightText(receiver, color);
    if (YTMACETintMode != 0) {
        UIView *item = YTMACEPivotItemAncestor(receiver);
        if (item != nil) {
            objc_setAssociatedObject(receiver, YTMACENativeTextColorAssociation, color,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (YTMACEPivotItemSelected(item)) color = YTMACETintColor;
        }
    }
    if (OriginalPivotLabelSetTextColor != NULL) {
        ((void (*)(id, SEL, id))OriginalPivotLabelSetTextColor)(receiver, selector, color);
    }
}

static void YTMACECollectLabels(UIView *view, NSMutableArray<UILabel *> *labels) {
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:UILabel.class]) [labels addObject:(UILabel *)subview];
        YTMACECollectLabels(subview, labels);
    }
}

static void YTMACEApplyTabTint(UIView *item) {
    BOOL tinted = YTMACETintMode != 0 && YTMACEPivotItemSelected(item);
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    YTMACECollectLabels(item, labels);
    for (UILabel *label in labels) {
        UIColor *native = objc_getAssociatedObject(label, YTMACENativeTextColorAssociation);
        if (YTMACETintMode == 0) {
            if (native == nil) continue;
            objc_setAssociatedObject(label, YTMACENativeTextColorAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            YTMACESetLabelColor(label, native);
            continue;
        }
        if (native == nil && label.textColor != nil && ![label.textColor isEqual:YTMACETintColor]) {
            native = label.textColor;
            objc_setAssociatedObject(label, YTMACENativeTextColorAssociation, native,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        YTMACESetLabelColor(label, tinted ? YTMACETintColor : native);
    }
    BOOL avatar = [YTMACEPivotItemIdentifier(item) isEqualToString:@"FElibrary"] &&
        YTMACEFindPhotoView(item) != nil;
    BOOL tintIcon = tinted && YTMACETintMode == 2 && !avatar;
    for (NSNumber *tag in @[@0x59414345, @(YTMACEExtraIconTag)]) {
        UIView *custom = [item viewWithTag:tag.integerValue];
        if (tintIcon && [custom isKindOfClass:UIImageView.class]) custom.tintColor = YTMACETintColor;
    }
    UIImageView *icon = YTMACEFindImageView(item);
    NSArray *native = icon != nil ? objc_getAssociatedObject(icon, YTMACENativeIconAssociation) : nil;
    if (native == nil) return;
    objc_setAssociatedObject(icon, YTMACENativeIconAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (icon.image == native[1]) icon.image = native[0];
    icon.tintColor = native[2];
}

static IMP OriginalIconTintSelected;

static UIColor *YTMACEIconTintSelected(UIView *receiver, SEL selector) {
    if (YTMACETintMode == 2 && ![YTMACEPivotItemIdentifier(receiver) isEqualToString:@"FElibrary"]) {
        return YTMACETintColor;
    }
    return OriginalIconTintSelected == NULL ? nil
        : ((id (*)(id, SEL))OriginalIconTintSelected)(receiver, selector);
}

static void YTMACERestyleSelectedTab(UIView *item) {
    SEL setter = NSSelectorFromString(@"setSelected:");
    if (!YTMACEPivotItemSelected(item) || ![item respondsToSelector:setter]) return;
    ((void (*)(id, SEL, BOOL))objc_msgSend)(item, setter, YES);
}

static void YTMACEApplyPivotItemPresentation(UIView *view) {
    BOOL hideLabels = YTMACETabLabelsHidden(view);
    YTMACESetLabelsHidden(view, hideLabels);
    YTMACEApplyDownloadIcon(view);
    YTMACEApplyExtraTabIcon(view);
    YTMACECenterPivotIcon(view, hideLabels);
    YTMACEApplyTabTint(view);
}

static void YTMACEPivotButtonLayout(UIView *receiver, SEL selector) {
    if (OriginalPivotButtonLayout != NULL) {
        ((void (*)(id, SEL))OriginalPivotButtonLayout)(receiver, selector);
    }
    if (YTMACETintMode != 0) {
        UIView *tintItem = YTMACEPivotItemAncestor(receiver);
        if (tintItem != nil) YTMACEApplyTabTint(tintItem);
    }
    UIView *item = YTMACEPivotItemAncestor(receiver);
    if (item == nil || CGRectIsEmpty(item.bounds) || !YTMACETabLabelsHidden(item)) return;
    YTMACESetLabelsHidden(receiver, YES);
    UIImageView *icon = nil;
    for (UIView *child in receiver.subviews) {
        if (![child isKindOfClass:UIImageView.class] || child.hidden ||
            CGRectGetWidth(child.bounds) < 12.0 ||
            CGRectGetHeight(child.bounds) < 12.0) {
            continue;
        }
        icon = (UIImageView *)child;
        break;
    }
    if (icon == nil) return;
    CGPoint target = [item convertPoint:CGPointMake(CGRectGetMidX(item.bounds),
                                                    CGRectGetMidY(item.bounds))
                                  toView:receiver];
    icon.center = target;
}

static BOOL YTMACEContainsCreateText(NSString *value) {
    NSString *text = value.lowercaseString;
    return [text containsString:@"create"] ||
        [text containsString:@"upload"] ||
        [text containsString:@"add video"];
}

static void YTMACEHideCreateViews(UIView *view) {
    BOOL hideCreate = [NSUserDefaults.standardUserDefaults boolForKey:@"YTMACE.Preference.Tabs.Hidden.Create"];
    for (UIView *subview in view.subviews) {
        NSString *label = subview.accessibilityLabel;
        NSString *identifier = subview.accessibilityIdentifier;
        NSString *className = NSStringFromClass(subview.class);
        if (hideCreate &&
            (YTMACEContainsCreateText(label) ||
             YTMACEContainsCreateText(identifier) ||
             YTMACEContainsCreateText(className))) {
            subview.hidden = YES;
            subview.userInteractionEnabled = NO;
        }
        YTMACEHideCreateViews(subview);
    }
}

static NSString * const YTMACETabBarGlassModeKey = @"YTMACE.Preference.Tabs.GlassMode";

// 0 Default, 1 YTMACE, 3 Off, 4 YTMACE Compact (reported as 1).
NSInteger YTMACETabBarGlassMode(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id value = [defaults objectForKey:YTMACETabBarGlassModeKey];
    if ([value respondsToSelector:@selector(integerValue)]) {
        NSInteger mode = [value integerValue];
        // 2 was Music's own glass bar, which is broken; it's no longer offered.
        if (mode == 2) return 0;
        return mode == 4 ? 1 : mode;
    }
    return [defaults boolForKey:@"YTMACE.Preference.Tabs.Glass"] ? 1 : 0;
}

// The YTMACE bar at about the height of YouTube's own glass bar.
static BOOL YTMACETabBarCompact(void) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:YTMACETabBarGlassModeKey];
    return [value respondsToSelector:@selector(integerValue)] && [value integerValue] == 4;
}

BOOL YTMACETabBarOwnGlass(void) {
    return YTMACETabBarGlassMode() == 1;
}

static IMP YTMACEOrigYouTubeGlass;
static IMP YTMACEOrigYouTubeGlassImpl;
static IMP YTMACEOrigGlassAvailable;
static IMP YTMACEOrigGlassCompute;
static IMP YTMACEOrigPivotGlassEffect;
static IMP YTMACEOrigPivotGlassEffectStyle;

static BOOL YTMACEForcedYouTubeGlass(IMP original, id receiver, SEL selector) {
    NSInteger mode = YTMACETabBarGlassMode();
    BOOL value = original != NULL ? ((BOOL (*)(id, SEL))original)(receiver, selector) : NO;
    YTMACEDebugLog(@"glass", @"%@ %@ original=%d mode=%ld", NSStringFromClass(object_getClass(receiver)),
                   NSStringFromSelector(selector), value, (long)mode);
    if (mode == 2) return YES;
    if (mode == 1 || mode == 3) return NO;
    return value;
}

static BOOL YTMACEYouTubeGlass(id receiver, SEL selector) {
    return YTMACEForcedYouTubeGlass(YTMACEOrigYouTubeGlass, receiver, selector);
}

static BOOL YTMACEYouTubeGlassImpl(id receiver, SEL selector) {
    return YTMACEForcedYouTubeGlass(YTMACEOrigYouTubeGlassImpl, receiver, selector);
}

static BOOL YTMACEGlassAvailableValue(IMP original, id receiver, SEL selector) {
    BOOL value = original != NULL ? ((BOOL (*)(id, SEL))original)(receiver, selector) : NO;
    YTMACEDebugLog(@"glass", @"M3CLiquidGlass %@ original=%d", NSStringFromSelector(selector), value);
    if (YTMACETabBarGlassMode() == 2 && NSClassFromString(@"UIGlassEffect") != Nil) return YES;
    return value;
}

static BOOL YTMACEGlassAvailable(id receiver, SEL selector) {
    return YTMACEGlassAvailableValue(YTMACEOrigGlassAvailable, receiver, selector);
}

static BOOL YTMACEGlassCompute(id receiver, SEL selector) {
    return YTMACEGlassAvailableValue(YTMACEOrigGlassCompute, receiver, selector);
}

static id YTMACEPivotGlassValue(id value, SEL selector) {
    NSInteger mode = YTMACETabBarGlassMode();
    YTMACEDebugLog(@"glass", @"YTPivotBarView %@ effect=%@ mode=%ld", NSStringFromSelector(selector),
                   value != nil ? NSStringFromClass([value class]) : @"nil", (long)mode);
    return mode == 1 || mode == 3 ? nil : value;
}

static id YTMACEPivotGlassEffect(id receiver, SEL selector) {
    id value = ((id (*)(id, SEL))YTMACEOrigPivotGlassEffect)(receiver, selector);
    return YTMACEPivotGlassValue(value, selector);
}

static id YTMACEPivotGlassEffectStyle(id receiver, SEL selector, NSInteger style) {
    id value = ((id (*)(id, SEL, NSInteger))YTMACEOrigPivotGlassEffectStyle)(receiver, selector, style);
    return YTMACEPivotGlassValue(value, selector);
}

static IMP YTMACEOrigFloatyBars;
static IMP YTMACEOrigFloatyBarsImpl;
static IMP YTMACEOrigFloatingStyle;
static IMP YTMACEOrigFloatingStyleImpl;
static IMP YTMACEOrigPivotSetFloatingStyle;

static BOOL YTMACEFloatyValue(IMP original, id receiver, SEL selector) {
    BOOL value = original != NULL ? ((BOOL (*)(id, SEL))original)(receiver, selector) : NO;
    NSInteger mode = YTMACETabBarGlassMode();
    YTMACEDebugLog(@"glass", @"%@ %@ original=%d mode=%ld", NSStringFromClass(object_getClass(receiver)),
                   NSStringFromSelector(selector), value, (long)mode);
    if (mode == 2) return YES;
    if (mode == 1 || mode == 3) return NO;
    return value;
}

static BOOL YTMACEFloatyBars(id receiver, SEL selector) {
    return YTMACEFloatyValue(YTMACEOrigFloatyBars, receiver, selector);
}

static BOOL YTMACEFloatyBarsImpl(id receiver, SEL selector) {
    return YTMACEFloatyValue(YTMACEOrigFloatyBarsImpl, receiver, selector);
}

static long long YTMACEFloatingStyleValue(IMP original, id receiver, SEL selector) {
    long long value = original != NULL ? ((long long (*)(id, SEL))original)(receiver, selector) : 0;
    NSInteger mode = YTMACETabBarGlassMode();
    YTMACEDebugLog(@"glass", @"%@ %@ original=%lld mode=%ld", NSStringFromClass(object_getClass(receiver)),
                   NSStringFromSelector(selector), value, (long)mode);
    if (mode == 2) return 2;
    if (mode == 1 || mode == 3) return 0;
    return value;
}

static long long YTMACEFloatingStyle(id receiver, SEL selector) {
    return YTMACEFloatingStyleValue(YTMACEOrigFloatingStyle, receiver, selector);
}

static long long YTMACEFloatingStyleImpl(id receiver, SEL selector) {
    return YTMACEFloatingStyleValue(YTMACEOrigFloatingStyleImpl, receiver, selector);
}

static void YTMACEPivotSetFloatingStyle(id receiver, SEL selector, long long style) {
    NSInteger mode = YTMACETabBarGlassMode();
    if ((mode == 1 || mode == 3) && style == 2) style = 0;
    ((void (*)(id, SEL, long long))YTMACEOrigPivotSetFloatingStyle)(receiver, selector, style);
}

static BOOL YTMACEMethodTypesMatch(Class cls, NSString *selector, BOOL meta, const char *prefix) {
    Method method = meta ? class_getClassMethod(cls, NSSelectorFromString(selector))
                         : class_getInstanceMethod(cls, NSSelectorFromString(selector));
    const char *types = method != NULL ? method_getTypeEncoding(method) : NULL;
    return types != NULL && strncmp(types, prefix, strlen(prefix)) == 0;
}

static IMP YTMACEOrigInfoDictionary;
static IMP YTMACEOrigInfoObject;
static NSString * const YTMACEDesignCompatibilityKey = @"UIDesignRequiresCompatibility";

// Lets YouTube run above 60 Hz on ProMotion screens (iOS caps iPhone apps without this key).
static NSString * const YTMACEFrameRateKey = @"CADisableMinimumFrameDurationOnPhone";
static BOOL YTMACEStripDesignCompatibility;
static BOOL YTMACEUnlockFrameRate;

static NSDictionary *YTMACEInfoDictionary(NSBundle *self, SEL _cmd) {
    NSDictionary *info = ((id (*)(id, SEL))YTMACEOrigInfoDictionary)(self, _cmd);
    if (self != NSBundle.mainBundle) return info;
    BOOL design = YTMACEStripDesignCompatibility && info[YTMACEDesignCompatibilityKey] != nil;
    BOOL frames = YTMACEUnlockFrameRate && ![info[YTMACEFrameRateKey] boolValue];
    if (!design && !frames) return info;
    NSMutableDictionary *copy = [info mutableCopy];
    if (design) [copy removeObjectForKey:YTMACEDesignCompatibilityKey];
    if (frames) copy[YTMACEFrameRateKey] = @YES;
    return copy;
}

static id YTMACEInfoObject(NSBundle *self, SEL _cmd, NSString *key) {
    if (self == NSBundle.mainBundle) {
        if (YTMACEStripDesignCompatibility && [key isEqualToString:YTMACEDesignCompatibilityKey]) return nil;
        if (YTMACEUnlockFrameRate && [key isEqualToString:YTMACEFrameRateKey]) return @YES;
    }
    return ((id (*)(id, SEL, id))YTMACEOrigInfoObject)(self, _cmd, key);
}

static void YTMACEInstallInfoHooks(void) {
    static BOOL installed;
    if (installed) return;
    installed = YES;
    YTMACEInstallInstanceHook(@"NSBundle", @"infoDictionary",
        (IMP)YTMACEInfoDictionary, &YTMACEOrigInfoDictionary);
    YTMACEInstallInstanceHook(@"NSBundle", @"objectForInfoDictionaryKey:",
        (IMP)YTMACEInfoObject, &YTMACEOrigInfoObject);
}

// Before Core Animation first reads the key.
__attribute__((constructor)) static void YTMACEInstallProMotion(void) {
    if (![NSUserDefaults.standardUserDefaults boolForKey:@"YTMACE.Preference.App.ProMotion"]) return;
    YTMACEUnlockFrameRate = YES;
    id info = (__bridge id)CFBundleGetInfoDictionary(CFBundleGetMainBundle());
    BOOL set = NO;
    if ([info respondsToSelector:@selector(setObject:forKey:)]) {
        @try {
            [info setObject:@YES forKey:YTMACEFrameRateKey];
            set = YES;
        } @catch (__unused NSException *exception) {
        }
    }
    YTMACEInstallInfoHooks();
    YTMACEDownloadLog(@"promotion", @"frame rate key set=%d", set);
}

__attribute__((constructor)) static void YTMACEInstallLiquidGlassDesign(void) {
    BOOL config = YTMACEMethodTypesMatch(NSClassFromString(@"YTColdConfig"),
        @"mainAppCoreClientIos27EnableLiquidGlass", NO, "B16") &&
        YTMACEInstallInstanceHook(@"YTColdConfig", @"mainAppCoreClientIos27EnableLiquidGlass",
            (IMP)YTMACEYouTubeGlass, &YTMACEOrigYouTubeGlass);
    BOOL impl = YTMACEMethodTypesMatch(NSClassFromString(@"YTColdConfigMainAppCoreClientImpl"),
        @"ios27EnableLiquidGlass", NO, "B16") &&
        YTMACEInstallInstanceHook(@"YTColdConfigMainAppCoreClientImpl", @"ios27EnableLiquidGlass",
            (IMP)YTMACEYouTubeGlassImpl, &YTMACEOrigYouTubeGlassImpl);
    BOOL available = YTMACEMethodTypesMatch(NSClassFromString(@"M3CLiquidGlass"),
        @"isLiquidGlassAvailable", YES, "B16") &&
        YTMACEInstallClassHook(@"M3CLiquidGlass", @"isLiquidGlassAvailable",
            (IMP)YTMACEGlassAvailable, &YTMACEOrigGlassAvailable);
    BOOL compute = YTMACEMethodTypesMatch(NSClassFromString(@"M3CLiquidGlass"),
        @"computeIsLiquidGlassAvailable", YES, "B16") &&
        YTMACEInstallClassHook(@"M3CLiquidGlass", @"computeIsLiquidGlassAvailable",
            (IMP)YTMACEGlassCompute, &YTMACEOrigGlassCompute);
    BOOL effect = YTMACEMethodTypesMatch(NSClassFromString(@"YTPivotBarView"), @"liquidGlassEffect", NO, "@16") &&
        YTMACEInstallInstanceHook(@"YTPivotBarView", @"liquidGlassEffect",
            (IMP)YTMACEPivotGlassEffect, &YTMACEOrigPivotGlassEffect);
    BOOL effectStyle = YTMACEMethodTypesMatch(NSClassFromString(@"YTPivotBarView"),
        @"liquidGlassEffectForPageStyle:", NO, "@24") &&
        YTMACEInstallInstanceHook(@"YTPivotBarView", @"liquidGlassEffectForPageStyle:",
            (IMP)YTMACEPivotGlassEffectStyle, &YTMACEOrigPivotGlassEffectStyle);
    BOOL floaty = YTMACEMethodTypesMatch(NSClassFromString(@"YTColdConfig"),
        @"mainAppCoreClientIosEnablePositionedFloatyBars", NO, "B16") &&
        YTMACEInstallInstanceHook(@"YTColdConfig", @"mainAppCoreClientIosEnablePositionedFloatyBars",
            (IMP)YTMACEFloatyBars, &YTMACEOrigFloatyBars);
    BOOL floatyImpl = YTMACEMethodTypesMatch(NSClassFromString(@"YTColdConfigMainAppCoreClientImpl"),
        @"iosEnablePositionedFloatyBars", NO, "B16") &&
        YTMACEInstallInstanceHook(@"YTColdConfigMainAppCoreClientImpl", @"iosEnablePositionedFloatyBars",
            (IMP)YTMACEFloatyBarsImpl, &YTMACEOrigFloatyBarsImpl);
    BOOL floatStyle = YTMACEMethodTypesMatch(NSClassFromString(@"YTColdConfig"),
        @"mainAppCoreClientIosFloatingBarStyle", NO, "q16") &&
        YTMACEInstallInstanceHook(@"YTColdConfig", @"mainAppCoreClientIosFloatingBarStyle",
            (IMP)YTMACEFloatingStyle, &YTMACEOrigFloatingStyle);
    BOOL floatStyleImpl = YTMACEMethodTypesMatch(NSClassFromString(@"YTColdConfigMainAppCoreClientImpl"),
        @"iosFloatingBarStyle", NO, "q16") &&
        YTMACEInstallInstanceHook(@"YTColdConfigMainAppCoreClientImpl", @"iosFloatingBarStyle",
            (IMP)YTMACEFloatingStyleImpl, &YTMACEOrigFloatingStyleImpl);
    BOOL pivotStyle = YTMACEMethodTypesMatch(NSClassFromString(@"YTPivotBarView"), @"setFloatingBarStyle:", NO, "v24") &&
        YTMACEInstallInstanceHook(@"YTPivotBarView", @"setFloatingBarStyle:",
            (IMP)YTMACEPivotSetFloatingStyle, &YTMACEOrigPivotSetFloatingStyle);
    YTMACEDownloadLog(@"glass", @"youtube glass hooks config=%d impl=%d available=%d compute=%d effect=%d style=%d "
                      "floaty=%d/%d floatStyle=%d/%d pivotStyle=%d mode=%ld",
                      config, impl, available, compute, effect, effectStyle, floaty, floatyImpl, floatStyle,
                      floatStyleImpl, pivotStyle, (long)YTMACETabBarGlassMode());
    if (NSClassFromString(@"UIGlassEffect") == Nil) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    BOOL any = YTMACETabBarGlassMode() == 1 || YTMACETabBarGlassMode() == 2;
    for (NSString *key in @[@"YTMACE.Preference.Glass.TopBar",
                            @"YTMACE.Preference.Glass.Menus", @"YTMACE.Preference.Glass.Notices",
                            @"YTMACE.Preference.Glass.Player"]) {
        if ([defaults boolForKey:key]) any = YES;
    }
    if (!any) return;
    id info = (__bridge id)CFBundleGetInfoDictionary(CFBundleGetMainBundle());
    if ([info respondsToSelector:@selector(removeObjectForKey:)]) {
        @try {
            [info removeObjectForKey:YTMACEDesignCompatibilityKey];
        } @catch (__unused NSException *exception) {
        }
    }
    YTMACEStripDesignCompatibility = YES;
    YTMACEInstallInfoHooks();
}

static const void *YTMACEPivotBarSolidAssociation = &YTMACEPivotBarSolidAssociation;
static const void *YTMACEPivotBarGlassAssociation = &YTMACEPivotBarGlassAssociation;
static const void *YTMACEPivotBarPillAssociation = &YTMACEPivotBarPillAssociation;
static const void *YTMACEPivotBarLensAssociation = &YTMACEPivotBarLensAssociation;
static const void *YTMACEPivotBarMagnifyAssociation = &YTMACEPivotBarMagnifyAssociation;
static const void *YTMACEPivotBarHoleAssociation = &YTMACEPivotBarHoleAssociation;
static const void *YTMACEPivotBarPressTimeAssociation = &YTMACEPivotBarPressTimeAssociation;
static const void *YTMACEPivotBarFadedAssociation = &YTMACEPivotBarFadedAssociation;

// The stretch's touch glow takes the shape of the view it's on. On the bar (a plain rectangle,
// wider than the pill on iPad) that showed as a square slab around the pill, so skip it there.
static void (*OriginalFlexShowGlow)(id, SEL, CGPoint);
static void YTMACEFlexShowGlow(id self, SEL _cmd, CGPoint point) {
    UIView *view = [(id<UIInteraction>)self view];
    if ([NSStringFromClass(view.class) isEqualToString:@"YTPivotBarView"]) return;
    OriginalFlexShowGlow(self, _cmd, point);
}
static void YTMACESkipBarFlexGlow(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class flex = NSClassFromString(@"_UIFlexInteraction");
        Method method = flex ? class_getInstanceMethod(flex, NSSelectorFromString(@"showGlowAt:")) : NULL;
        if (method == NULL) return;
        OriginalFlexShowGlow = (void (*)(id, SEL, CGPoint))method_getImplementation(method);
        method_setImplementation(method, (IMP)YTMACEFlexShowGlow);
    });
}

static BOOL YTMACEViewContainsPivotItem(UIView *view) {
    static Class itemClass;
    if (itemClass == Nil) itemClass = NSClassFromString(@"YTPivotBarItemView");
    if (itemClass != Nil && [view isKindOfClass:itemClass]) return YES;
    for (UIView *subview in view.subviews) {
        if (YTMACEViewContainsPivotItem(subview)) return YES;
    }
    return NO;
}

static void YTMACECollectPivotItems(UIView *view, NSMutableArray<UIView *> *items) {
    static Class itemClass;
    if (itemClass == Nil) itemClass = NSClassFromString(@"YTPivotBarItemView");
    if (itemClass != Nil && [view isKindOfClass:itemClass]) {
        [items addObject:view];
        return;
    }
    for (UIView *subview in view.subviews) YTMACECollectPivotItems(subview, items);
}

static NSHashTable<UIView *> *YTMACEPivotFadedViews(UIView *bar) {
    NSHashTable *faded = objc_getAssociatedObject(bar, YTMACEPivotBarFadedAssociation);
    if (faded == nil) {
        faded = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(bar, YTMACEPivotBarFadedAssociation, faded,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return faded;
}

static UIVisualEffect *YTMACEMakeGlassEffect(BOOL interactive) {
    Class effectClass = NSClassFromString(@"UIGlassEffect");
    SEL styleSelector = NSSelectorFromString(@"effectWithStyle:");
    UIVisualEffect *effect = [effectClass respondsToSelector:styleSelector]
        ? ((id (*)(id, SEL, NSInteger))objc_msgSend)(effectClass, styleSelector, interactive ? 1 : 0)
        : [effectClass new];
    SEL interactiveSelector = NSSelectorFromString(@"setInteractive:");
    if (interactive && [effect respondsToSelector:interactiveSelector]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, interactiveSelector, YES);
    }
    return effect;
}


// The bar's own glass: the regular style, so it follows the user's Liquid Glass tint setting, made
// interactive for the squash-and-stretch (YTMACEMakeGlassEffect(YES) would make it clear glass).
static UIVisualEffect *YTMACEMakeBarGlassEffect(void) {
    UIVisualEffect *effect = YTMACEMakeGlassEffect(NO);
    SEL interactiveSelector = NSSelectorFromString(@"setInteractive:");
    if ([effect respondsToSelector:interactiveSelector]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, interactiveSelector, YES);
    }
    return effect;
}

static UIView *YTMACESelectedPivotItem(UIView *bar) {
    NSMutableArray<UIView *> *items = [NSMutableArray array];
    YTMACECollectPivotItems(bar, items);
    for (UIView *item in items) {
        if ([objc_getAssociatedObject(item, YTMACETabSelectedAssociation) boolValue]) return item;
    }
    return nil;
}

static id YTMACEPivotControllerForView(UIView *view);

// The highlighted item, but only if it is the tab YouTube is really showing.
// With a tab hidden (like Shorts opened from a shelf), YouTube can be on that
// tab while the bar still highlights Home. A tap on Home must then switch
// tabs instead of being treated as a tap on the current tab (#231).
static UIView *YTMACECurrentPivotItem(UIView *bar) {
    UIView *selected = YTMACESelectedPivotItem(bar);
    if (selected == nil) return nil;
    id controller = YTMACEPivotControllerForView(bar);
    SEL current = NSSelectorFromString(@"selectedPivotIdentifier");
    if (![controller respondsToSelector:current]) return selected;
    id identifier = ((id (*)(id, SEL))objc_msgSend)(controller, current);
    NSString *itemIdentifier = YTMACEPivotItemIdentifier(selected);
    if (![identifier isKindOfClass:NSString.class] || [identifier length] == 0 || itemIdentifier == nil) return selected;
    if ([identifier caseInsensitiveCompare:itemIdentifier] == NSOrderedSame) return selected;
    YTMACEDebugLog(@"tabbar", @"showing %@ but bar highlights %@", identifier, itemIdentifier);
    return nil;
}

static NSArray<UIView *> *YTMACESortedPivotItems(UIView *bar) {
    NSMutableArray<UIView *> *items = [NSMutableArray array];
    YTMACECollectPivotItems(bar, items);
    NSMutableArray<UIView *> *visible = [NSMutableArray array];
    for (UIView *item in items) {
        if (!item.hidden && CGRectGetWidth(item.bounds) > 0.0) [visible addObject:item];
    }
    [visible sortUsingComparator:^NSComparisonResult(UIView *left, UIView *right) {
        CGFloat a = CGRectGetMinX([left convertRect:left.bounds toView:bar]);
        CGFloat b = CGRectGetMinX([right convertRect:right.bounds toView:bar]);
        return a < b ? NSOrderedAscending : (a > b ? NSOrderedDescending : NSOrderedSame);
    }];
    return visible;
}

// Matches UIKit's own Liquid Glass tab bar (measured on iOS 27): buttons are 94pt wide, one every
// 86pt (so neighbours overlap by 8pt), 4pt in from the pill's ends; the selection lens is exactly one
// button. When that doesn't fit the pill (5 tabs on a phone), the step shrinks and the button stays
// 1.12 steps wide, e.g. 77pt buttons every 68.75pt in a 360pt pill.
static void YTMACETabGeometry(CGRect glass, NSUInteger count, CGFloat *start, CGFloat *step, CGFloat *overlap) {
    const CGFloat room = CGRectGetWidth(glass) - 8.0;
    CGFloat pitch = 86.0, spill = 8.0;
    if (count > 1 && 86.0 * (CGFloat)(count - 1) + 94.0 > room + 0.5) {
        pitch = room / ((CGFloat)count - 1.0 + 1.12);
        spill = pitch * 0.12;
    } else if (count > 0 && 86.0 * (CGFloat)(count - 1) + 94.0 < room - 0.5) {
        // The pill is wider than the tabs need (e.g. iPad): spread them like before.
        pitch = (room - 8.0) / (CGFloat)count;
    }
    if (start) *start = CGRectGetMinX(glass) + 4.0;
    if (step) *step = pitch;
    if (overlap) *overlap = spill;
}

static CGRect YTMACEPillFrameForItem(UIView *bar, UIVisualEffectView *glass, UIView *item) {
    NSArray<UIView *> *sorted = YTMACESortedPivotItems(bar);
    NSUInteger index = [sorted indexOfObject:item];
    CGRect itemFrame = [item convertRect:item.bounds toView:bar];
    CGFloat inset = 4.0;
    CGFloat left = CGRectGetMinX(itemFrame) + 2.0;
    CGFloat right = CGRectGetMaxX(itemFrame) - 2.0;
    if (index != NSNotFound) {
        CGFloat start = 0.0, step = 0.0, overlap = 0.0;
        YTMACETabGeometry(glass.frame, sorted.count, &start, &step, &overlap);
        left = start + step * (CGFloat)index;
        right = left + step + overlap;
    }
    left = MAX(left, CGRectGetMinX(glass.frame) + inset);
    right = MIN(right, CGRectGetMaxX(glass.frame) - inset);
    return CGRectMake(left, CGRectGetMinY(glass.frame) + inset,
                      MAX(right - left, 20.0), CGRectGetHeight(glass.frame) - inset * 2.0);
}

static void YTMACELayoutItemsInGlass(UIView *bar, CGRect glassFrame) {
    NSMutableArray<UIView *> *items = [NSMutableArray array];
    YTMACECollectPivotItems(bar, items);
    NSMutableArray<UIView *> *visible = [NSMutableArray array];
    for (UIView *item in items) {
        if (!item.hidden && CGRectGetWidth(item.bounds) > 0.0) [visible addObject:item];
    }
    if (visible.count == 0) return;
    [visible sortUsingComparator:^NSComparisonResult(UIView *left, UIView *right) {
        CGFloat a = CGRectGetMinX([left convertRect:left.bounds toView:bar]);
        CGFloat b = CGRectGetMinX([right convertRect:right.bounds toView:bar]);
        return a < b ? NSOrderedAscending : (a > b ? NSOrderedDescending : NSOrderedSame);
    }];
    CGFloat start = 0.0, slot = 0.0, overlap = 0.0;
    YTMACETabGeometry(glassFrame, visible.count, &start, &slot, &overlap);
    for (NSUInteger index = 0; index < visible.count; index++) {
        UIView *item = visible[index];
        if (item.superview == nil) continue;
        CGRect current = [item convertRect:item.bounds toView:bar];
        CGRect target = CGRectMake(start + overlap * 0.5 + slot * index,
                                   CGRectGetMidY(glassFrame) - CGRectGetHeight(current) * 0.5,
                                   slot, CGRectGetHeight(current));
        CGRect local = [bar convertRect:target toView:item.superview];
        if (!CGRectEqualToRect(CGRectIntegral(item.frame), CGRectIntegral(local))) {
            item.frame = local;
        }
    }
}

// Icon-only tabs keep their renderer under iconOnlyItemRenderer.
static id YTMACEPivotItemAnyRenderer(UIView *item) {
    id renderer = nil;
    @try {
        renderer = [item valueForKey:@"renderer"];
    } @catch (__unused NSException *exception) {
    }
    if (renderer != nil) return renderer;
    @try {
        renderer = [item valueForKey:@"iconOnlyItemRenderer"];
    } @catch (__unused NSException *exception) {
    }
    return renderer;
}

void YTMACESelectPivotItem(UIView *item) {
    id controller = nil;
    id renderer = nil;
    @try {
        controller = [item valueForKey:@"delegate"];
        renderer = [item valueForKey:@"renderer"];
    } @catch (__unused NSException *exception) {
    }
    NSString *identifier = nil;
    @try {
        identifier = [YTMACEPivotItemAnyRenderer(item) valueForKey:@"pivotIdentifier"];
    } @catch (__unused NSException *exception) {
    }
    SEL tap = NSSelectorFromString(@"didTapItemWithRenderer:");
    if (renderer != nil && [controller respondsToSelector:tap]) {
        ((void (*)(id, SEL, id))objc_msgSend)(controller, tap, renderer);
        return;
    }
    SEL select = NSSelectorFromString(@"selectItemWithPivotIdentifier:");
    if ([identifier isKindOfClass:NSString.class] && identifier.length != 0 &&
        [controller respondsToSelector:select]) {
        ((void (*)(id, SEL, id))objc_msgSend)(controller, select, identifier);
        return;
    }
    SEL buttonSelector = NSSelectorFromString(@"navigationButton");
    UIControl *button = [item respondsToSelector:buttonSelector]
        ? ((id (*)(id, SEL))objc_msgSend)(item, buttonSelector) : nil;
    if ([button isKindOfClass:UIControl.class]) {
        [button sendActionsForControlEvents:UIControlEventTouchUpInside];
    }
}

static UIColor *YTMACEPillColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithWhite:0.0 alpha:0.4]
            : [UIColor colorWithWhite:0.0 alpha:0.08];
    }];
}

static UIView *YTMACEPivotItemsContainer(UIView *bar) {
    for (UIView *subview in bar.subviews) {
        if (YTMACEViewContainsPivotItem(subview)) return subview;
    }
    return nil;
}

static void YTMACELensSetObject(id lens, NSString *name, id value) {
    SEL selector = NSSelectorFromString(name);
    if ([lens respondsToSelector:selector]) {
        ((void (*)(id, SEL, id))objc_msgSend)(lens, selector, value);
    }
}

static void YTMACELensSetInteger(id lens, NSString *name, NSInteger value) {
    SEL selector = NSSelectorFromString(name);
    if ([lens respondsToSelector:selector]) {
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(lens, selector, value);
    }
}

static void YTMACELensSetBool(id lens, NSString *name, BOOL value) {
    SEL selector = NSSelectorFromString(name);
    if ([lens respondsToSelector:selector]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(lens, selector, value);
    }
}

static UIView *YTMACEMakeSystemLens(UIView *bar) {
    Class lensClass = NSClassFromString(@"_UILiquidLensView");
    SEL initSelector = NSSelectorFromString(@"initWithRestingBackground:");
    if (lensClass == Nil || ![lensClass instancesRespondToSelector:initSelector]) return nil;
    Class selectionClass = NSClassFromString(@"_UITabSelectionView");
    BOOL native = selectionClass != Nil && [selectionClass isSubclassOfClass:UIView.class];
    UIView *resting = native ? [selectionClass new] : [UIView new];
    if (!native) resting.backgroundColor = YTMACEPillColor();
    UIView *lens = ((id (*)(id, SEL, id))objc_msgSend)([lensClass alloc], initSelector, resting);
    if (![lens isKindOfClass:UIView.class]) return nil;
    YTMACELensSetObject(lens, @"setLiftedContainerView:", bar);
    YTMACELensSetInteger(lens, @"setLiftedContentMode:", 1);
    YTMACELensSetInteger(lens, @"setStyle:", 1);
    YTMACELensSetBool(lens, @"setWarpsContentBelow:", YES);
    if (!native) {
        @try {
            [lens setValue:YTMACEPillColor() forKey:@"restingBackgroundColor"];
        } @catch (__unused NSException *exception) {
        }
    }
    lens.userInteractionEnabled = YES;
    return lens;
}

static BOOL YTMACEIsSystemLens(UIView *view) {
    Class lensClass = NSClassFromString(@"_UILiquidLensView");
    return lensClass != Nil && [view isKindOfClass:lensClass];
}

static void YTMACETrackLens(UIView *lens, CFTimeInterval seconds);
static void YTMACELowerWhenArrived(UIView *lens, CGPoint target, id token, dispatch_block_t lower);

static void YTMACELensSpring(NSTimeInterval response, CGFloat bounce, CGFloat velocity, dispatch_block_t animations) {
    UIViewAnimationOptions options = UIViewAnimationOptionBeginFromCurrentState |
        UIViewAnimationOptionAllowUserInteraction;
    SEL spring = NSSelectorFromString(@"animateWithSpringDuration:bounce:initialSpringVelocity:delay:options:animations:completion:");
    if ([UIView respondsToSelector:spring]) {
        ((void (*)(id, SEL, NSTimeInterval, CGFloat, CGFloat, NSTimeInterval, UIViewAnimationOptions, id, id))objc_msgSend)(
            UIView.class, spring, response, bounce, velocity, 0.0, options, animations, nil);
    } else {
        [UIView animateWithDuration:response delay:0.0 usingSpringWithDamping:1.0 - bounce
              initialSpringVelocity:velocity options:options animations:animations completion:nil];
    }
}

static const void *YTMACEPivotBarExpandedAssociation = &YTMACEPivotBarExpandedAssociation;

static const void *YTMACEPivotBarMinimizedAssociation = &YTMACEPivotBarMinimizedAssociation;
static const void *YTMACEPivotBarMiniAppliedAssociation = &YTMACEPivotBarMiniAppliedAssociation;
static const void *YTMACEPivotBarMiniMaskAssociation = &YTMACEPivotBarMiniMaskAssociation;
static NSString *const YTMACEMinimizeKey = @"YTMACE.Preference.Tabs.GlassMinimize";
static __weak UIView *YTMACEMinimizeBar;
static BOOL YTMACEMinimizeEnabled;
static CGFloat YTMACEMinimizeProgress;

static BOOL YTMACEBarMinimized(UIView *bar) {
    return bar != nil && [objc_getAssociatedObject(bar, YTMACEPivotBarMinimizedAssociation) boolValue];
}


static NSString *YTMACEPivotItemIdentifier(UIView *item);

// A Short opened from Home or a channel plays without the Shorts tab being
// selected; the bar should still look and behave as it does on that tab.
static __weak UIViewController *YTMACEVisibleReelRoot;

static BOOL YTMACEShortsOnScreen(UIView *bar) {
    UIViewController *reel = YTMACEVisibleReelRoot;
    if (reel.isViewLoaded && reel.view.window != nil && reel.view.window == bar.window) return YES;
    UIView *selected = YTMACESelectedPivotItem(bar);
    return selected != nil && [YTMACEPivotItemIdentifier(selected) isEqualToString:@"FEshorts"];
}

static void YTMACERefreshBarForShorts(void) {
    UIView *bar = YTMACEMinimizeBar;
    [bar setNeedsLayout];
    [bar layoutIfNeeded];
}

static IMP OriginalReelRootWillAppear;
static void YTMACEReelRootWillAppear(UIViewController *receiver, SEL selector, BOOL animated) {
    ((void (*)(id, SEL, BOOL))OriginalReelRootWillAppear)(receiver, selector, animated);
    YTMACEVisibleReelRoot = receiver;
    YTMACERefreshBarForShorts();
}

static NSString *YTMACEClearStuckBarAnimations(UIView *bar);

static UIView *YTMACEFindPivotBar(UIView *root) {
    Class barClass = NSClassFromString(@"YTPivotBarView");
    if (barClass == Nil || root == nil) return nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    for (NSUInteger visited = 0; queue.count != 0 && visited < 4000; visited++) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if ([view isKindOfClass:barClass]) return view;
        [queue addObjectsFromArray:view.subviews];
    }
    return nil;
}

static IMP OriginalReelRootDidDisappear;
static void YTMACEReelRootDidDisappear(UIViewController *receiver, SEL selector, BOOL animated) {
    ((void (*)(id, SEL, BOOL))OriginalReelRootDidDisappear)(receiver, selector, animated);
    if (YTMACEVisibleReelRoot == receiver) YTMACEVisibleReelRoot = nil;
    YTMACERefreshBarForShorts();
    // Swiping straight back out of a Short can leave the bar's switch to the
    // Shorts look running forever: it stays black, or its icons stay white in
    // Light Mode. Once the Short is gone, end whatever is still running.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *bar = YTMACEMinimizeBar;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (bar != nil) break;
            if ([scene isKindOfClass:UIWindowScene.class]) bar = YTMACEFindPivotBar(((UIWindowScene *)scene).keyWindow);
        }
        if (bar == nil || YTMACEShortsOnScreen(bar)) return;
        NSString *cleared = YTMACEClearStuckBarAnimations(bar);
        if (cleared == nil) return;
        [bar setNeedsLayout];
        YTMACEDebugLog(@"tabbar", @"cleared bar animations after leaving a Short (%@)", cleared);
    });
}

static void YTMACEBarSpring(NSTimeInterval response, CGFloat damping, NSTimeInterval delay,
                            dispatch_block_t animations, void (^completion)(BOOL)) {
    UIViewAnimationOptions options = UIViewAnimationOptionBeginFromCurrentState |
        UIViewAnimationOptionAllowUserInteraction;
    SEL spring = NSSelectorFromString(@"animateWithSpringDuration:bounce:initialSpringVelocity:delay:options:animations:completion:");
    if ([UIView respondsToSelector:spring]) {
        ((void (*)(id, SEL, NSTimeInterval, CGFloat, CGFloat, NSTimeInterval, UIViewAnimationOptions, id, id))objc_msgSend)(
            UIView.class, spring, response, 1.0 - damping, 0.0, delay, options, animations, completion);
    } else {
        [UIView animateWithDuration:response * 1.5 delay:delay usingSpringWithDamping:damping
              initialSpringVelocity:0.0 options:options animations:animations completion:completion];
    }
}

static void YTMACESetBarScale(UIView *bar, CGFloat scale, NSTimeInterval response, CGFloat damping) {
    UIView *glass = objc_getAssociatedObject(bar, YTMACEPivotBarGlassAssociation);
    CATransform3D transform = CATransform3DIdentity;
    if (glass != nil && fabs(scale - 1.0) > 0.0001) {
        CGFloat dx = CGRectGetMidX(glass.frame) - CGRectGetMidX(bar.bounds);
        CGFloat dy = CGRectGetMidY(glass.frame) - CGRectGetMidY(bar.bounds);
        transform = CATransform3DTranslate(transform, dx, dy, 0.0);
        transform = CATransform3DScale(transform, scale, scale, 1.0);
        transform = CATransform3DTranslate(transform, -dx, -dy, 0.0);
    }
    CALayer *layer = bar.layer;
    if (CATransform3DEqualToTransform(layer.sublayerTransform, transform)) return;
    CALayer *shown = layer.presentationLayer ?: layer;
    CATransform3D from = shown.sublayerTransform;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.sublayerTransform = transform;
    [CATransaction commit];
    if (response <= 0.0) {
        [layer removeAnimationForKey:@"ytmace.scale"];
        return;
    }
    CASpringAnimation *animation = [CASpringAnimation animationWithKeyPath:@"sublayerTransform"];
    animation.mass = 1.0;
    animation.stiffness = pow(2.0 * M_PI / response, 2.0);
    animation.damping = 4.0 * M_PI * damping / response;
    animation.fromValue = [NSValue valueWithCATransform3D:from];
    animation.toValue = [NSValue valueWithCATransform3D:transform];
    animation.duration = animation.settlingDuration;
    [layer addAnimation:animation forKey:@"ytmace.scale"];
}

static const void *YTMACEPivotBarMiniIconAssociation = &YTMACEPivotBarMiniIconAssociation;
static const void *YTMACEPivotBarMiniIconRectAssociation = &YTMACEPivotBarMiniIconRectAssociation;
static NSTimeInterval YTMACEMiniMaskResponse;
static CGFloat YTMACEMiniMaskDamping;

static void YTMACESpringLayer(CALayer *layer, NSString *key, id from, id to, NSTimeInterval response, CGFloat damping) {
    CASpringAnimation *animation = [CASpringAnimation animationWithKeyPath:key];
    animation.mass = 1.0;
    animation.stiffness = pow(2.0 * M_PI / response, 2.0);
    animation.damping = 4.0 * M_PI * damping / response;
    animation.fromValue = from;
    animation.toValue = to;
    animation.duration = animation.settlingDuration;
    [layer addAnimation:animation forKey:[@"ytmace." stringByAppendingString:key]];
}

static void YTMACEInstallMiniMask(UIView *bar) {
    UIView *container = YTMACEPivotItemsContainer(bar);
    UIView *glass = objc_getAssociatedObject(bar, YTMACEPivotBarGlassAssociation);
    if (container == nil || glass == nil) return;
    CALayer *mask = objc_getAssociatedObject(bar, YTMACEPivotBarMiniMaskAssociation);
    if (mask == nil) {
        mask = [CALayer layer];
        mask.backgroundColor = UIColor.blackColor.CGColor;
        mask.cornerCurve = kCACornerCurveContinuous;
        objc_setAssociatedObject(bar, YTMACEPivotBarMiniMaskAssociation, mask, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (container.layer.mask == mask) return;
    CGRect frame = [bar convertRect:glass.frame toView:container];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [mask removeAllAnimations];
    mask.bounds = CGRectMake(0, 0, CGRectGetWidth(frame), CGRectGetHeight(frame));
    mask.position = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    mask.cornerRadius = CGRectGetHeight(frame) * 0.5;
    container.layer.mask = mask;
    [CATransaction commit];
}

static void YTMACEUpdateMiniMask(UIView *bar, CGRect glassFrame) {
    CALayer *mask = objc_getAssociatedObject(bar, YTMACEPivotBarMiniMaskAssociation);
    UIView *container = YTMACEPivotItemsContainer(bar);
    if (mask == nil || container == nil || container.layer.mask != mask) return;
    CGRect frame = [bar convertRect:glassFrame toView:container];
    CGRect bounds = CGRectMake(0, 0, CGRectGetWidth(frame), CGRectGetHeight(frame));
    CGPoint position = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    CGFloat radius = CGRectGetHeight(frame) * 0.5;
    if (CGRectEqualToRect(mask.bounds, bounds) && CGPointEqualToPoint(mask.position, position)) return;
    CALayer *shown = mask.presentationLayer ?: mask;
    CGRect fromBounds = shown.bounds;
    CGPoint fromPosition = shown.position;
    CGFloat fromRadius = shown.cornerRadius;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    mask.bounds = bounds;
    mask.position = position;
    mask.cornerRadius = radius;
    [CATransaction commit];
    if (YTMACEMiniMaskResponse <= 0.0) return;
    YTMACESpringLayer(mask, @"bounds", [NSValue valueWithCGRect:fromBounds], [NSValue valueWithCGRect:bounds],
                      YTMACEMiniMaskResponse, YTMACEMiniMaskDamping);
    YTMACESpringLayer(mask, @"position", [NSValue valueWithCGPoint:fromPosition], [NSValue valueWithCGPoint:position],
                      YTMACEMiniMaskResponse, YTMACEMiniMaskDamping);
    YTMACESpringLayer(mask, @"cornerRadius", @(fromRadius), @(radius), YTMACEMiniMaskResponse, YTMACEMiniMaskDamping);
}

static void YTMACERemoveMiniMask(UIView *bar) {
    CALayer *mask = objc_getAssociatedObject(bar, YTMACEPivotBarMiniMaskAssociation);
    UIView *container = YTMACEPivotItemsContainer(bar);
    if (mask != nil && container.layer.mask == mask) container.layer.mask = nil;
}

static UIImage *YTMACERenderItemIcon(UIView *item, CGRect *iconRect) {
    CGSize size = item.bounds.size;
    CGFloat scale = item.window.screen.scale ?: 3.0;
    size_t width = (size_t)ceil(size.width * scale);
    size_t height = (size_t)ceil(size.height * scale);
    if (width == 0 || height == 0) return nil;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, width * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (context == NULL) return nil;
    CGContextTranslateCTM(context, 0.0, (CGFloat)height);
    CGContextScaleCTM(context, scale, -scale);
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    YTMACECollectLabels(item, labels);
    NSMutableArray<NSNumber *> *opacity = [NSMutableArray array];
    for (UILabel *label in labels) {
        [opacity addObject:@(label.layer.opacity)];
        label.layer.opacity = 0.0;
    }
    CGFloat alpha = item.alpha;
    item.layer.opacity = 1.0;
    [item.layer renderInContext:context];
    item.layer.opacity = (float)alpha;
    for (NSUInteger index = 0; index < labels.count; index++) {
        labels[index].layer.opacity = opacity[index].floatValue;
    }
    uint8_t *pixels = (uint8_t *)CGBitmapContextGetData(context);
    size_t minX = width, minY = height, maxX = 0, maxY = 0;
    for (size_t y = 0; y < height; y++) {
        for (size_t x = 0; x < width; x++) {
            if (pixels[(y * width + x) * 4 + 3] < 24) continue;
            minX = MIN(minX, x); maxX = MAX(maxX, x);
            minY = MIN(minY, y); maxY = MAX(maxY, y);
        }
    }
    CGImageRef full = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    if (full == NULL || maxX < minX || maxY < minY) {
        if (full != NULL) CGImageRelease(full);
        return nil;
    }
    CGRect pixelsRect = CGRectMake(minX, minY, maxX - minX + 1, maxY - minY + 1);
    CGImageRef cropped = CGImageCreateWithImageInRect(full, pixelsRect);
    CGImageRelease(full);
    if (cropped == NULL) return nil;
    UIImage *image = [UIImage imageWithCGImage:cropped scale:scale orientation:UIImageOrientationUp];
    CGImageRelease(cropped);
    if (iconRect != NULL) {
        *iconRect = CGRectMake(pixelsRect.origin.x / scale, pixelsRect.origin.y / scale,
                               pixelsRect.size.width / scale, pixelsRect.size.height / scale);
    }
    return image;
}

static UIImageView *YTMACEMiniIcon(UIView *bar) {
    UIImageView *icon = objc_getAssociatedObject(bar, YTMACEPivotBarMiniIconAssociation);
    if (icon == nil) {
        icon = [UIImageView new];
        icon.userInteractionEnabled = NO;
        icon.hidden = YES;
        objc_setAssociatedObject(bar, YTMACEPivotBarMiniIconAssociation, icon, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return icon;
}

static CGPoint YTMACEMiniIconHome(UIView *bar, UIView *glass, UIView *selected) {
    NSValue *stored = objc_getAssociatedObject(bar, YTMACEPivotBarMiniIconRectAssociation);
    CGRect rect = stored != nil ? stored.CGRectValue : selected.bounds;
    CGRect inBar = [selected convertRect:rect toView:bar];
    return CGPointMake(CGRectGetMidX(inBar) - CGRectGetMinX(glass.frame),
                       CGRectGetMidY(inBar) - CGRectGetMinY(glass.frame));
}

static void YTMACEApplyMiniAlpha(UIView *bar, BOOL minimized) {
    BOOL applied = [objc_getAssociatedObject(bar, YTMACEPivotBarMiniAppliedAssociation) boolValue];
    if (applied == minimized) return;
    objc_setAssociatedObject(bar, YTMACEPivotBarMiniAppliedAssociation, minimized ? @YES : nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *selected = YTMACESelectedPivotItem(bar);
    UIView *pill = objc_getAssociatedObject(bar, YTMACEPivotBarPillAssociation);
    pill.alpha = minimized ? 0.0 : 1.0;
    for (UIView *item in YTMACESortedPivotItems(bar)) {
        if (item != selected) item.alpha = minimized ? 0.0 : 1.0;
    }
}

static void YTMACERestoreMiniIcon(UIView *bar) {
    UIImageView *icon = objc_getAssociatedObject(bar, YTMACEPivotBarMiniIconAssociation);
    if (icon != nil) icon.hidden = YES;
    for (UIView *item in YTMACESortedPivotItems(bar)) item.alpha = 1.0;
}

static void YTMACESetBarMinimized(UIView *bar, BOOL minimized) {
    if (bar == nil || YTMACEBarMinimized(bar) == minimized) return;
    UIView *selected = YTMACESelectedPivotItem(bar);
    UIView *glass = objc_getAssociatedObject(bar, YTMACEPivotBarGlassAssociation);
    if (minimized && (selected == nil || glass == nil || YTMACEShortsOnScreen(bar))) return;
    if (minimized) {
        CGRect rect = CGRectZero;
        UIImage *image = YTMACERenderItemIcon(selected, &rect);
        if (image == nil) return;
        objc_setAssociatedObject(bar, YTMACEPivotBarMiniIconRectAssociation, [NSValue valueWithCGRect:rect],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIImageView *icon = YTMACEMiniIcon(bar);
        UIView *host = ((UIVisualEffectView *)glass).contentView;
        if (icon.superview != host) [host addSubview:icon];
        [host bringSubviewToFront:icon];
        [UIView performWithoutAnimation:^{
            icon.image = image;
            icon.bounds = CGRectMake(0, 0, CGRectGetWidth(rect), CGRectGetHeight(rect));
            icon.center = YTMACEMiniIconHome(bar, glass, selected);
            icon.alpha = 1.0;
            icon.hidden = NO;
            selected.alpha = 0.0;
        }];
    }
    objc_setAssociatedObject(bar, YTMACEPivotBarMinimizedAssociation, minimized ? @YES : nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMACEMinimizeProgress = minimized ? 1.0 : 0.0;
    YTMACESetBarScale(bar, 1.0, 0.3, 0.8);
    YTMACEInstallMiniMask(bar);
    __weak UIView *weakBar = bar;
    NSTimeInterval response = minimized ? 0.36 : 0.3;
    YTMACEMiniMaskResponse = response;
    YTMACEMiniMaskDamping = 0.72;
    YTMACEBarSpring(response, 0.72, 0.0, ^{
        [bar setNeedsLayout];
        [bar layoutIfNeeded];
    }, ^(__unused BOOL finished) {
        UIView *strongBar = weakBar;
        if (strongBar != nil && !YTMACEBarMinimized(strongBar)) YTMACERestoreMiniIcon(strongBar);
    });
    YTMACEMiniMaskResponse = 0.0;
    UIImageView *miniIcon = objc_getAssociatedObject(bar, YTMACEPivotBarMiniIconAssociation);
    YTMACEBarSpring(minimized ? 0.42 : 0.36, minimized ? 0.76 : 0.72, 0.05, ^{
        YTMACEApplyMiniAlpha(bar, minimized);
        if (!minimized) {
            selected.alpha = 1.0;
            miniIcon.alpha = 0.0;
        }
    }, ^(__unused BOOL finished) {
        UIView *strongBar = weakBar;
        if (strongBar != nil && !YTMACEBarMinimized(strongBar)) YTMACERemoveMiniMask(strongBar);
    });
}

static void YTMACESetBarExpanded(UIView *bar, BOOL expanded) {
    if (bar == nil || [objc_getAssociatedObject(bar, YTMACEPivotBarExpandedAssociation) boolValue] == expanded) return;
    objc_setAssociatedObject(bar, YTMACEPivotBarExpandedAssociation, expanded ? @YES : nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *lens = objc_getAssociatedObject(bar, YTMACEPivotBarPillAssociation);
    if (lens != nil) YTMACETrackLens(lens, 0.7);
    YTMACELensSpring(0.4, expanded ? 0.5 : 0.25, 0.0, ^{
        [bar setNeedsLayout];
        [bar layoutIfNeeded];
    });
}

static void YTMACESetSystemLensLifted(UIView *lens, BOOL lifted, BOOL animated,
                                      dispatch_block_t animations, dispatch_block_t done) {
    YTMACETrackLens(lens, 0.8);
    SEL selector = NSSelectorFromString(@"setLifted:animated:alongsideAnimations:completion:");
    if (![lens respondsToSelector:selector]) {
        [UIView animateWithDuration:0.3 animations:animations completion:^(__unused BOOL finished) {
            if (done != nil) done();
        }];
        return;
    }
    void (^completion)(BOOL) = ^(__unused BOOL finished) {
        if (done != nil) done();
    };
    ((void (*)(id, SEL, BOOL, BOOL, id, id))objc_msgSend)(lens, selector, lifted, animated,
        animations, completion);
}

static NSArray<UIView *> *YTMACESortedPivotItems(UIView *bar);

// The tab under a lens frame given in the lens's superview (the one it's leaving on a switch).
static UIView *YTMACEPivotItemNearPillFrame(UIView *bar, UIView *pill, CGRect frame) {
    UIView *host = pill.superview ?: bar;
    CGFloat x = CGRectGetMidX([host convertRect:frame toView:bar]);
    UIView *best = nil;
    CGFloat bestDistance = CGFLOAT_MAX;
    for (UIView *item in YTMACESortedPivotItems(bar)) {
        CGFloat distance = fabs(CGRectGetMidX([item.superview convertRect:item.frame toView:bar]) - x);
        if (distance < bestDistance) {
            bestDistance = distance;
            best = item;
        }
    }
    return best;
}

// Lowers the lens to size and center, then runs done. animated: UIKit's own lowering (the lens
// melting back into the resting pill). Otherwise a quick shrink, then lowered without animation.
static void YTMACELowerLens(UIView *lens, CGSize size, CGPoint center, id token, BOOL animated,
                            dispatch_block_t extra, dispatch_block_t done) {
    dispatch_block_t place = ^{
        lens.bounds = CGRectMake(0, 0, size.width, size.height);
        lens.center = center;
        if (extra != nil) extra();
    };
    if (animated) {
        YTMACESetSystemLensLifted(lens, NO, YES, place, done);
        return;
    }
    YTMACELensSpring(0.25, 0.0, 0.0, place);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (objc_getAssociatedObject(lens, YTMACEPivotBarFadedAssociation) != token) return;
        YTMACESetSystemLensLifted(lens, NO, NO, place, done);
    });
}

static void YTMACEUpdateGlassPill(UIView *bar, UIVisualEffectView *glass) {
    UIView *pill = objc_getAssociatedObject(bar, YTMACEPivotBarPillAssociation);
    if (pill == nil) {
        pill = YTMACEMakeSystemLens(bar);
        if (pill == nil) {
            pill = [UIView new];
            pill.userInteractionEnabled = NO;
            pill.layer.cornerCurve = kCACornerCurveContinuous;
            pill.backgroundColor = YTMACEPillColor();
        }
        objc_setAssociatedObject(bar, YTMACEPivotBarPillAssociation, pill,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    BOOL dragging = objc_getAssociatedObject(pill, YTMACEPivotBarFadedAssociation) != nil;
    if (dragging) return;
    if (YTMACEIsSystemLens(pill)) {
        UIView *host = glass.contentView;
        if (pill.superview != host) {
            [pill removeFromSuperview];
            host.clipsToBounds = NO;
            [host addSubview:pill];
            YTMACELensSetObject(pill, @"setLiftedContainerView:", host);
            for (UIView *subview in bar.subviews.copy) {
                if ([NSStringFromClass(subview.class) containsString:@"DestOutView"]) [subview removeFromSuperview];
            }
        }
    } else if (pill.superview != bar) {
        [pill removeFromSuperview];
        [bar insertSubview:pill aboveSubview:glass];
    } else {
        [bar insertSubview:pill aboveSubview:glass];
    }
    UIView *selected = YTMACESelectedPivotItem(bar);
    if (selected == nil) {
        pill.hidden = YES;
        return;
    }
    CGRect target = YTMACEPillFrameForItem(bar, glass, selected);
    BOOL systemLens = YTMACEIsSystemLens(pill);
    if (systemLens) target = [bar convertRect:target toView:pill.superview];
    CGRect current = pill.frame;
    if (systemLens) {
        current = CGRectMake(pill.center.x - CGRectGetWidth(pill.bounds) * 0.5,
                             pill.center.y - CGRectGetHeight(pill.bounds) * 0.5,
                             CGRectGetWidth(pill.bounds), CGRectGetHeight(pill.bounds));
    }
    BOOL moved = fabs(CGRectGetMidX(current) - CGRectGetMidX(target)) > 1.0 ||
        fabs(CGRectGetMidY(current) - CGRectGetMidY(target)) > 1.0 ||
        fabs(CGRectGetWidth(current) - CGRectGetWidth(target)) > 1.0 ||
        fabs(CGRectGetHeight(current) - CGRectGetHeight(target)) > 1.0;
    BOOL animate = !pill.hidden && !CGRectIsEmpty(current) && moved;
    pill.hidden = NO;
    if (!systemLens) pill.layer.cornerRadius = CGRectGetHeight(target) * 0.5;
    if (systemLens && !moved) return;
    if (systemLens && (!animate || fabs(CGRectGetMidX(current) - CGRectGetMidX(target)) < 12.0)) {
        [UIView performWithoutAnimation:^{
            pill.bounds = CGRectMake(0, 0, CGRectGetWidth(target), CGRectGetHeight(target));
            pill.center = CGPointMake(CGRectGetMidX(target), CGRectGetMidY(target));
        }];
    } else if (animate && systemLens) {
        id token = [NSObject new];
        objc_setAssociatedObject(pill, YTMACEPivotBarFadedAssociation, token,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CGPoint center = CGPointMake(CGRectGetMidX(target), CGRectGetMidY(target));
        CGRect lifted = CGRectMake(0, 0, CGRectGetWidth(target) + 16.0, CGRectGetHeight(target) + 16.0);
        __weak UIView *weakPill = pill;
        __weak UIView *weakBar = bar;
        __weak UIVisualEffectView *weakGlass = glass;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *settled = weakPill;
            if (settled != nil && objc_getAssociatedObject(settled, YTMACEPivotBarFadedAssociation) == token) {
                objc_setAssociatedObject(settled, YTMACEPivotBarFadedAssociation, nil,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                UIView *strongBar = weakBar;
                UIVisualEffectView *strongGlass = weakGlass;
                if (strongBar != nil && strongGlass != nil) YTMACEUpdateGlassPill(strongBar, strongGlass);
            }
        });
        CGPoint start = pill.center;
        UIView *previousItem = YTMACEPivotItemNearPillFrame(bar, pill, current);
        BOOL shortsSwitch = [YTMACEPivotItemIdentifier(selected) isEqualToString:@"FEshorts"] ||
            [YTMACEPivotItemIdentifier(previousItem) isEqualToString:@"FEshorts"];
        YTMACESetSystemLensLifted(pill, YES, YES, ^{
            pill.bounds = lifted;
            pill.center = start;
        }, nil);
        YTMACELensSpring(0.4, 0.15, 0.0, ^{ pill.center = center; });
        YTMACELowerWhenArrived(pill, center, token, ^{
            UIView *strongPill = weakPill;
            if (strongPill == nil ||
                objc_getAssociatedObject(strongPill, YTMACEPivotBarFadedAssociation) != token) return;
            // Switching into or out of Shorts turns the bar dark or light and recolors the tabs;
            // the raised lens shows its own image of them until it lowers, so lower quickly there.
            UIView *strongBar0 = weakBar;
            BOOL themeFlip = shortsSwitch || (strongBar0 != nil && YTMACEShortsOnScreen(strongBar0));
            YTMACELowerLens(strongPill, target.size, center, token, !themeFlip, nil, ^{
                UIView *lens = weakPill;
                if (lens != nil && objc_getAssociatedObject(lens, YTMACEPivotBarFadedAssociation) == token) {
                    objc_setAssociatedObject(lens, YTMACEPivotBarFadedAssociation, nil,
                                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    UIView *strongBar = weakBar;
                    UIVisualEffectView *strongGlass = weakGlass;
                    if (strongBar != nil && strongGlass != nil) YTMACEUpdateGlassPill(strongBar, strongGlass);
                }
            });
        });
    } else if (animate) {
        [UIView animateWithDuration:0.35 delay:0.0 usingSpringWithDamping:0.8
              initialSpringVelocity:0.3 options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{ pill.frame = target; } completion:nil];
    } else {
        pill.frame = target;
    }
}

@interface YTMACEGlassSlideHandler : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, assign) BOOL dragging;
@property (nonatomic, assign) BOOL lifted;
@property (nonatomic, assign) CGPoint startPoint;
@property (nonatomic, assign) CGFloat restingWidth;
@property (nonatomic, assign) CFTimeInterval pressStart;
@property (nonatomic, assign) CFTimeInterval lastMove;
@property (nonatomic, assign) CGFloat lastX;
@property (nonatomic, assign) CGFloat velocityX;
@property (nonatomic, assign) CGFloat anchorX;
@property (nonatomic, weak) UIView *touchedItem;
@property (nonatomic, weak) UIControl *heldButton;
// While dragging: the tab that was selected when the drag began, and the one drawn selected now.
@property (nonatomic, weak) UIView *dragHomeItem;
@property (nonatomic, weak) UIView *dragShownItem;
@property (nonatomic, assign) NSUInteger pressID;
+ (instancetype)sharedHandler;
- (void)handlePress:(UILongPressGestureRecognizer *)gesture;
- (void)attachMagnifierToLens:(UIView *)lens bar:(UIView *)bar;
@end

static NSString *YTMACEPivotItemIdentifier(UIView *item) {
    id renderer = YTMACEPivotItemAnyRenderer(item);
    id identifier = nil;
    @try {
        identifier = [renderer valueForKey:@"pivotIdentifier"];
    } @catch (__unused NSException *exception) {
    }
    return [identifier isKindOfClass:NSString.class] && [identifier length] != 0 ? identifier : nil;
}

static UIImageView *YTMACEFindPhotoView(UIView *view) {
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:UIImageView.class] && !subview.hidden) {
            UIImage *image = ((UIImageView *)subview).image;
            if (image != nil && image.renderingMode != UIImageRenderingModeAlwaysTemplate &&
                CGRectGetWidth(subview.bounds) >= 12.0) {
                return (UIImageView *)subview;
            }
        }
        UIImageView *found = YTMACEFindPhotoView(subview);
        if (found != nil) return found;
    }
    return nil;
}

static UIImageView *YTMACEAvatarView(UIView *bar) {
    for (UIView *item in YTMACESortedPivotItems(bar)) {
        id renderer = nil;
        @try {
            renderer = [item valueForKey:@"renderer"];
        } @catch (__unused NSException *exception) {
        }
        id identifier = nil;
        @try {
            identifier = [renderer valueForKey:@"pivotIdentifier"];
        } @catch (__unused NSException *exception) {
        }
        if ([identifier isEqual:@"FElibrary"]) return YTMACEFindPhotoView(item);
    }
    return nil;
}

static const void *YTMACEStencilSlicesAssociation = &YTMACEStencilSlicesAssociation;

static UIView *YTMACEItemContaining(UIView *view, UIView *bar) {
    for (UIView *item in YTMACESortedPivotItems(bar)) {
        if ([view isDescendantOfView:item]) return item;
    }
    return nil;
}

static void YTMACESyncStencilSlices(UIView *copy) {
    NSMapTable<UIView *, UIView *> *slices = objc_getAssociatedObject(copy, YTMACEStencilSlicesAssociation);
    if (slices.count == 0) return;
    [UIView performWithoutAnimation:^{
        for (UIView *item in slices) {
            UIView *slice = [slices objectForKey:item];
            if (item.superview == nil) continue;
            CALayer *shown = item.layer.presentationLayer ?: item.layer;
            CGRect frame = [item.superview convertRect:shown.frame toView:copy];
            slice.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
        }
    }];
}

static void YTMACESyncLensMask(UIView *lens) {
    UIView *copy = objc_getAssociatedObject(lens, YTMACEPivotBarMagnifyAssociation);
    if (copy == nil || lens.superview == nil) return;
    YTMACESyncStencilSlices(copy);
    UIView *mask = copy.maskView;
    if (mask == nil) {
        mask = [UIView new];
        mask.backgroundColor = UIColor.blackColor;
        mask.layer.cornerCurve = kCACornerCurveContinuous;
        copy.maskView = mask;
    }
    CALayer *shown = lens.layer.presentationLayer ?: lens.layer;
    CGRect lensFrame = shown.frame;
    CGRect frame = [lens.superview convertRect:lensFrame toView:copy];
    mask.frame = frame;
    mask.layer.cornerRadius = CGRectGetHeight(frame) * 0.5;
    UIView *items = objc_getAssociatedObject(lens, YTMACEPivotBarHoleAssociation);
    if (items == nil) return;
    CAShapeLayer *hole = [items.layer.mask isKindOfClass:CAShapeLayer.class] ? (CAShapeLayer *)items.layer.mask : nil;
    if (hole == nil) {
        hole = [CAShapeLayer layer];
        hole.fillRule = kCAFillRuleEvenOdd;
        items.layer.mask = hole;
    }
    CGRect lensRect = CGRectInset([lens.superview convertRect:lensFrame toView:items], 4.0, 4.0);
    UIBezierPath *path = [UIBezierPath bezierPathWithRect:CGRectInset(items.bounds, -200.0, -200.0)];
    [path appendPath:[UIBezierPath bezierPathWithRoundedRect:lensRect cornerRadius:CGRectGetHeight(lensRect) * 0.5]];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    hole.frame = items.bounds;
    hole.path = path.CGPath;
    [CATransaction commit];
}

@interface YTMACELensTracker : NSObject
@property(nonatomic, weak) UIView *lens;
@property(nonatomic, strong) CADisplayLink *link;
@property(nonatomic, assign) CFTimeInterval until;
@property(nonatomic, copy) dispatch_block_t pendingLower;
@property(nonatomic, assign) CGPoint lowerTarget;
@property(nonatomic, weak) id lowerToken;
@end

@implementation YTMACELensTracker

- (void)tick {
    UIView *lens = self.lens;
    if (lens == nil || CACurrentMediaTime() > self.until) {
        [self.link invalidate];
        self.link = nil;
        if (lens != nil) YTMACESyncLensMask(lens);
        return;
    }
    YTMACESyncLensMask(lens);
    [self checkArrival];
}

- (void)checkArrival {
    UIView *lens = self.lens;
    if (lens == nil || self.pendingLower == nil) return;
    CGPoint shown = (lens.layer.presentationLayer ?: lens.layer).position;
    if (fabs(shown.x - self.lowerTarget.x) >= 8.0) return;
    dispatch_block_t lower = self.pendingLower;
    self.pendingLower = nil;
    if (objc_getAssociatedObject(lens, YTMACEPivotBarFadedAssociation) == self.lowerToken) lower();
}

@end

static const void *YTMACELensTrackerAssociation = &YTMACELensTrackerAssociation;

static void YTMACETrackLens(UIView *lens, CFTimeInterval seconds) {
    if (lens == nil) return;
    YTMACELensTracker *tracker = objc_getAssociatedObject(lens, YTMACELensTrackerAssociation);
    if (tracker == nil) {
        tracker = [YTMACELensTracker new];
        tracker.lens = lens;
        objc_setAssociatedObject(lens, YTMACELensTrackerAssociation, tracker, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    tracker.until = MAX(tracker.until, CACurrentMediaTime() + seconds);
    if (tracker.link == nil) {
        tracker.link = [CADisplayLink displayLinkWithTarget:tracker selector:@selector(tick)];
        [tracker.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
}

static void YTMACELowerWhenArrived(UIView *lens, CGPoint target, id token, dispatch_block_t lower) {
    if (lens == nil) return;
    YTMACETrackLens(lens, 1.0);
    YTMACELensTracker *tracker = objc_getAssociatedObject(lens, YTMACELensTrackerAssociation);
    tracker.pendingLower = lower;
    tracker.lowerTarget = target;
    tracker.lowerToken = token;
    __weak YTMACELensTracker *weakTracker = tracker;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        YTMACELensTracker *strongTracker = weakTracker;
        if (strongTracker.pendingLower == nil || strongTracker.pendingLower != lower) return;
        strongTracker.pendingLower = nil;
        UIView *strongLens = strongTracker.lens;
        if (strongLens != nil && objc_getAssociatedObject(strongLens, YTMACEPivotBarFadedAssociation) == token) lower();
    });
}

static void YTMACEClearLensHole(UIView *lens) {
    UIView *items = objc_getAssociatedObject(lens, YTMACEPivotBarHoleAssociation);
    items.layer.mask = nil;
    objc_setAssociatedObject(lens, YTMACEPivotBarHoleAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static UIView *YTMACEScrubTarget(UIView *bar, CGPoint point, UIEvent *event);
static UIView *YTMACEInlinePlayerBar(UIView *bar);

// Draws a tab as selected or not without selecting it: YouTube's own setter only, so our
// selection tracking, Duo and layout hooks don't see it. Like UIKit's bar, a drag shows the tab
// under the lens as selected (filled icon, avatar ring) and every other tab, the real one included,
// as not selected.
static void YTMACEShowPivotItemSelected(UIView *item, BOOL selected) {
    if (item == nil || OriginalPivotItemSetSelected == NULL) return;
    ((void (*)(id, SEL, BOOL))OriginalPivotItemSetSelected)(item, NSSelectorFromString(@"setSelected:"), selected);
    objc_setAssociatedObject(item, YTMACETabDragOutAssociation, selected ? nil : @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMACEApplyPivotItemPresentation(item);
}

@implementation YTMACEGlassSlideHandler

+ (instancetype)sharedHandler {
    static YTMACEGlassSlideHandler *handler;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ handler = [YTMACEGlassSlideHandler new]; });
    return handler;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    UIView *bar = gesture.view;
    UIView *glass = objc_getAssociatedObject(bar, YTMACEPivotBarGlassAssociation);
    if (glass == nil) return NO;
    if (YTMACEBarMinimized(bar)) {
        YTMACESetBarMinimized(bar, NO);
        return NO;
    }
    CGPoint point = [gesture locationInView:bar];
    if (!CGRectContainsPoint(glass.frame, point)) return NO;
    UIView *scrub = YTMACEScrubTarget(bar, point, nil);
    if (scrub != nil && scrub != YTMACEInlinePlayerBar(bar)) return NO;
    UIView *touched = [self pivotItemNearX:point.x inView:bar bar:bar];
    if (touched != nil && YTMACEPivotItemIdentifier(touched) == nil) return NO;
    gesture.cancelsTouchesInView = touched == nil || touched != YTMACECurrentPivotItem(bar);
    return YES;
}



- (UIVisualEffectView *)lensForBar:(UIView *)bar {
    UIVisualEffectView *lens = objc_getAssociatedObject(bar, YTMACEPivotBarLensAssociation);
    if (lens == nil) {
        lens = [[UIVisualEffectView alloc] initWithEffect:YTMACEMakeGlassEffect(YES)];
        lens.userInteractionEnabled = NO;
        lens.layer.cornerCurve = kCACornerCurveContinuous;
        lens.clipsToBounds = YES;
        objc_setAssociatedObject(bar, YTMACEPivotBarLensAssociation, lens,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (lens.superview != bar) [bar addSubview:lens];
    [bar bringSubviewToFront:lens];
    return lens;
}

- (UIView *)pivotItemNearX:(CGFloat)x inView:(UIView *)view bar:(UIView *)bar {
    NSArray<UIView *> *sorted = YTMACESortedPivotItems(bar);
    UIView *glass = objc_getAssociatedObject(bar, YTMACEPivotBarGlassAssociation);
    if (sorted.count == 0 || glass == nil) return nil;
    CGFloat barX = [view convertPoint:CGPointMake(x, 0.0) toView:bar].x;
    CGFloat start = 0.0, slot = 0.0, overlap = 0.0;
    YTMACETabGeometry(glass.frame, sorted.count, &start, &slot, &overlap);
    NSInteger index = slot > 0.0 ? (NSInteger)floor((barX - start - overlap * 0.5) / slot) : 0;
    index = MAX(0, MIN((NSInteger)sorted.count - 1, index));
    return sorted[(NSUInteger)index];
}

- (UIControl *)buttonForItem:(UIView *)item {
    SEL buttonSelector = NSSelectorFromString(@"navigationButton");
    if (![item respondsToSelector:buttonSelector]) return nil;
    UIControl *button = ((id (*)(id, SEL))objc_msgSend)(item, buttonSelector);
    return [button isKindOfClass:UIControl.class] ? button : nil;
}

- (UIView *)stencilForItems:(UIView *)items {
    CGSize size = items.bounds.size;
    CGFloat scale = items.window.screen.scale ?: 3.0;
    size_t width = (size_t)ceil(size.width * scale);
    size_t height = (size_t)ceil(size.height * scale);
    if (width == 0 || height == 0) return nil;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, width * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (context == NULL) return nil;
    CGContextTranslateCTM(context, 0.0, (CGFloat)height);
    CGContextScaleCTM(context, scale, -scale);
    NSMutableArray<UIView *> *flipped = [NSMutableArray array];
    SEL setSelected = NSSelectorFromString(@"setSelected:");
    YTMACEStencilRendering = YES;
    UIView *bar = items.superview;
    UIImageView *avatar = YTMACEAvatarView(bar);
    BOOL avatarHidden = avatar.hidden;
    avatar.hidden = YES;
    NSMutableArray<UIView *> *draggedOut = [NSMutableArray array];
    for (UIView *item in YTMACESortedPivotItems(bar)) {
        if ([objc_getAssociatedObject(item, YTMACETabDragOutAssociation) boolValue]) {
            objc_setAssociatedObject(item, YTMACETabDragOutAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [draggedOut addObject:item];
        }
    }
    // Tabs a drag drew unselected are still selected underneath: fill them through YouTube's own
    // setter, which leaves our record of the real selection alone.
    NSMutableArray<UIView *> *redrawn = [NSMutableArray array];
    for (UIView *item in draggedOut) {
        if (OriginalPivotItemSetSelected == NULL || ![item respondsToSelector:setSelected]) continue;
        ((void (*)(id, SEL, BOOL))OriginalPivotItemSetSelected)(item, setSelected, YES);
        YTMACEApplyPivotItemPresentation(item);
        [item layoutIfNeeded];
        [redrawn addObject:item];
    }
    for (UIView *item in YTMACESortedPivotItems(bar)) {
        if ([redrawn containsObject:item]) continue;
        if (YTMACEPivotItemSelected(item) || ![item respondsToSelector:setSelected]) continue;
        ((void (*)(id, SEL, BOOL))objc_msgSend)(item, setSelected, YES);
        [item layoutIfNeeded];
        [flipped addObject:item];
    }
    CALayer *hole = items.layer.mask;
    items.layer.mask = nil;
    [items.layer renderInContext:context];
    items.layer.mask = hole;
    for (UIView *item in flipped) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(item, setSelected, NO);
        [item layoutIfNeeded];
    }
    for (UIView *item in draggedOut) {
        objc_setAssociatedObject(item, YTMACETabDragOutAssociation, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    for (UIView *item in redrawn) {
        ((void (*)(id, SEL, BOOL))OriginalPivotItemSetSelected)(item, setSelected, NO);
        YTMACEApplyPivotItemPresentation(item);
        [item layoutIfNeeded];
    }
    avatar.hidden = avatarHidden;
    YTMACEStencilRendering = NO;
    uint8_t *pixels = (uint8_t *)CGBitmapContextGetData(context);
    double total = 0.0;
    double weight = 0.0;
    for (size_t index = 0; index < width * height; index++) {
        uint8_t *pixel = pixels + index * 4;
        if (pixel[3] < 128) continue;
        uint8_t peak = MAX(pixel[0], MAX(pixel[1], pixel[2]));
        total += (double)peak / (double)pixel[3];
        weight += 1.0;
    }
    BOOL brightIcons = weight == 0.0 || total / weight > 0.5;
    BOOL keepColor = YTMACETintMode != 0;
    for (size_t index = 0; !keepColor && index < width * height; index++) {
        uint8_t *pixel = pixels + index * 4;
        uint8_t alpha = pixel[3];
        uint8_t level = 0;
        if (alpha > 0) {
            CGFloat color = (CGFloat)MAX(pixel[0], MAX(pixel[1], pixel[2])) / (CGFloat)alpha;
            CGFloat contrast = brightIcons ? color : 1.0 - color;
            CGFloat ratio = MAX(0.0, MIN(1.0, (contrast - 0.5) / 0.35));
            level = (uint8_t)(ratio * (CGFloat)alpha);
        }
        pixel[0] = level;
        pixel[1] = level;
        pixel[2] = level;
        pixel[3] = level;
    }
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    if (image == NULL) return nil;
    UIView *view = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, size.width, size.height)];
    UIColor *tint = brightIcons ? UIColor.whiteColor : UIColor.blackColor;
    NSMapTable<UIView *, UIView *> *slices = [NSMapTable weakToStrongObjectsMapTable];
    CGRect whole = CGRectMake(0.0, 0.0, size.width, size.height);
    for (UIView *item in YTMACESortedPivotItems(bar)) {
        CGRect frame = CGRectIntersection([item convertRect:item.bounds toView:items], whole);
        if (CGRectIsNull(frame) || CGRectIsEmpty(frame)) continue;
        CGRect pixels = CGRectMake(floor(frame.origin.x * scale), floor(frame.origin.y * scale),
                                   ceil(frame.size.width * scale), ceil(frame.size.height * scale));
        CGImageRef piece = CGImageCreateWithImageInRect(image, pixels);
        if (piece == NULL) continue;
        UIImageView *slice = [[UIImageView alloc] initWithImage:
            [[UIImage imageWithCGImage:piece scale:scale orientation:UIImageOrientationUp]
                imageWithRenderingMode:keepColor ? UIImageRenderingModeAlwaysOriginal
                                                 : UIImageRenderingModeAlwaysTemplate]];
        CGImageRelease(piece);
        slice.frame = CGRectMake(pixels.origin.x / scale, pixels.origin.y / scale,
                                 pixels.size.width / scale, pixels.size.height / scale);
        slice.tintColor = tint;
        [view addSubview:slice];
        [slices setObject:slice forKey:item];
    }
    CGImageRelease(image);
    if (avatar != nil && !avatarHidden && avatar.image != nil && avatar.window != nil) {
        CGRect face = [avatar convertRect:avatar.bounds toView:items];
        CGFloat radius = MIN(avatar.layer.cornerRadius, MIN(face.size.width, face.size.height) * 0.5);
        if (radius <= 0.0) radius = MIN(face.size.width, face.size.height) * 0.5;
        UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
        format.scale = scale;
        // The lens copy draws every tab selected, so the avatar gets YouTube's selected ring:
        // the photo a little smaller with a ring around it.
        UIColor *ringColor = brightIcons ? UIColor.whiteColor : UIColor.blackColor;
        UIImage *photo = [[[UIGraphicsImageRenderer alloc] initWithSize:face.size format:format]
            imageWithActions:^(__unused UIGraphicsImageRendererContext *context) {
            CGRect full = CGRectMake(0.0, 0.0, face.size.width, face.size.height);
            const CGFloat line = 1.5, gap = 1.5;
            [ringColor setStroke];
            UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(full, line * 0.5, line * 0.5)];
            ring.lineWidth = line;
            [ring stroke];
            CGRect bounds = CGRectInset(full, line + gap, line + gap);
            [[UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:MAX(0.0, radius - line - gap)] addClip];
            CGSize source = avatar.image.size;
            CGFloat fill = source.width > 0.0 && source.height > 0.0
                ? MAX(bounds.size.width / source.width, bounds.size.height / source.height) : 1.0;
            CGSize drawn = CGSizeMake(source.width * fill, source.height * fill);
            [avatar.image drawInRect:CGRectMake(bounds.origin.x + (bounds.size.width - drawn.width) * 0.5,
                                                bounds.origin.y + (bounds.size.height - drawn.height) * 0.5,
                                                drawn.width, drawn.height)];
        }];
        UIImageView *photoSlice = [[UIImageView alloc] initWithImage:photo];
        photoSlice.frame = face;
        [view addSubview:photoSlice];
        UIView *owner = YTMACEItemContaining(avatar, bar);
        if (owner != nil) {
            UIView *holder = [slices objectForKey:owner];
            if (holder != nil) {
                photoSlice.frame = [view convertRect:face toView:holder];
                [holder addSubview:photoSlice];
            }
        }
    }
    objc_setAssociatedObject(view, YTMACEStencilSlicesAssociation, slices, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return view;
}

- (void)attachMagnifierToLens:(UIView *)lens bar:(UIView *)bar {
    UIView *old = objc_getAssociatedObject(lens, YTMACEPivotBarMagnifyAssociation);
    [old removeFromSuperview];
    UIView *items = YTMACEPivotItemsContainer(bar);
    UIView *copy = [self stencilForItems:items];
    if (copy == nil || lens.superview == nil) return;
    copy.userInteractionEnabled = NO;
    copy.frame = [items convertRect:items.bounds toView:lens.superview];
    [lens.superview insertSubview:copy atIndex:0];
    YTMACELensSetObject(lens, @"setLiftedContentView:", copy);
    objc_setAssociatedObject(lens, YTMACEPivotBarMagnifyAssociation, copy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(lens, YTMACEPivotBarHoleAssociation, items, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMACESyncLensMask(lens);
}

- (void)liftLens:(UIView *)lens bar:(UIView *)bar size:(CGSize)size center:(CGPoint)center {
    YTMACESetBarExpanded(bar, YES);
    NSUInteger pressID = self.pressID;
    __weak UIView *weakLens = lens;
    __weak UIView *weakBar = bar;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *strongLens = weakLens;
        if (strongLens == nil || weakBar == nil || !self.lifted || self.pressID != pressID) return;
        [self attachMagnifierToLens:strongLens bar:weakBar];
    });
    UIView *old = objc_getAssociatedObject(lens, YTMACEPivotBarMagnifyAssociation);
    [old removeFromSuperview];
    UIView *items = YTMACEPivotItemsContainer(bar);
    UIView *copy = [self stencilForItems:items];
    if (copy != nil && lens.superview != nil) {
        copy.userInteractionEnabled = NO;
        copy.frame = [items convertRect:items.bounds toView:lens.superview];
        [lens.superview insertSubview:copy atIndex:0];
        YTMACELensSetObject(lens, @"setLiftedContentView:", copy);
        objc_setAssociatedObject(lens, YTMACEPivotBarMagnifyAssociation, copy,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(lens, YTMACEPivotBarHoleAssociation, items,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        YTMACESyncLensMask(lens);
    }
    self.lifted = YES;
    YTMACESetSystemLensLifted(lens, YES, YES, ^{
        lens.bounds = CGRectMake(0, 0, size.width, size.height);
        YTMACESyncLensMask(lens);
    }, nil);
    YTMACELensSpring(0.4, 0.15, 0.0, ^{ lens.center = center; });
}

- (void)handleSystemLens:(UIView *)lens gesture:(UILongPressGestureRecognizer *)gesture
                     bar:(UIView *)bar glass:(UIView *)glass {
    UIView *host = lens.superview ?: bar;
    CGPoint point = [gesture locationInView:bar];
    // Mid-drag the real tab is drawn unselected, so go by the one noted when the drag began.
    UIView *selectedNow = (gesture.state != UIGestureRecognizerStateBegan ? self.dragHomeItem : nil)
        ?: YTMACESelectedPivotItem(bar);
    CGRect restingFrame = selectedNow != nil
        ? [bar convertRect:YTMACEPillFrameForItem(bar, (UIVisualEffectView *)glass, selectedNow) toView:host]
        : lens.frame;
    CGFloat lensWidth = self.lifted ? self.restingWidth : CGRectGetWidth(restingFrame);
    CGFloat width = lensWidth + 16.0;
    CGFloat height = CGRectGetHeight(restingFrame) + 16.0;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        UIView *grabbed = [self pivotItemNearX:point.x inView:bar bar:bar];
        CGRect slot = grabbed != nil ? YTMACEPillFrameForItem(bar, (UIVisualEffectView *)glass, grabbed) : CGRectNull;
        self.anchorX = CGRectIsNull(slot) || CGRectGetWidth(slot) <= 0.0
            ? 0.5 : MAX(0.0, MIN(1.0, (point.x - CGRectGetMinX(slot)) / CGRectGetWidth(slot)));
    }
    CGFloat anchor = self.anchorX;
    CGFloat clamped = MAX(CGRectGetMinX(glass.frame) + lensWidth * anchor,
                          MIN(point.x, CGRectGetMaxX(glass.frame) - lensWidth * (1.0 - anchor)));
    CGFloat centerX = clamped - lensWidth * anchor + lensWidth * 0.5;
    CGPoint center = [bar convertPoint:CGPointMake(centerX, CGRectGetMidY(glass.frame)) toView:host];
    CFTimeInterval now = CACurrentMediaTime();
    if (gesture.state == UIGestureRecognizerStateBegan) {
        objc_setAssociatedObject(lens, YTMACEPivotBarFadedAssociation, [NSObject new],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        self.pressStart = now;
        self.lastMove = now;
        self.lastX = point.x;
        self.velocityX = 0.0;
        self.startPoint = point;
        self.dragging = NO;
        self.lifted = NO;
        self.restingWidth = CGRectGetWidth(restingFrame);
        self.dragHomeItem = selectedNow;
        self.dragShownItem = selectedNow;
        self.touchedItem = [self pivotItemNearX:point.x inView:bar bar:bar];
        self.heldButton = nil;
        self.pressID += 1;
        UIView *selected = YTMACESelectedPivotItem(bar);
        BOOL same = self.touchedItem == selected;
        for (UIView *subview in bar.subviews.copy) {
            if ([NSStringFromClass(subview.class) containsString:@"DestOutView"]) [subview removeFromSuperview];
        }
        (void)same;
        if (self.touchedItem != nil) {
            [self liftLens:lens bar:bar size:CGSizeMake(width, height) center:center];
        }
        return;
    }
    if (gesture.state == UIGestureRecognizerStateChanged) {
        CFTimeInterval step = now - self.lastMove;
        if (step > 0.001) {
            CGFloat instant = (point.x - self.lastX) / step;
            self.velocityX = instant * 0.6 + self.velocityX * 0.4;
            self.lastX = point.x;
            self.lastMove = now;
        }
        if (!self.dragging && fabs(point.x - self.startPoint.x) > 4.0) {
            self.dragging = YES;
            if (!gesture.cancelsTouchesInView) {
                self.heldButton = [self buttonForItem:self.touchedItem];
            }
            if (!self.lifted) {
                [self liftLens:lens bar:bar size:CGSizeMake(width, height) center:center];
                return;
            }
        }
        if (!self.lifted) return;
        YTMACELensSpring(0.2, 0.15, 0.0, ^{ lens.center = center; });
        YTMACETrackLens(lens, 0.4);
        if (self.dragging) {
            UIView *under = [self pivotItemNearX:centerX inView:bar bar:bar];
            if (under != nil && YTMACEPivotItemIdentifier(under) == nil) under = nil;
            if (under != self.dragShownItem) {
                YTMACEShowPivotItemSelected(self.dragShownItem, NO);
                YTMACEShowPivotItemSelected(under, YES);
                self.dragShownItem = under;
            }
        }
        return;
    }
    if (gesture.state != UIGestureRecognizerStateEnded &&
        gesture.state != UIGestureRecognizerStateCancelled) {
        return;
    }
    BOOL dragging = self.dragging;
    self.pressID += 1;
    YTMACESetBarExpanded(bar, NO);
    UIView *homeItem = self.dragHomeItem;
    if (self.dragShownItem != homeItem) {
        // Put the drawn selection back; picking a new tab below then selects it the normal way.
        YTMACEShowPivotItemSelected(self.dragShownItem, NO);
        objc_setAssociatedObject(self.dragShownItem, YTMACETabDragOutAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        YTMACEShowPivotItemSelected(homeItem, YES);
    }
    self.dragShownItem = homeItem;
    UIView *draggedFrom = self.touchedItem;
    // Every tab the lens passed was drawn unselected; draw them as they really are again, the
    // one held mid-drag (YouTube selected it meanwhile) included. The tab the drag began on
    // waits a moment so it doesn't flash back before the lens lowers.
    for (UIView *item in YTMACESortedPivotItems(bar)) {
        if (item == draggedFrom) continue;
        if (![objc_getAssociatedObject(item, YTMACETabDragOutAssociation) boolValue]) continue;
        BOOL real = [objc_getAssociatedObject(item, YTMACETabSelectedAssociation) boolValue];
        YTMACEShowPivotItemSelected(item, real);
        objc_setAssociatedObject(item, YTMACETabDragOutAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        YTMACEApplyPivotItemPresentation(item);
    }
    if ([objc_getAssociatedObject(draggedFrom, YTMACETabDragOutAssociation) boolValue]) {
        // A drag begun before this runs takes over; its own end puts this tab right.
        NSUInteger endedPress = self.pressID;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (self.pressID != endedPress) return;
            if (![objc_getAssociatedObject(draggedFrom, YTMACETabDragOutAssociation) boolValue]) return;
            BOOL real = [objc_getAssociatedObject(draggedFrom, YTMACETabSelectedAssociation) boolValue];
            YTMACEShowPivotItemSelected(draggedFrom, real);
            objc_setAssociatedObject(draggedFrom, YTMACETabDragOutAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            YTMACEApplyPivotItemPresentation(draggedFrom);
        });
    }
    UIControl *heldButton = self.heldButton;
    self.heldButton = nil;
    if (!self.lifted) {
        BOOL bump = !dragging && gesture.state == UIGestureRecognizerStateEnded &&
            self.touchedItem != nil && self.touchedItem == YTMACECurrentPivotItem(bar);
        if (!bump) {
            objc_setAssociatedObject(lens, YTMACEPivotBarFadedAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            UIView *tapped = self.touchedItem;
            if (gesture.state == UIGestureRecognizerStateEnded && tapped != nil &&
                YTMACEPivotItemIdentifier(tapped) != nil && tapped != YTMACECurrentPivotItem(bar)) {
                YTMACESelectPivotItem(tapped);
            }
            return;
        }
        id bumpToken = [NSObject new];
        objc_setAssociatedObject(lens, YTMACEPivotBarFadedAssociation, bumpToken,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CGRect resting = restingFrame;
        CGPoint middle = CGPointMake(CGRectGetMidX(resting), CGRectGetMidY(resting));
        __weak UIView *weakBump = lens;
        YTMACESetSystemLensLifted(lens, YES, YES, ^{
            lens.bounds = CGRectMake(0, 0, CGRectGetWidth(resting) + 14.0, CGRectGetHeight(resting) + 10.0);
            lens.center = middle;
        }, nil);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *bumped = weakBump;
            if (bumped == nil || objc_getAssociatedObject(bumped, YTMACEPivotBarFadedAssociation) != bumpToken) return;
            YTMACESetSystemLensLifted(bumped, NO, YES, ^{
                bumped.bounds = CGRectMake(0, 0, CGRectGetWidth(resting), CGRectGetHeight(resting));
                bumped.center = middle;
            }, nil);
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *bumped = weakBump;
            if (bumped != nil && objc_getAssociatedObject(bumped, YTMACEPivotBarFadedAssociation) == bumpToken) {
                objc_setAssociatedObject(bumped, YTMACEPivotBarFadedAssociation, nil,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        });
        return;
    }
    self.lifted = NO;
    id token = [NSObject new];
    objc_setAssociatedObject(lens, YTMACEPivotBarFadedAssociation, token,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *nearest = dragging ? [self pivotItemNearX:point.x inView:bar bar:bar] : self.touchedItem;
    if (gesture.state == UIGestureRecognizerStateCancelled) nearest = homeItem ?: YTMACESelectedPivotItem(bar);
    if (nearest != nil && YTMACEPivotItemIdentifier(nearest) == nil) nearest = YTMACESelectedPivotItem(bar);
    CGRect target = nearest != nil
        ? [bar convertRect:YTMACEPillFrameForItem(bar, (UIVisualEffectView *)glass, nearest) toView:host]
        : lens.frame;
    __weak UIView *weakLens = lens;
    CGPoint slide = CGPointMake(CGRectGetMidX(target), CGRectGetMidY(target));
    YTMACELensSpring(0.4, 0.15, 0.0, ^{
        lens.center = slide;
        YTMACESyncLensMask(lens);
    });
    // The copy this drag drew; a drag begun before this lens lowers draws its own.
    __weak UIView *endedCopy = objc_getAssociatedObject(lens, YTMACEPivotBarMagnifyAssociation);
    YTMACELowerWhenArrived(lens, slide, token, ^{
        UIView *lowering = weakLens;
        if (lowering == nil || objc_getAssociatedObject(lowering, YTMACEPivotBarFadedAssociation) != token) return;
        // Keep the magnified tabs in the lens while it lowers, as UIKit does; dropping them first
        // left only the lens's dark background, which squished visibly as the lens shrank.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *settled = weakLens;
            if (settled != nil && objc_getAssociatedObject(settled, YTMACEPivotBarFadedAssociation) == token) {
                objc_setAssociatedObject(settled, YTMACEPivotBarFadedAssociation, nil,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        });
        // Ending on or leaving Shorts flips the bar's colors (see the tap path): lower quickly.
        BOOL themeFlip = [YTMACEPivotItemIdentifier(nearest) isEqualToString:@"FEshorts"] ||
            [YTMACEPivotItemIdentifier(homeItem) isEqualToString:@"FEshorts"];
        YTMACELowerLens(lowering, target.size, slide, token, !themeFlip, ^{ YTMACESyncLensMask(lowering); }, ^{
                UIView *strongLens = weakLens;
                if (strongLens == nil) return;
                // A new drag that began while this lens lowered owns the copy and hole now:
                // hiding them here would leave that drag with whole tabs snapping selected.
                // A tap draws no copy, so this one still comes down then.
                id current = objc_getAssociatedObject(strongLens, YTMACEPivotBarFadedAssociation);
                UIView *copy = objc_getAssociatedObject(strongLens, YTMACEPivotBarMagnifyAssociation);
                if (copy != nil && copy != endedCopy) {
                    YTMACEDebugLog(@"tabbar", @"lens lowered after a new drag began, kept its copy");
                    return;
                }
                copy.hidden = YES;
                YTMACEClearLensHole(strongLens);
                if (current == token) {
                    objc_setAssociatedObject(strongLens, YTMACEPivotBarFadedAssociation, nil,
                                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
            });
    });
    if (gesture.state == UIGestureRecognizerStateEnded && nearest != nil &&
        nearest != YTMACECurrentPivotItem(bar)) {
        if (heldButton != nil) {
            __weak UIView *weakNearest = nearest;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                UIView *pick = weakNearest;
                if (pick != nil && pick != YTMACECurrentPivotItem(bar)) YTMACESelectPivotItem(pick);
            });
        } else {
            YTMACESelectPivotItem(nearest);
        }
    }
}

- (CGFloat)lensCenterForPoint:(CGPoint)point bar:(UIView *)bar glass:(UIView *)glass width:(CGFloat)width {
    return MAX(CGRectGetMinX(glass.frame) + width * 0.35,
               MIN(point.x, CGRectGetMaxX(glass.frame) - width * 0.35));
}

- (void)handlePress:(UILongPressGestureRecognizer *)gesture {
    UIView *bar = gesture.view;
    UIView *glass = objc_getAssociatedObject(bar, YTMACEPivotBarGlassAssociation);
    UIView *pill = objc_getAssociatedObject(bar, YTMACEPivotBarPillAssociation);
    if (glass == nil || pill == nil) return;
    if (YTMACEIsSystemLens(pill)) {
        [self handleSystemLens:pill gesture:gesture bar:bar glass:glass];
        return;
    }
    UIVisualEffectView *lens = [self lensForBar:bar];
    CGPoint point = [gesture locationInView:bar];
    CGFloat width = MAX(CGRectGetWidth(pill.frame), 80.0) + 26.0;
    CGFloat height = CGRectGetHeight(glass.frame) + 18.0;
    CGFloat centerX = [self lensCenterForPoint:point bar:bar glass:glass width:width];
    CGPoint center = CGPointMake(centerX, CGRectGetMidY(glass.frame));
    if (gesture.state == UIGestureRecognizerStateBegan) {
        objc_setAssociatedObject(pill, YTMACEPivotBarFadedAssociation, @YES,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        lens.bounds = pill.bounds.size.width > 0 ? pill.bounds : CGRectMake(0, 0, width, height);
        lens.center = pill.frame.size.width > 0
            ? CGPointMake(CGRectGetMidX(pill.frame), CGRectGetMidY(pill.frame)) : center;
        lens.layer.cornerRadius = CGRectGetHeight(lens.bounds) * 0.5;
        lens.alpha = 0.0;
        lens.hidden = NO;
        [UIView animateWithDuration:0.3 delay:0.0 usingSpringWithDamping:0.7
              initialSpringVelocity:0.5 options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            lens.alpha = 1.0;
            lens.bounds = CGRectMake(0, 0, width, height);
            lens.layer.cornerRadius = height * 0.5;
            lens.center = center;
            pill.alpha = 0.0;
        } completion:nil];
        return;
    }
    if (gesture.state == UIGestureRecognizerStateChanged) {
        [UIView animateWithDuration:0.12 delay:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState |
                                    UIViewAnimationOptionCurveEaseOut
                         animations:^{ lens.center = center; } completion:nil];
        return;
    }
    if (gesture.state != UIGestureRecognizerStateEnded &&
        gesture.state != UIGestureRecognizerStateCancelled) {
        return;
    }
    objc_setAssociatedObject(pill, YTMACEPivotBarFadedAssociation, nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSMutableArray<UIView *> *items = [NSMutableArray array];
    YTMACECollectPivotItems(bar, items);
    UIView *nearest = nil;
    CGFloat best = CGFLOAT_MAX;
    for (UIView *item in items) {
        if (item.hidden || CGRectGetWidth(item.bounds) <= 0.0) continue;
        CGFloat distance = fabs(CGRectGetMidX([item convertRect:item.bounds toView:bar]) - lens.center.x);
        if (distance < best) {
            best = distance;
            nearest = item;
        }
    }
    CGRect target = nearest != nil
        ? YTMACEPillFrameForItem(bar, (UIVisualEffectView *)glass, nearest) : pill.frame;
    pill.frame = target;
    pill.layer.cornerRadius = CGRectGetHeight(target) * 0.5;
    [UIView animateWithDuration:0.32 delay:0.0 usingSpringWithDamping:0.8
          initialSpringVelocity:0.3 options:UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        lens.bounds = CGRectMake(0, 0, target.size.width, target.size.height);
        lens.layer.cornerRadius = target.size.height * 0.5;
        lens.center = CGPointMake(CGRectGetMidX(target), CGRectGetMidY(target));
        lens.alpha = 0.0;
        pill.alpha = 1.0;
    } completion:^(BOOL finished) {
        if (finished) lens.hidden = YES;
    }];
    if (gesture.state == UIGestureRecognizerStateEnded && nearest != nil &&
        nearest != YTMACESelectedPivotItem(bar)) {
        YTMACESelectPivotItem(nearest);
    }
}

@end

static void YTMACEInstallGlassSlide(UIView *bar) {
    for (UIGestureRecognizer *recognizer in bar.gestureRecognizers) {
        if (recognizer.delegate == [YTMACEGlassSlideHandler sharedHandler]) return;
    }
    UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc]
        initWithTarget:[YTMACEGlassSlideHandler sharedHandler] action:@selector(handlePress:)];
    press.minimumPressDuration = 0.0;
    press.allowableMovement = CGFLOAT_MAX;
    press.cancelsTouchesInView = NO;
    press.delaysTouchesEnded = NO;
    press.delegate = [YTMACEGlassSlideHandler sharedHandler];
    [bar addGestureRecognizer:press];
}

BOOL YTMACELiquidGlassAvailable(void) {
    return NSClassFromString(@"UIGlassEffect") != Nil;
}

static BOOL YTMACEViewLooksLikeScrubber(UIView *view, NSUInteger depth) {
    NSString *name = NSStringFromClass(view.class).lowercaseString;
    for (NSString *word in @[@"scrub", @"progress", @"playerbar", @"slider", @"seek", @"timebar"]) {
        if ([name containsString:word]) return YES;
    }
    if (depth == 0) return NO;
    for (UIView *subview in view.subviews) {
        if (YTMACEViewLooksLikeScrubber(subview, depth - 1)) return YES;
    }
    return NO;
}

static UIView *YTMACEInlinePlayerBar(UIView *bar) {
    Class playerBarClass = NSClassFromString(@"YTInlinePlayerBarContainerView");
    if (playerBarClass == Nil || objc_getAssociatedObject(bar, YTMACEPivotBarGlassAssociation) == nil) return nil;
    for (UIView *child in bar.subviews) {
        if ([child isKindOfClass:playerBarClass] && !child.hidden && child.alpha > 0.01 &&
            child.userInteractionEnabled && child.window != nil) {
            return child;
        }
    }
    return nil;
}

static UIView *YTMACEScrubTarget(UIView *bar, CGPoint point, UIEvent *event) {
    UIView *playerBar = YTMACEInlinePlayerBar(bar);
    if (playerBar == nil) return nil;
    CGPoint local = [bar convertPoint:point toView:playerBar];
    if (CGRectContainsPoint(playerBar.bounds, local)) return [playerBar hitTest:local withEvent:event];
    UIView *glass = objc_getAssociatedObject(bar, YTMACEPivotBarGlassAssociation);
    if (point.y >= CGRectGetMinY(glass.frame) + 12.0) return nil;
    Class gestureClass = NSClassFromString(@"YTInlineScrubGestureView");
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:playerBar];
    while (queue.count != 0) {
        UIView *node = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (gestureClass != Nil && [node isKindOfClass:gestureClass] && !node.hidden && node.userInteractionEnabled) {
            CGPoint inside = [bar convertPoint:point toView:node];
            return CGRectContainsPoint(node.bounds, inside) ? node : nil;
        }
        [queue addObjectsFromArray:node.subviews];
    }
    return nil;
}

static IMP OriginalPivotBarPointInside;
static IMP OriginalPivotBarHitTest;

static BOOL YTMACEPivotBarPointInside(UIView *receiver, SEL selector, CGPoint point, UIEvent *event) {
    BOOL inside = OriginalPivotBarPointInside != NULL &&
        ((BOOL (*)(id, SEL, CGPoint, id))OriginalPivotBarPointInside)(receiver, selector, point, event);
    if (YTMACEBarMinimized(receiver)) {
        UIView *glass = objc_getAssociatedObject(receiver, YTMACEPivotBarGlassAssociation);
        return glass != nil && CGRectContainsPoint(CGRectInset(glass.frame, -6.0, -6.0), point);
    }
    if (inside) return YES;
    UIView *playerBar = YTMACEInlinePlayerBar(receiver);
    return playerBar != nil && CGRectContainsPoint(playerBar.frame, point);
}

extern void YTMACERefreshGlass(UIVisualEffectView *glass);

BOOL YTMACEBarHasGlass(UIView *bar) {
    UIView *glass = objc_getAssociatedObject(bar, YTMACEPivotBarGlassAssociation);
    return glass != nil && glass.superview != nil && !glass.hidden;
}

void YTMACERefreshBarGlass(void) {
    UIView *bar = YTMACEMinimizeBar;
    if (bar != nil) YTMACERefreshGlass(objc_getAssociatedObject(bar, YTMACEPivotBarGlassAssociation));
}

// Any animation left on the bar or its tabs (four levels down) is removed,
// except the glass lens's own; which one gets stuck depends on the tab setup.
// Returns what was removed.
static NSString *YTMACEClearStuckBarAnimations(UIView *bar) {
    NSMutableArray<NSString *> *removed = [NSMutableArray array];
    NSMutableArray<NSArray *> *queue = [NSMutableArray arrayWithObject:@[bar, @0]];
    while (queue.count != 0) {
        UIView *view = queue.firstObject[0];
        NSInteger depth = [queue.firstObject[1] integerValue];
        [queue removeObjectAtIndex:0];
        for (NSString *key in view.layer.animationKeys) {
            // The glass lens keeps its own animations running all the time.
            if ([key hasPrefix:@"_UI"] || [NSStringFromClass(view.class) containsString:@"LiquidLens"]) continue;
            [removed addObject:[NSString stringWithFormat:@"%@.%@", NSStringFromClass(view.class), key]];
            [view.layer removeAnimationForKey:key];
        }
        if (depth >= 4) continue;
        for (UIView *child in view.subviews) [queue addObject:@[child, @(depth + 1)]];
    }
    return removed.count != 0 ? [removed componentsJoinedByString:@", "] : nil;
}

static UIView *YTMACEPivotBarHitTest(UIView *receiver, SEL selector, CGPoint point, UIEvent *event) {
    // Faded out under the open player (see YTMACEBarSetAlpha).
    if (receiver.alpha < 0.02) return nil;
    if (YTMACEBarMinimized(receiver)) {
        UIView *glass = objc_getAssociatedObject(receiver, YTMACEPivotBarGlassAssociation);
        return glass != nil && CGRectContainsPoint(CGRectInset(glass.frame, -6.0, -6.0), point) ? receiver : nil;
    }
    UIView *scrub = YTMACEScrubTarget(receiver, point, event);
    if (scrub != nil && scrub != YTMACEInlinePlayerBar(receiver)) return scrub;
    if (!CGRectContainsPoint(receiver.bounds, point)) return nil;
    UIView *hit = OriginalPivotBarHitTest == NULL ? nil
        : ((id (*)(id, SEL, CGPoint, id))OriginalPivotBarHitTest)(receiver, selector, point, event);
    // Swiping right out of a Short can leave an animation from that transition
    // running forever on the bar, and every tab tap then lands on the bar itself
    // and goes nowhere (until the app goes to the background, which ends it).
    // Clear the stale animations and look again.
    NSString *cleared = hit == receiver && event.type == UIEventTypeTouches
        ? YTMACEClearStuckBarAnimations(receiver) : nil;
    if (cleared != nil) {
        hit = ((id (*)(id, SEL, CGPoint, id))OriginalPivotBarHitTest)(receiver, selector, point, event);
        YTMACEDebugLog(@"tabbar", @"cleared stuck bar animations (%@), hit=%@", cleared, NSStringFromClass(hit.class));
    }
    return hit;
}

static CGFloat const YTMACEMinimizeDistance = 64.0;
static BOOL YTMACEMinimizeActive;
static __weak UIScrollView *YTMACEMinimizeScroll;
static CGFloat YTMACEMinimizeLastOffset;
static const void *YTMACEMinimizePanAssociation = &YTMACEMinimizePanAssociation;

static BOOL YTMACEMinimizeEligible(UIScrollView *scrollView, UIView *bar) {
    UIWindow *window = bar.window;
    if (window == nil || scrollView.window != window || bar.hidden || bar.alpha < 0.01) return NO;
    if (CGRectGetHeight(scrollView.bounds) < CGRectGetHeight(window.bounds) * 0.4) return NO;
    CGFloat range = scrollView.contentSize.height + scrollView.adjustedContentInset.top +
        scrollView.adjustedContentInset.bottom - CGRectGetHeight(scrollView.bounds);
    if (range < YTMACEMinimizeDistance * 1.5) return NO;
    if (!CGRectIntersectsRect([bar convertRect:bar.bounds toView:window], window.bounds)) return NO;
    UIView *selected = YTMACESelectedPivotItem(bar);
    return selected != nil && !YTMACEShortsOnScreen(bar);
}

static void YTMACEApplyMinimizeProgress(UIView *bar, CGFloat progress, BOOL tracking) {
    YTMACEMinimizeProgress = progress;
    CGFloat scale = (progress <= 0.0 || progress >= 1.0) ? 1.0 : 1.0 - progress * 0.05;
    if (tracking) YTMACESetBarScale(bar, scale, 0.1, 0.8);
    else YTMACESetBarScale(bar, scale, 0.3, 0.8);
}

@interface YTMACEMinimizePanTracker : NSObject
@end

@implementation YTMACEMinimizePanTracker

- (void)pan:(UIPanGestureRecognizer *)pan {
    UIScrollView *scrollView = (UIScrollView *)pan.view;
    UIView *bar = YTMACEMinimizeBar;
    if (!YTMACEMinimizeEnabled || bar == nil || ![scrollView isKindOfClass:UIScrollView.class]) return;
    if (pan.state == UIGestureRecognizerStateBegan) {
        if (!YTMACEMinimizeEligible(scrollView, bar)) return;
        YTMACEMinimizeActive = YES;
        YTMACEMinimizeScroll = scrollView;
        YTMACEMinimizeLastOffset = scrollView.contentOffset.y;
        return;
    }
    if (pan.state != UIGestureRecognizerStateEnded && pan.state != UIGestureRecognizerStateCancelled &&
        pan.state != UIGestureRecognizerStateFailed) return;
    if (!YTMACEMinimizeActive || YTMACEMinimizeScroll != scrollView) return;
    YTMACEMinimizeActive = NO;
    BOOL minimized = YTMACEBarMinimized(bar);
    CGFloat progress = YTMACEMinimizeProgress;
    CGFloat velocity = -[pan velocityInView:scrollView].y;
    if (pan.state == UIGestureRecognizerStateEnded && fabs(velocity) > 50.0) {
        CGFloat rate = scrollView.decelerationRate;
        CGFloat travel = velocity / 1000.0 * rate / MAX(0.0001, 1.0 - rate);
        CGFloat minY = -scrollView.adjustedContentInset.top;
        CGFloat maxY = MAX(minY, scrollView.contentSize.height + scrollView.adjustedContentInset.bottom -
                                 CGRectGetHeight(scrollView.bounds));
        CGFloat target = MAX(minY, MIN(maxY, scrollView.contentOffset.y + travel));
        progress += (target - scrollView.contentOffset.y) / YTMACEMinimizeDistance;
        if (target <= minY + 0.5) progress = 0.0;
    }
    if (progress >= 1.0) {
        if (minimized) YTMACEApplyMinimizeProgress(bar, 1.0, NO);
        else YTMACESetBarMinimized(bar, YES);
    } else if (minimized) {
        YTMACESetBarMinimized(bar, NO);
    } else {
        YTMACEApplyMinimizeProgress(bar, 0.0, NO);
    }
}

@end

static IMP OriginalScrollSetContentOffset;

static NSUInteger YTMACEShortsClipGeneration;

static NSArray<UIView *> *YTMACEShortsClipViews(UIScrollView *pager) {
    NSMutableArray<UIView *> *views = [NSMutableArray arrayWithObject:pager];
    for (UIView *view = pager.superview.superview.superview; view != nil && views.count < 3; view = view.superview) {
        if ([view isKindOfClass:NSClassFromString(@"YTAppView")]) break;
        if (view.clipsToBounds) [views addObject:view];
    }
    return views;
}

static const void *YTMACEShortsClipViewsAssociation = &YTMACEShortsClipViewsAssociation;
static const void *YTMACEShortsCoverAssociation = &YTMACEShortsCoverAssociation;

static UIView *YTMACEShortsCover(UIScrollView *pager, NSArray<UIView *> *views, BOOL create) {
    UIView *cover = objc_getAssociatedObject(pager, YTMACEShortsCoverAssociation);
    if (cover != nil || !create) return cover;
    UIView *outer = views.lastObject;
    if (outer == nil || outer.window == nil) return nil;
    CGRect frame = [outer convertRect:outer.bounds toView:nil];
    CGFloat below = CGRectGetHeight(outer.window.bounds) - CGRectGetMaxY(frame);
    if (below <= 0.5) return nil;
    cover = [[UIView alloc] initWithFrame:CGRectMake(0.0, CGRectGetHeight(outer.bounds), CGRectGetWidth(outer.bounds), below)];
    cover.backgroundColor = UIColor.blackColor;
    cover.userInteractionEnabled = NO;
    cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    [outer addSubview:cover];
    UIView *backing = [[UIView alloc] initWithFrame:[outer.superview convertRect:cover.frame fromView:outer]];
    backing.backgroundColor = UIColor.blackColor;
    backing.userInteractionEnabled = NO;
    backing.autoresizingMask = cover.autoresizingMask;
    [outer.superview insertSubview:backing belowSubview:outer];
    objc_setAssociatedObject(cover, YTMACEShortsCoverAssociation, backing, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(pager, YTMACEShortsCoverAssociation, cover, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return cover;
}

static void YTMACEFadeShortsCover(UIView *cover, CGFloat alpha, void (^completion)(BOOL finished)) {
    [UIView animateWithDuration:0.2 delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{ cover.alpha = alpha; }
                     completion:completion];
}

static void YTMACESetShortsClipping(UIScrollView *pager, BOOL clips) {
    NSArray<UIView *> *views = objc_getAssociatedObject(pager, YTMACEShortsClipViewsAssociation);
    if (!clips) {
        if (views == nil) {
            views = YTMACEShortsClipViews(pager);
            objc_setAssociatedObject(pager, YTMACEShortsClipViewsAssociation, views, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        UIView *cover = YTMACEShortsCover(pager, views, YES);
        cover.alpha = 1.0;
        for (UIView *view in views) view.clipsToBounds = NO;
        if (cover != nil) YTMACEFadeShortsCover(cover, 0.0, nil);
        return;
    }
    UIView *cover = YTMACEShortsCover(pager, views, NO);
    void (^reclip)(void) = ^{
        for (UIView *view in views) view.clipsToBounds = YES;
        [(UIView *)objc_getAssociatedObject(cover, YTMACEShortsCoverAssociation) removeFromSuperview];
        [cover removeFromSuperview];
        objc_setAssociatedObject(pager, YTMACEShortsCoverAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(pager, YTMACEShortsClipViewsAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    };
    if (cover == nil) {
        reclip();
        return;
    }
    NSUInteger generation = YTMACEShortsClipGeneration;
    __weak UIScrollView *weakPager = pager;
    YTMACEFadeShortsCover(cover, 1.0, ^(__unused BOOL finished) {
        UIScrollView *strongPager = weakPager;
        if (strongPager == nil || generation != YTMACEShortsClipGeneration ||
            strongPager.isDragging || strongPager.isDecelerating) return;
        reclip();
    });
}

static void YTMACEScheduleShortsReclip(UIScrollView *pager, NSUInteger generation) {
    __weak UIScrollView *weakPager = pager;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIScrollView *strongPager = weakPager;
        if (strongPager == nil || generation != YTMACEShortsClipGeneration) return;
        if (strongPager.isDragging || strongPager.isDecelerating) {
            YTMACEScheduleShortsReclip(strongPager, generation);
            return;
        }
        YTMACESetShortsClipping(strongPager, YES);
    });
}

static void YTMACEShortsSeeThrough(UIScrollView *receiver) {
    static Class pagerClass;
    static Class rootClass;
    if (pagerClass == Nil) {
        pagerClass = NSClassFromString(@"YTAsyncCollectionView");
        rootClass = NSClassFromString(@"YTReelWatchRootView");
    }
    if (pagerClass == Nil || rootClass == Nil || [receiver class] != pagerClass) return;
    if (![receiver.superview.superview isKindOfClass:rootClass]) return;
    if (!receiver.isDragging && !receiver.isDecelerating) return;
    UIView *cover = objc_getAssociatedObject(receiver, YTMACEShortsCoverAssociation);
    if (cover != nil && cover.layer.presentationLayer.opacity > 0.01 && cover.alpha > 0.0) {
        YTMACEFadeShortsCover(cover, 0.0, nil);
    }
    if (objc_getAssociatedObject(receiver, YTMACEShortsClipViewsAssociation) == nil) {
        YTMACESetShortsClipping(receiver, NO);
        static BOOL logged;
        if (!logged) {
            logged = YES;
            NSMutableArray *names = [NSMutableArray array];
            for (UIView *view in objc_getAssociatedObject(receiver, YTMACEShortsClipViewsAssociation))
                [names addObject:[NSString stringWithFormat:@"%@%@", NSStringFromClass(view.class),
                                  NSStringFromCGRect([view convertRect:view.bounds toView:nil])]];
            YTMACEDownloadLog(@"glass", @"shorts unclip %@", [names componentsJoinedByString:@" < "]);
        }
    }
    YTMACEScheduleShortsReclip(receiver, ++YTMACEShortsClipGeneration);
}

static void YTMACEScrollSetContentOffset(UIScrollView *receiver, SEL selector, CGPoint offset) {
    if (OriginalScrollSetContentOffset != NULL) {
        ((void (*)(id, SEL, CGPoint))OriginalScrollSetContentOffset)(receiver, selector, offset);
    }
    YTMACEShortsSeeThrough(receiver);
    if (!YTMACEMinimizeEnabled) return;
    UIView *bar = YTMACEMinimizeBar;
    if (bar == nil) return;
    if (objc_getAssociatedObject(receiver, YTMACEMinimizePanAssociation) == nil && receiver.isTracking) {
        static YTMACEMinimizePanTracker *tracker;
        if (tracker == nil) tracker = [YTMACEMinimizePanTracker new];
        objc_setAssociatedObject(receiver, YTMACEMinimizePanAssociation, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [receiver.panGestureRecognizer addTarget:tracker action:@selector(pan:)];
        if (YTMACEMinimizeEligible(receiver, bar)) {
            YTMACEMinimizeActive = YES;
            YTMACEMinimizeScroll = receiver;
            YTMACEMinimizeLastOffset = receiver.contentOffset.y;
        }
        return;
    }
    if (receiver != YTMACEMinimizeScroll) return;
    CGFloat y = receiver.contentOffset.y;
    BOOL minimized = YTMACEBarMinimized(bar);
    if (y <= -receiver.adjustedContentInset.top + 0.5) {
        YTMACEMinimizeLastOffset = y;
        if (minimized) YTMACESetBarMinimized(bar, NO);
        else if (YTMACEMinimizeProgress > 0.0) YTMACEApplyMinimizeProgress(bar, 0.0, receiver.isTracking);
        return;
    }
    if (!YTMACEMinimizeActive || !receiver.isTracking) return;
    CGFloat delta = y - YTMACEMinimizeLastOffset;
    YTMACEMinimizeLastOffset = y;
    if (fabs(delta) < 0.01) return;
    CGFloat progress = YTMACEMinimizeProgress + delta / YTMACEMinimizeDistance;
    progress = MAX(minimized ? 0.01 : 0.0, MIN(1.0, progress));
    if (!minimized && progress >= 1.0) {
        YTMACEMinimizeActive = NO;
        YTMACESetBarMinimized(bar, YES);
        return;
    }
    YTMACEApplyMinimizeProgress(bar, progress, YES);
}

static IMP OriginalHidePivotBarOnScroll;
static IMP OriginalUpdatePivotBarVisibility;

static BOOL YTMACEHidePivotBarOnScroll(id receiver, SEL selector) {
    if (YTMACEMinimizeEnabled) return NO;
    return OriginalHidePivotBarOnScroll != NULL &&
        ((BOOL (*)(id, SEL))OriginalHidePivotBarOnScroll)(receiver, selector);
}

static void YTMACEUpdatePivotBarVisibility(id receiver, SEL selector, UIScrollView *scrollView,
                                           CGFloat offsetY, BOOL atBottom) {
    if (YTMACEMinimizeEnabled) return;
    if (OriginalUpdatePivotBarVisibility != NULL) {
        ((void (*)(id, SEL, id, CGFloat, BOOL))OriginalUpdatePivotBarVisibility)(
            receiver, selector, scrollView, offsetY, atBottom);
    }
}

static const void *YTMACEShortsBackdropAssociation = &YTMACEShortsBackdropAssociation;

static void YTMACEApplyShortsBackdrop(UIView *bar, BOOL shorts) {
    UIView *host = bar.superview;
    if (host == nil) return;
    id saved = objc_getAssociatedObject(host, YTMACEShortsBackdropAssociation);
    if (shorts) {
        if (saved == nil) {
            objc_setAssociatedObject(host, YTMACEShortsBackdropAssociation, host.backgroundColor ?: (id)NSNull.null,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        host.backgroundColor = UIColor.blackColor;
    } else if (saved != nil) {
        host.backgroundColor = saved == NSNull.null ? nil : saved;
        objc_setAssociatedObject(host, YTMACEShortsBackdropAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static BOOL YTMACEApplyPivotBarGlass(UIView *receiver, UIView *blur) {
    UIVisualEffectView *glass = objc_getAssociatedObject(receiver, YTMACEPivotBarGlassAssociation);
    BOOL wanted = YTMACETabBarOwnGlass() &&
        YTMACELiquidGlassAvailable();
    if (!wanted) {
        if (glass != nil) {
            [glass removeFromSuperview];
            [(UIView *)objc_getAssociatedObject(receiver, YTMACEPivotBarPillAssociation) removeFromSuperview];
            [(UIView *)objc_getAssociatedObject(receiver, YTMACEPivotBarLensAssociation) removeFromSuperview];
            objc_setAssociatedObject(receiver, YTMACEPivotBarLensAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(receiver, YTMACEPivotBarPillAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(receiver, YTMACEPivotBarGlassAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            blur.hidden = NO;
            for (UIView *view in YTMACEPivotFadedViews(receiver).allObjects) view.alpha = 1.0;
            [YTMACEPivotFadedViews(receiver) removeAllObjects];
        }
        return NO;
    }
    if (glass == nil) {
        glass = [[UIVisualEffectView alloc] initWithEffect:YTMACEMakeBarGlassEffect()];
        glass.userInteractionEnabled = NO;
        // Interactive glass squashes and stretches under the finger through a flex interaction.
        // Our tabs sit beside the glass, not in it, so move that interaction to the whole bar:
        // touches on any tab then stretch the bar (glass, icons and lens together) like UIKit's.
        __weak UIVisualEffectView *weakGlass = glass;
        dispatch_async(dispatch_get_main_queue(), ^{
            UIVisualEffectView *pillGlass = weakGlass;
            UIView *bar = pillGlass.superview;
            if (bar == nil) return;
            YTMACESkipBarFlexGlow();
            for (id<UIInteraction> interaction in pillGlass.interactions.copy) {
                if (![NSStringFromClass([(NSObject *)interaction class]) containsString:@"Flex"]) continue;
                [pillGlass removeInteraction:interaction];
                [bar addInteraction:interaction];
            }
        });
        glass.layer.cornerCurve = kCACornerCurveContinuous;
        glass.clipsToBounds = NO;
        objc_setAssociatedObject(receiver, YTMACEPivotBarGlassAssociation, glass,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    blur.hidden = YES;
    NSHashTable<UIView *> *faded = YTMACEPivotFadedViews(receiver);
    UIView *ownPill = objc_getAssociatedObject(receiver, YTMACEPivotBarPillAssociation);
    UIView *ownLens = objc_getAssociatedObject(receiver, YTMACEPivotBarLensAssociation);
    for (UIView *sibling in receiver.subviews) {
        if (sibling == glass || sibling == ownPill || sibling == ownLens) continue;
        if (YTMACEViewContainsPivotItem(sibling)) {
            sibling.opaque = NO;
            sibling.backgroundColor = UIColor.clearColor;
        } else if (sibling.alpha > 0.0 && !YTMACEViewLooksLikeScrubber(sibling, 3) &&
                   (CGRectGetHeight(sibling.frame) >= CGRectGetHeight(receiver.bounds) * 0.6 ||
                    CGRectGetHeight(sibling.frame) <= 1.5)) {
            sibling.alpha = 0.0;
            [faded addObject:sibling];
        }
    }
    receiver.backgroundColor = UIColor.clearColor;
    receiver.layer.backgroundColor = UIColor.clearColor.CGColor;
    receiver.opaque = NO;
    if (glass.superview != receiver) {
        [glass removeFromSuperview];
        [receiver insertSubview:glass atIndex:0];
    } else {
        [receiver sendSubviewToBack:glass];
    }
    // YouTube's strip along the bottom ("You're Incognito", offline, back
    // online) sits over the bar's lower part; keep the glass above it.
    CGFloat covered = 0.0;
    for (UIView *sibling in receiver.superview.subviews) {
        if (sibling.hidden || sibling.alpha < 0.01 ||
            ![NSStringFromClass(sibling.class) isEqualToString:@"YTSlimStatusBarView"]) continue;
        CGRect strip = [sibling convertRect:sibling.bounds toView:receiver];
        // Only while the strip is on screen over the bar's lower part. With
        // the watch page open both slide off screen and the glass must too.
        UIWindow *window = receiver.window;
        CGRect onScreen = window != nil ? [sibling convertRect:sibling.bounds toView:nil] : CGRectNull;
        if (window == nil || CGRectGetMinY(onScreen) >= CGRectGetHeight(window.bounds) - 1.0) continue;
        if (CGRectGetHeight(strip) > 0.0 && CGRectGetMinY(strip) > 0.0 &&
            CGRectGetMinY(strip) < CGRectGetHeight(receiver.bounds)) {
            covered = MAX(covered, CGRectGetHeight(receiver.bounds) - CGRectGetMinY(strip));
        }
    }
    CGFloat itemHeight = CGRectGetHeight(receiver.bounds) - MAX(receiver.safeAreaInsets.bottom, covered);
    CGFloat extra = 7.0;
    CGFloat glassHeight = MAX(itemHeight, 44.0) + extra * 2.0;
    CGFloat glassTop = covered > 0.0
        ? CGRectGetHeight(receiver.bounds) - covered - glassHeight - 4.0
        : MIN(0.0, CGRectGetHeight(receiver.bounds) - glassHeight - 4.0);
    if (YTMACETabBarCompact()) {
        // Same bottom edge, about as tall as YouTube's own glass bar.
        glassTop += 10.0;
        glassHeight -= 10.0;
    }
    BOOL expanded = [objc_getAssociatedObject(receiver, YTMACEPivotBarExpandedAssociation) boolValue];
    NSUInteger tabs = 0;
    for (UIView *item in YTMACESortedPivotItems(receiver)) {
        if (!item.hidden && CGRectGetWidth(item.bounds) > 0.0) tabs += 1;
    }
    CGFloat barWidth = CGRectGetWidth(receiver.bounds);
    CGFloat margin = expanded ? 14.0 : 21.0;
    CGFloat glassWidth = barWidth - margin * 2.0;
    CGRect screen = (receiver.window.screen ?: UIScreen.mainScreen).bounds;
    CGFloat shortSide = MIN(CGRectGetWidth(screen), CGRectGetHeight(screen));
    if (shortSide > 0.0) glassWidth = MIN(glassWidth, shortSide - margin * 2.0);
    if (tabs > 0 && tabs <= 4) {
        // Grow by the same amount as a full-width bar when pressed.
        CGFloat grow = expanded ? (21.0 - 14.0) * 2.0 : 0.0;
        glassWidth = MIN(glassWidth, 86.0 * (CGFloat)tabs + 16.0 + grow);
    }
    CGRect frame = CGRectMake((barWidth - glassWidth) * 0.5, glassTop, glassWidth, glassHeight);
    UIView *current = YTMACESelectedPivotItem(receiver);
    BOOL darkBar = current != nil && YTMACEShortsOnScreen(receiver);
    YTMACEMinimizeEnabled = YTMACEFeatureEnabled(YTMACEMinimizeKey);
    YTMACEMinimizeBar = receiver;
    BOOL minimized = YTMACEBarMinimized(receiver);
    if (minimized && (!YTMACEMinimizeEnabled || darkBar || current == nil)) {
        objc_setAssociatedObject(receiver, YTMACEPivotBarMinimizedAssociation, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        minimized = NO;
        YTMACEApplyMiniAlpha(receiver, NO);
        YTMACERestoreMiniIcon(receiver);
        YTMACERemoveMiniMask(receiver);
    }
    if (!YTMACEMinimizeEnabled || darkBar) {
        YTMACEMinimizeProgress = 0.0;
        YTMACESetBarScale(receiver, 1.0, 0.0, 1.0);
    }
    CGRect fullFrame = frame;
    CGFloat circle = MIN(48.0, glassHeight);
    if (minimized) {
        frame = CGRectMake(28.0, CGRectGetMidY(frame) - circle * 0.5, circle, circle);
    }
    receiver.clipsToBounds = NO;
    receiver.layer.masksToBounds = NO;
    glass.frame = frame;
    glass.layer.cornerRadius = CGRectGetHeight(frame) * 0.5;
    YTMACEUpdateMiniMask(receiver, frame);
    YTMACEApplyShortsBackdrop(receiver, darkBar);
    UIUserInterfaceStyle style = darkBar ? UIUserInterfaceStyleDark : UIUserInterfaceStyleUnspecified;
    if (glass.overrideUserInterfaceStyle != UIUserInterfaceStyleUnspecified) {
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
    }
    if (!YTMACEStencilRendering && current != nil && receiver.overrideUserInterfaceStyle != style) {
        receiver.overrideUserInterfaceStyle = style;
        for (UIView *item in YTMACESortedPivotItems(receiver)) YTMACEApplyPivotItemPresentation(item);
    }
    glass.alpha = 1.0;
    YTMACELayoutItemsInGlass(receiver, fullFrame);
    UIImageView *miniIcon = objc_getAssociatedObject(receiver, YTMACEPivotBarMiniIconAssociation);
    if (miniIcon != nil && !miniIcon.hidden && current != nil) {
        miniIcon.center = minimized ? CGPointMake(CGRectGetWidth(frame) * 0.5, CGRectGetHeight(frame) * 0.5)
                                    : YTMACEMiniIconHome(receiver, glass, current);
    }
    if (!minimized) YTMACEUpdateGlassPill(receiver, glass);
    YTMACEInstallGlassSlide(receiver);
    return YES;
}

static IMP OriginalSearchOptOutFrostedPivot;

static BOOL YTMACESearchOptOutFrostedPivot(__unused id receiver, __unused SEL selector) {
    return NO;
}

NSInteger YTMACEFrostedTabBarMode(void) {
    id stored = [NSUserDefaults.standardUserDefaults objectForKey:@"YTMACE.Preference.Tabs.Frosted"];
    if ([stored respondsToSelector:@selector(integerValue)]) return MAX(0, MIN(2, [stored integerValue]));
    return YTMACEFeatureEnabled(@"YTMACE.Preference.Tabs.FrostedHidden") ? 2 : 0;
}

static IMP OriginalFrostedPermitted;

static BOOL YTMACEFrostedPermitted(id receiver, SEL selector) {
    NSInteger mode = YTMACEMasterEnabled() ? YTMACEFrostedTabBarMode() : 0;
    if (YTMACELiquidGlassAvailable() && YTMACETabBarOwnGlass()) return YES;
    if (mode == 1) return YES;
    if (mode == 2) return NO;
    return OriginalFrostedPermitted != NULL && ((BOOL (*)(id, SEL))OriginalFrostedPermitted)(receiver, selector);
}

static NSString *YTMACEColorText(UIColor *color) {
    if (color == nil) return @"nil";
    CGFloat red = 0.0, green = 0.0, blue = 0.0, alpha = 0.0;
    if (![color getRed:&red green:&green blue:&blue alpha:&alpha]) return @"?";
    return [NSString stringWithFormat:@"%.2f,%.2f,%.2f,%.2f", red, green, blue, alpha];
}

static NSString *YTMACEPivotItemColors(UIView *item) {
    if (item == nil) return @"-";
    UIImageView *icon = YTMACEFindImageView(item);
    UILabel *label = YTMACEFindNativeLabel(item);
    return [NSString stringWithFormat:@"%@ icon=%@ label=%@", YTMACEPivotItemIdentifier(item) ?: @"?",
            YTMACEColorText(icon.tintColor), YTMACEColorText(label.textColor)];
}

static void YTMACELogPivotState(UIView *receiver) {
    if (receiver.window == nil || !YTMACEDebugLogsEnabled()) return;
    UIView *selected = YTMACESelectedPivotItem(receiver);
    UIView *other = nil;
    for (UIView *item in YTMACESortedPivotItems(receiver)) {
        if (item != selected && !item.hidden) {
            other = item;
            break;
        }
    }
    UIVisualEffectView *glass = objc_getAssociatedObject(receiver, YTMACEPivotBarGlassAssociation);
    NSString *selectedID = YTMACEPivotItemIdentifier(selected);
    NSString *state = [NSString stringWithFormat:
        @"tab=%@ shorts=%d glass=%d glassFrame=%@ minimized=%d alpha=%.2f hidden=%d bg=%@ style=%ld trait=%ld "
        @"backdrop=%@ pill=%@ selected[%@] other[%@]",
        selectedID ?: @"none", [selectedID isEqualToString:@"FEshorts"], glass.superview == receiver,
        glass.superview == receiver ? NSStringFromCGRect(glass.frame) : @"-", YTMACEBarMinimized(receiver),
        receiver.alpha, receiver.hidden, YTMACEColorText(receiver.backgroundColor),
        (long)receiver.overrideUserInterfaceStyle, (long)receiver.traitCollection.userInterfaceStyle,
        YTMACEColorText(receiver.superview.backgroundColor), YTMACEColorText(YTMACEPillColor()),
        YTMACEPivotItemColors(selected), YTMACEPivotItemColors(other)];
    static NSString *lastState;
    if ([state isEqualToString:lastState]) return;
    lastState = state;
    YTMACEDebugLog(@"tabbar", @"%@", state);
}

static void YTMACEApplyPivotBarBackgroundInner(UIView *receiver);

static void YTMACEApplyPivotBarBackground(UIView *receiver) {
    YTMACEApplyPivotBarBackgroundInner(receiver);
    YTMACELogPivotState(receiver);
}

static void YTMACEApplyPivotBarBackgroundInner(UIView *receiver) {
    if (YTMACERefreshTabTint()) {
        for (UIView *item in YTMACESortedPivotItems(receiver)) {
            YTMACERestyleSelectedTab(item);
            YTMACEApplyPivotItemPresentation(item);
        }
    }
    SEL blurSelector = NSSelectorFromString(@"blurView");
    UIView *blur = [receiver respondsToSelector:blurSelector]
        ? ((id (*)(id, SEL))objc_msgSend)(receiver, blurSelector)
        : nil;
    if (YTMACEApplyPivotBarGlass(receiver, blur)) return;
    BOOL applied = [objc_getAssociatedObject(
        receiver, YTMACEPivotBarSolidAssociation) boolValue];
    if (!YTMACEMasterEnabled() || YTMACEFrostedTabBarMode() != 2) {
        if (!applied) return;
        blur.hidden = NO;
        receiver.backgroundColor = UIColor.clearColor;
        receiver.opaque = NO;
        objc_setAssociatedObject(receiver, YTMACEPivotBarSolidAssociation,
                                 nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    UIUserInterfaceStyle style = receiver.traitCollection.userInterfaceStyle;
    if (style == UIUserInterfaceStyleUnspecified) {
        style = receiver.window.traitCollection.userInterfaceStyle;
    }
    UIColor *solid = style == UIUserInterfaceStyleDark
        ? UIColor.blackColor
        : UIColor.whiteColor;
    blur.hidden = YES;
    for (UIView *sibling in receiver.subviews) {
        if (sibling != blur && [sibling isKindOfClass:UIVisualEffectView.class]) {
            sibling.hidden = YES;
        }
    }
    receiver.backgroundColor = solid;
    receiver.opaque = YES;
    objc_setAssociatedObject(receiver, YTMACEPivotBarSolidAssociation,
                             @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void YTMACERefreshPivotBarsInView(UIView *view) {
    if ([NSStringFromClass(view.class) isEqualToString:@"YTPivotBarView"]) {
        YTMACEApplyPivotBarBackground(view);
        return;
    }
    for (UIView *subview in view.subviews) {
        YTMACERefreshPivotBarsInView(subview);
    }
}

void YTMACERefreshPivotBarBackground(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (!window.hidden) YTMACERefreshPivotBarsInView(window);
        }
    }
}

static void YTMACEPivotBarStyleColors(UIView *receiver, SEL selector) {
    if (OriginalPivotBarStyleColors != NULL) {
        ((void (*)(id, SEL))OriginalPivotBarStyleColors)(receiver, selector);
    }
    YTMACEApplyPivotBarBackground(receiver);
}

static void YTMACEPivotBarSetBackgroundStyle(UIView *receiver, SEL selector,
                                             int style) {
    if (OriginalPivotBarSetBackgroundStyle != NULL) {
        ((void (*)(id, SEL, int))OriginalPivotBarSetBackgroundStyle)(
            receiver, selector, style);
    }
    YTMACEApplyPivotBarBackground(receiver);
}

static NSString *YTMACEStartupTabToken(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id stored = [defaults objectForKey:@"YTMACE.Preference.Tabs.Startup"];
    if ([stored isKindOfClass:NSString.class]) return stored;
    NSArray<NSString *> *legacy = @[@"", @"explore", @"subscriptions",
                                    @"shorts", @"library"];
    NSInteger index = [stored respondsToSelector:@selector(integerValue)]
        ? [stored integerValue] : 0;
    NSString *token = (index > 0 && index < (NSInteger)legacy.count)
        ? legacy[(NSUInteger)index] : @"";
    [defaults setObject:token forKey:@"YTMACE.Preference.Tabs.Startup"];
    return token;
}

static NSString *YTMACEStartupPivotIdentifier(NSString *token) {
    if (token.length == 0) return nil;
    NSDictionary<NSString *, NSString *> *known = @{
        @"home": @"FEmusic_home",
        @"explore": @"FEmusic_explore",
        @"library": @"FEmusic_library_landing"
    };
    NSString *identifier = known[token];
    if (identifier.length != 0) return identifier;
    return YTMACEStartupIdentifiers[token];
}

static NSString *YTMACEWantedStartupPivot(void) {
    NSString *identifier = YTMACEStartupPivotIdentifier(YTMACEStartupTabToken());
    if (identifier.length != 0) return identifier;
    if (YTMACEMasterEnabled() &&
        [NSUserDefaults.standardUserDefaults boolForKey:@"YTMACE.Preference.Tabs.Hidden.Home"] &&
        YTMACEFirstVisiblePivot.length != 0 && ![YTMACEFirstVisiblePivot isEqualToString:@"FEmusic_home"]) {
        return YTMACEFirstVisiblePivot;
    }
    return nil;
}

static __weak id YTMACEPivotBarControllerRef;

static id YTMACEPivotControllerForView(UIView *view) {
    if (YTMACEPivotBarControllerRef != nil) return YTMACEPivotBarControllerRef;
    SEL lookup = NSSelectorFromString(@"pivotBarItemForIdentifier:");
    UIResponder *responder = view;
    while (responder != nil) {
        if ([responder respondsToSelector:lookup]) {
            YTMACEPivotBarControllerRef = responder;
            return responder;
        }
        responder = responder.nextResponder;
    }
    return nil;
}

static BOOL YTMACENavigateToPivot(id controller, NSString *identifier) {
    if (controller == nil || identifier.length == 0) return NO;
    SEL lookup = NSSelectorFromString(@"pivotBarItemForIdentifier:");
    SEL tap = NSSelectorFromString(@"didTapItemWithRenderer:");
    if (![controller respondsToSelector:lookup] ||
        ![controller respondsToSelector:tap]) {
        return NO;
    }
    id item = ((id (*)(id, SEL, id))objc_msgSend)(controller, lookup, identifier);
    if (item == nil) return NO;
    ((void (*)(id, SEL, id))objc_msgSend)(controller, tap, item);
    return YES;
}

static BOOL YTMACEStartupNavigated;

static void YTMACEApplyStartupTab(UIView *receiver) {
    if (YTMACEStartupApplied) return;
    NSString *identifier = YTMACEWantedStartupPivot();
    if (identifier.length == 0) {
        if (YTMACEFirstVisiblePivot.length != 0) YTMACEStartupApplied = YES;
        return;
    }
    static NSTimeInterval firstSeen = 0.0;
    const NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
    if (firstSeen == 0.0) firstSeen = now;
    if (now - firstSeen > 8.0) {
        YTMACEStartupApplied = YES;
        return;
    }

    id controller = YTMACEPivotControllerForView(receiver);

    id target = controller ?: receiver;
    SEL current = NSSelectorFromString(@"selectedPivotIdentifier");
    if ([target respondsToSelector:current]) {
        id selected = ((id (*)(id, SEL))objc_msgSend)(target, current);
        // Already switched to it by tapping it below: done. Running the Home
        // workaround after a real switch breaks tab switching for good.
        if (YTMACEStartupNavigated && [selected isKindOfClass:NSString.class] &&
            [selected caseInsensitiveCompare:identifier] == NSOrderedSame) {
            YTMACEStartupApplied = YES;
            return;
        }
        // Home hidden: YouTube files its launch Home page under whichever tab
        // it starts on. Point it at Home first, then switch, so that tab gets
        // its own page. Only before our first switch.
        if ([selected isKindOfClass:NSString.class] && !YTMACEStartupNavigated &&
            [NSUserDefaults.standardUserDefaults boolForKey:@"YTMACE.Preference.Tabs.Hidden.Home"]) {
            SEL selectItem = NSSelectorFromString(@"selectItemWithPivotIdentifier:");
            SEL setSelected = NSSelectorFromString(@"setSelectedPivotIdentifier:");
            if ([controller respondsToSelector:selectItem])
                ((void (*)(id, SEL, id))objc_msgSend)(controller, selectItem, @"FEwhat_to_watch");
            if ([controller respondsToSelector:setSelected])
                ((void (*)(id, SEL, id))objc_msgSend)(controller, setSelected, @"FEwhat_to_watch");
            @try {
                [controller setValue:@"FEwhat_to_watch" forKey:@"_pivotIdentifier"];
            } @catch (__unused NSException *exception) {
            }
            YTMACEStartupNavigated = YTMACENavigateToPivot(controller, identifier);
            if ([selected caseInsensitiveCompare:identifier] == NSOrderedSame || !YTMACEStartupNavigated) {
                YTMACEStartupApplied = YES;
            }
            return;
        }
        if ([selected isKindOfClass:NSString.class] &&
            [selected caseInsensitiveCompare:identifier] == NSOrderedSame) {
            YTMACEStartupApplied = YES;
            return;
        }
    }

    if (YTMACENavigateToPivot(controller, identifier)) {
        YTMACEStartupNavigated = YES;
        return;
    }

    SEL select = NSSelectorFromString(@"selectItemWithPivotIdentifier:");
    if ([target respondsToSelector:select]) {
        ((void (*)(id, SEL, id))objc_msgSend)(target, select, identifier);
    }
}

static void YTMACESetDefaultSelectedPivot(id receiver, SEL selector, id identifier) {
    NSString *wanted = YTMACEStartupPivotIdentifier(YTMACEStartupTabToken());
    if (wanted.length != 0 && !YTMACEStartupApplied) {
        YTMACEStartupNative = YES;
        identifier = wanted;
    }
    if (OriginalSetDefaultSelectedPivot != NULL) {
        ((void (*)(id, SEL, id))OriginalSetDefaultSelectedPivot)(receiver, selector,
                                                                identifier);
    }
}

static void YTMACEScheduleStartupTab(id controller) {
    if (YTMACEStartupApplied) return;
    if (YTMACEWantedStartupPivot().length == 0 && YTMACEFirstVisiblePivot.length != 0) {
        YTMACEStartupApplied = YES;
        return;
    }
    static BOOL scheduled = NO;
    if (scheduled) return;
    scheduled = YES;
    const double delay = YTMACEStartupNative ? 0.0 : 0.35;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        scheduled = NO;
        SEL pivotView = NSSelectorFromString(@"pivotBarView");
        UIView *view = [controller respondsToSelector:pivotView]
            ? ((id (*)(id, SEL))objc_msgSend)(controller, pivotView)
            : nil;
        YTMACEApplyStartupTab(view);
        if (!YTMACEStartupApplied) YTMACEScheduleStartupTab(controller);
    });
}

static void YTMACEPivotControllerAppear(id receiver, SEL selector, BOOL animated) {
    if (OriginalPivotControllerAppear != NULL) {
        ((void (*)(id, SEL, BOOL))OriginalPivotControllerAppear)(receiver, selector,
                                                                animated);
    }
    YTMACEPivotBarControllerRef = receiver;
    YTMACEScheduleStartupTab(receiver);
}

static void YTMACEPivotBarLayout(UIView *receiver, SEL selector) {
    if (OriginalPivotBarLayout != NULL) {
        ((void (*)(id, SEL))OriginalPivotBarLayout)(receiver, selector);
    }
    YTMACEHideCreateViews(receiver);
    YTMACEApplyPivotBarBackground(receiver);
}

static void YTMACEPivotItemLayout(UIView *receiver, SEL selector) {
    if (OriginalPivotItemLayout != NULL) {
        ((void (*)(id, SEL))OriginalPivotItemLayout)(receiver, selector);
    }
    YTMACEApplyPivotItemPresentation(receiver);
}


void YTMACEDuoTabsSelectionChanged(UIView *item);

static void YTMACEPivotItemSetSelected(UIView *receiver,
                                       SEL selector,
                                       BOOL selected) {
    BOOL wasSelected = [objc_getAssociatedObject(receiver, YTMACETabSelectedAssociation) boolValue];
    // Mid-drag the lens draws every tab but the one under it unselected. YouTube re-selecting a
    // tab then (a page it switched to finishing its load) is noted but drawn once the drag ends.
    BOOL draggedOut = [objc_getAssociatedObject(receiver, YTMACETabDragOutAssociation) boolValue];
    BOOL drawn = selected && !(draggedOut && !YTMACEStencilRendering);
    if (selected && !drawn) YTMACEDebugLog(@"tabbar", @"held selection mid-drag");
    if (OriginalPivotItemSetSelected != NULL) {
        ((void (*)(id, SEL, BOOL))OriginalPivotItemSetSelected)(
            receiver, selector, drawn
        );
    }
    objc_setAssociatedObject(receiver,
                             YTMACETabSelectedAssociation,
                             @(selected),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMACEApplyPivotItemPresentation(receiver);
    YTMACEDuoTabsSelectionChanged(receiver);
    if (YTMACEStencilRendering) return;
    if (selected) {
        UIView *bar = receiver.superview;
        while (bar != nil && ![NSStringFromClass(bar.class) isEqualToString:@"YTPivotBarView"]) {
            bar = bar.superview;
        }
        if (!wasSelected) YTMACESetBarMinimized(bar, NO);
        [bar setNeedsLayout];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        YTMACEApplyPivotItemPresentation(receiver);
    });
}

static void YTMACEPivotItemTraitChanged(UIView *receiver,
                                        SEL selector,
                                        UITraitCollection *previous) {
    if (OriginalPivotItemTraitChanged != NULL) {
        ((void (*)(id, SEL, id))OriginalPivotItemTraitChanged)(
            receiver, selector, previous
        );
    }
    YTMACEApplyPivotItemPresentation(receiver);
    dispatch_async(dispatch_get_main_queue(), ^{
        YTMACEApplyPivotItemPresentation(receiver);
    });
}

// The glass sits above YouTube's bottom strip (incognito, offline, sleep
// timer), so lay it out again when the strip comes or goes, or the bar moves.
static IMP OriginalSlimStatusLayout;
static IMP OriginalSlimStatusMoveToWindow;
static IMP OriginalPivotSetFrame;
static IMP OriginalPivotSetCenter;

static void YTMACERelayoutPivotBesideStrip(UIView *strip) {
    Class bar = NSClassFromString(@"YTPivotBarView");
    for (UIView *sibling in strip.superview.subviews) {
        if (bar != Nil && [sibling isKindOfClass:bar]) [sibling setNeedsLayout];
    }
}

static BOOL YTMACEHasStripBeside(UIView *bar) {
    for (UIView *sibling in bar.superview.subviews) {
        if ([NSStringFromClass(sibling.class) isEqualToString:@"YTSlimStatusBarView"]) return YES;
    }
    return NO;
}

static void YTMACESlimStatusLayout(UIView *receiver, SEL selector) {
    if (OriginalSlimStatusLayout != NULL) ((void (*)(id, SEL))OriginalSlimStatusLayout)(receiver, selector);
    YTMACERelayoutPivotBesideStrip(receiver);
}

static void YTMACESlimStatusMoveToWindow(UIView *receiver, SEL selector) {
    if (OriginalSlimStatusMoveToWindow != NULL) ((void (*)(id, SEL))OriginalSlimStatusMoveToWindow)(receiver, selector);
    YTMACERelayoutPivotBesideStrip(receiver);
}

static void YTMACEPivotSetFrame(UIView *receiver, SEL selector, CGRect frame) {
    BOOL moved = !CGRectEqualToRect(receiver.frame, frame);
    ((void (*)(id, SEL, CGRect))OriginalPivotSetFrame)(receiver, selector, frame);
    if (moved && YTMACEHasStripBeside(receiver)) [receiver setNeedsLayout];
}

static void YTMACEPivotSetCenter(UIView *receiver, SEL selector, CGPoint center) {
    BOOL moved = !CGPointEqualToPoint(receiver.center, center);
    ((void (*)(id, SEL, CGPoint))OriginalPivotSetCenter)(receiver, selector, center);
    if (moved && YTMACEHasStripBeside(receiver)) [receiver setNeedsLayout];
}


// The red dot on tabs with new content (like Subscriptions).
static IMP OriginalTabDotLayout;
static IMP OriginalTabDotSetHidden;

static BOOL YTMACETabDotsHidden(void) {
    return YTMACEFeatureEnabled(@"YTMACE.Preference.Tabs.DotsHidden");
}

static void YTMACETabDotSetHidden(UIView *receiver, SEL selector, BOOL hidden) {
    if (OriginalTabDotSetHidden != NULL) {
        ((void (*)(id, SEL, BOOL))OriginalTabDotSetHidden)(receiver, selector,
                                                           hidden || YTMACETabDotsHidden());
    }
}

static void YTMACETabDotLayout(UIView *receiver, SEL selector) {
    if (OriginalTabDotLayout != NULL) ((void (*)(id, SEL))OriginalTabDotLayout)(receiver, selector);
    if (YTMACETabDotsHidden() && !receiver.hidden) receiver.hidden = YES;
}

void YTMACEInstallTabBarHooks(void) {
    YTMACEInstallInstanceHook(@"YTAppReelWatchRootViewController", @"viewWillAppear:",
                              (IMP)YTMACEReelRootWillAppear, &OriginalReelRootWillAppear);
    YTMACEInstallInstanceHook(@"YTAppReelWatchRootViewController", @"viewDidDisappear:",
                              (IMP)YTMACEReelRootDidDisappear, &OriginalReelRootDidDisappear);
    YTMACEInstallInstanceHook(@"YTSlimStatusBarView", @"layoutSubviews",
                              (IMP)YTMACESlimStatusLayout, &OriginalSlimStatusLayout);
    YTMACEInstallInstanceHook(@"YTSlimStatusBarView", @"didMoveToWindow",
                              (IMP)YTMACESlimStatusMoveToWindow, &OriginalSlimStatusMoveToWindow);
    YTMACEInstallInstanceHook(@"YTPivotBarView", @"setFrame:",
                              (IMP)YTMACEPivotSetFrame, &OriginalPivotSetFrame);
    YTMACEInstallInstanceHook(@"YTPivotBarView", @"setCenter:",
                              (IMP)YTMACEPivotSetCenter, &OriginalPivotSetCenter);
    YTMACERefreshTabTint();
    YTMACEInstallClassHook(@"YTFloatingBarExperiment",
                           @"isIconsOnly",
                           (IMP)YTMACEIsIconsOnly,
                           &OriginalIsIconsOnly);
    YTMACEInstallInstanceHook(@"YTPivotBarItemView",
                              @"iconTintColorSelected",
                              (IMP)YTMACEIconTintSelected,
                              &OriginalIconTintSelected);
    YTMACEInstallInstanceHook(@"UILabel",
                              @"setTextColor:",
                              (IMP)YTMACEPivotLabelSetTextColor,
                              &OriginalPivotLabelSetTextColor);
    YTMACEInstallInstanceHook(@"UILabel",
                              @"setHidden:",
                              (IMP)YTMACEPivotLabelSetHidden,
                              &OriginalPivotLabelSetHidden);
    YTMACEInstallInstanceHook(@"UILabel",
                              @"setAlpha:",
                              (IMP)YTMACEPivotLabelSetAlpha,
                              &OriginalPivotLabelSetAlpha);
    YTMACEInstallInstanceHook(@"YTQTMButton",
                              @"layoutSubviews",
                              (IMP)YTMACEPivotButtonLayout,
                              &OriginalPivotButtonLayout);
    YTMACEInstallInstanceHook(@"YTPivotBarView",
                              @"setRenderer:",
                              (IMP)YTMACESetPivotRenderer,
                              &OriginalSetPivotRenderer);
    Method floatingSetter = class_getInstanceMethod(NSClassFromString(@"YTFloatingPivotBarView"),
                                                    @selector(setRenderer:));
    const char *floatingTypes = floatingSetter != NULL ? method_getTypeEncoding(floatingSetter) : NULL;
    BOOL floatingHooked = floatingTypes != NULL && strncmp(floatingTypes, "v24@0:8@16", 10) == 0 &&
        YTMACEInstallInstanceHook(@"YTFloatingPivotBarView", @"setRenderer:",
                                  (IMP)YTMACESetPivotRenderer, &OriginalSetFloatingPivotRenderer);
    YTMACEDownloadLog(@"tabbar", @"floating bar hook=%d types=%s", floatingHooked, floatingTypes ?: "-");
    YTMACEInstallInstanceHook(@"YTPivotBarItemView",
                              @"layoutSubviews",
                              (IMP)YTMACEPivotItemLayout,
                              &OriginalPivotItemLayout);
    YTMACEInstallInstanceHook(@"YTPivotBarItemView",
                              @"setSelected:",
                              (IMP)YTMACEPivotItemSetSelected,
                              &OriginalPivotItemSetSelected);
    YTMACEInstallInstanceHook(@"YTPivotBarIndicatorView", @"layoutSubviews",
                              (IMP)YTMACETabDotLayout, &OriginalTabDotLayout);
    YTMACEInstallInstanceHook(@"YTPivotBarIndicatorView", @"setHidden:",
                              (IMP)YTMACETabDotSetHidden, &OriginalTabDotSetHidden);
    YTMACEInstallInstanceHook(@"YTPivotBarItemView",
                              @"traitCollectionDidChange:",
                              (IMP)YTMACEPivotItemTraitChanged,
                              &OriginalPivotItemTraitChanged);
    YTMACEInstallInstanceHook(@"YTPivotBarView",
                              @"layoutSubviews",
                              (IMP)YTMACEPivotBarLayout,
                              &OriginalPivotBarLayout);
    YTMACEInstallInstanceHook(@"YTPivotBarView",
                              @"pointInside:withEvent:",
                              (IMP)YTMACEPivotBarPointInside,
                              &OriginalPivotBarPointInside);
    if (YTMACETabBarOwnGlass() && YTMACELiquidGlassAvailable()) {
        YTMACEInstallInstanceHook(@"UIScrollView",
                                  @"setContentOffset:",
                                  (IMP)YTMACEScrollSetContentOffset,
                                  &OriginalScrollSetContentOffset);
        YTMACEInstallInstanceHook(@"YTScrollableNavigationController",
                                  @"hidePivotBarOnScroll",
                                  (IMP)YTMACEHidePivotBarOnScroll,
                                  &OriginalHidePivotBarOnScroll);
        YTMACEInstallInstanceHook(@"YTScrollableNavigationController",
                                  @"updatePivotBarVisibilityForScrollView:contentOffsetY:isAtBottom:",
                                  (IMP)YTMACEUpdatePivotBarVisibility,
                                  &OriginalUpdatePivotBarVisibility);
        YTMACEInstallInstanceHook(@"YTSearchResultsViewController",
                                  @"optOutOfFrostedPivotBar",
                                  (IMP)YTMACESearchOptOutFrostedPivot,
                                  &OriginalSearchOptOutFrostedPivot);
    }
    YTMACEInstallInstanceHook(@"YTPivotBarViewController",
                              @"isFrostedPivotBarPermitted",
                              (IMP)YTMACEFrostedPermitted,
                              &OriginalFrostedPermitted);
    YTMACEInstallInstanceHook(@"YTPivotBarView",
                              @"hitTest:withEvent:",
                              (IMP)YTMACEPivotBarHitTest,
                              &OriginalPivotBarHitTest);
    YTMACEInstallInstanceHook(@"YTPivotBarViewController",
                              @"viewDidAppear:",
                              (IMP)YTMACEPivotControllerAppear,
                              &OriginalPivotControllerAppear);
    YTMACEInstallInstanceHook(@"YTAppPivotBarController",
                              @"setDefaultSelectedPivotIdentifier:",
                              (IMP)YTMACESetDefaultSelectedPivot,
                              &OriginalSetDefaultSelectedPivot);
    YTMACEInstallInstanceHook(@"YTPivotBarView",
                              @"styleBackgroundColors",
                              (IMP)YTMACEPivotBarStyleColors,
                              &OriginalPivotBarStyleColors);
    YTMACEInstallInstanceHook(@"YTPivotBarView",
                              @"setBackgroundStyle:",
                              (IMP)YTMACEPivotBarSetBackgroundStyle,
                              &OriginalPivotBarSetBackgroundStyle);
    YTMACEInstallInstanceHook(@"YTAppViewController",
                              @"viewDidLoad",
                              (IMP)YTMACEAppViewDidLoad,
                              &OriginalAppViewDidLoad);
    YTMACEInstallInstanceHook(@"YTBrowseViewController",
                              @"viewDidLoad",
                              (IMP)YTMACEBrowseViewDidLoad,
                              &OriginalBrowseViewDidLoad);
    YTMACEInstallInstanceHook(@"YTBrowseResponseViewController",
                              @"viewDidLoad",
                              (IMP)YTMACEBrowseResponseViewDidLoad,
                              &OriginalBrowseResponseViewDidLoad);
    YTMACEInstallInstanceHook(@"YTWrapperFlatViewController",
                              @"viewDidLoad",
                              (IMP)YTMACEWrapperViewDidLoad,
                              &OriginalWrapperViewDidLoad);
}
