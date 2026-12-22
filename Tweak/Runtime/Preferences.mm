#import "Preferences.h"
#import "Localization.h"
#import "../Features/Downloads/SABRDownloader.h"

#import <UIKit/UIKit.h>

NSString * const YTMACEMasterEnabledKey = @"YTMACE.Preference.Enabled";
NSString * const YTMACEOLEDKey = @"YTMACE.Preference.Appearance.OLED";
NSString * const YTMACENoAdsKey = @"YTMACE.Preference.Ads.Blocking";
NSString * const YTMACESponsorBlockKey = @"YTMACE.Preference.SponsorBlock.Enabled";
NSString * const YTMACEDownloadKey = @"YTMACE.Preference.Downloads.Enabled";
NSString * const YTMACEBackgroundPlaybackKey = @"YTMACE.Preference.Playback.BackgroundAudio";
NSString * const YTMACEPiPKey = @"YTMACE.Preference.Player.PiP";
NSString * const YTMACEPiPButtonOnlyKey = @"YTMACE.Preference.Player.PiPButtonOnly";
NSString * const YTMACEFullscreenOrientationKey = @"YTMACE.Preference.Player.FullscreenOrientation";
NSString * const YTMACESpeedKey = @"YTMACE.Preference.Player.SpeedControls";
NSString * const YTMACELoopKey = @"YTMACE.Preference.Player.Loop";
NSString * const YTMACESleepTimerKey = @"YTMACE.Preference.Player.SleepTimer";
NSString * const YTMACEPreferencesDidChangeNotification =
    @"YTMACEPreferencesDidChangeNotification";

static NSUserDefaults *YTMACEDefaults(void) {
    return NSUserDefaults.standardUserDefaults;
}

static void YTMACEAnnouncePreferenceChange(NSString *key) {
    if (key.length == 0) return;
    if ([key isEqualToString:@"YTMACE.Preference.Language"]) {
        YTMACEResetLocalizationCache();
    }
    void (^post)(void) = ^{
        [NSNotificationCenter.defaultCenter
            postNotificationName:YTMACEPreferencesDidChangeNotification
                          object:nil
                        userInfo:@{@"key": key}];
    };
    if (NSThread.isMainThread) {
        post();
    } else {
        dispatch_async(dispatch_get_main_queue(), post);
    }
}

void YTMACERegisterDefaults(void) {
    id legacyBrightnessSide = [YTMACEDefaults()
        objectForKey:@"YTMACE.Preference.Gestures.BrightnessSide"];
    id legacyVolumeSide = [YTMACEDefaults()
        objectForKey:@"YTMACE.Preference.Gestures.VolumeSide"];
    BOOL hasLeftAction = [YTMACEDefaults()
        objectForKey:@"YTMACE.Preference.Gestures.LeftAction"] != nil;
    BOOL hasRightAction = [YTMACEDefaults()
        objectForKey:@"YTMACE.Preference.Gestures.RightAction"] != nil;
    id legacyDownloadButton = [YTMACEDefaults()
        objectForKey:@"YTMACE.Preference.Downloads.Enabled"];
    BOOL hasPlacement = [YTMACEDefaults()
        objectForKey:@"YTMACE.Preference.Downloads.Placement"] != nil;
    [YTMACEDefaults() registerDefaults:@{
        YTMACEMasterEnabledKey: @YES,
        YTMACENoAdsKey: @YES,
        @"YTMACE.Preference.Tabs.DuoNativeBar": @NO,
        @"YTMACE.Preference.Music.DuoLayout": @YES,
        @"YTMACE.Preference.Music.SaveCover": @NO,
        @"YTMACE.Preference.Music.TranslateLyrics": @NO,
        // Music's Upgrade tab only sells Premium; hidden unless turned back on.
        @"YTMACE.Preference.Tabs.Hidden.Upgrade": @YES,
        @"YTMACE.Preference.Player.DuoDeskSplit": @NO,
        @"YTMACE.Preference.Player.DuoStatusBarHidden": @NO,
        YTMACEOLEDKey: @NO,
        YTMACEDownloadKey: @NO,
        YTMACEBackgroundPlaybackKey: @YES,
        YTMACEPiPKey: @NO,
        YTMACEPiPButtonOnlyKey: @NO,
        YTMACESpeedKey: @NO,
        YTMACELoopKey: @NO,
        @"YTMACE.Preference.Player.QualityButton": @NO,
        @"YTMACE.Preference.Player.QualityButtonStyle": @0,
        @"YTMACE.Preference.Playback.YouThereDisabled": @NO,
        @"YTMACE.Preference.Playback.BlockHeartbeat": @NO,
        @"YTMACE.Preference.Player.AutoFullscreen": @NO,
        @"YTMACE.Preference.Player.AutoFullscreenDuoOpenOnly": @NO,
        @"YTMACE.Preference.Player.FullscreenOnUnfold": @NO,
        YTMACEFullscreenOrientationKey: @(YTMACEFullscreenOrientationNeither),
        @"YTMACE.Preference.Player.ExitFullscreenAtEnd": @NO,
        @"YTMACE.Preference.Player.NotchSafeVideo": @NO,
        @"YTMACE.Preference.Player.DuoAvoidCameraHole": @NO,
        @"YTMACE.Preference.Player.AmbientDisabled": @NO,
        @"YTMACE.Preference.Feed.AISummariesHidden": @NO,
        @"YTMACE.Preference.Gestures.SwipeToSeek": @NO,
        @"YTMACE.Preference.Gestures.SwipeSeekRange": @90,
        @"YTMACE.Preference.Gestures.SwipeSeekWholeLimit": @0,
        @"YTMACE.Preference.Playback.CustomDoubleTap": @NO,
        @"YTMACE.Preference.Playback.TapToSeek": @NO,
        @"YTMACE.Preference.Sharing.NativeSheet": @NO,
        @"YTMACE.Preference.Playback.OpenPaused": @NO,
        @"YTMACE.Preference.Playback.Transcript": @NO,
        @"YTMACE.Preference.Downloads.Subtitles": @NO,
        @"YTMACE.Preference.Playback.CaptionLanguage": @"",
        @"YTMACE.Preference.Shorts.PinchFullscreen": @NO,
        @"YTMACE.Preference.Shorts.RemixHidden": @NO,
        @"YTMACE.Preference.Shorts.ShareHidden": @NO,
        @"YTMACE.Preference.Shorts.SaveHidden": @NO,
        @"YTMACE.Preference.Downloads.PlaylistEnabled": @NO,
        // Music: downloads from the ⋯ menu and the Download button, on by default.
        @"YTMACE.Preference.Downloads.Placement": @2,
        @"YTMACE.Preference.Shorts.CommentsHidden": @NO,
        @"YTMACE.Preference.Shorts.LikeHidden": @NO,
        @"YTMACE.Preference.Shorts.SoundHidden": @NO,
        @"YTMACE.Preference.Shorts.AskHidden": @NO,
        @"YTMACE.Preference.Shorts.LensHidden": @NO,
        @"YTMACE.Preference.Shorts.LiveHidden": @NO,
        @"YTMACE.Preference.Shorts.PostsHidden": @NO,
        @"YTMACE.Preference.Shorts.DownloadPosition": @0,
        @"YTMACE.Preference.Overlay.ProductsHidden": @NO,
        @"YTMACE.Preference.Player.HoldSpeedSwipe": @NO,
        @"YTMACE.Preference.Shorts.AutoScrollWaitForComments": @NO,
        @"YTMACE.Preference.Overlay.MoreVideosHidden": @NO,
        @"YTMACE.Preference.Fullscreen.LikeHidden": @NO,
        @"YTMACE.Preference.Fullscreen.DislikeHidden": @NO,
        @"YTMACE.Preference.Fullscreen.CommentsHidden": @NO,
        @"YTMACE.Preference.Fullscreen.SaveHidden": @NO,
        @"YTMACE.Preference.Fullscreen.ShareHidden": @NO,
        @"YTMACE.Preference.Fullscreen.AskHidden": @NO,
        @"YTMACE.Preference.Fullscreen.OverflowHidden": @NO,
        @"YTMACE.Preference.Feed.CommunityPostsHidden": @NO,
        @"YTMACE.Preference.Feed.ChannelPostsKept": @NO,
        @"YTMACE.Preference.Feed.HorizontalShelvesHidden": @NO,
        @"YTMACE.Preference.Feed.MixesHidden": @NO,
        @"YTMACE.Preference.Feed.HomeLiveHidden": @NO,
        @"YTMACE.Preference.Feed.PlayablesHidden": @NO,
        @"YTMACE.Preference.Navigation.MessagesHidden": @NO,
        @"YTMACE.Preference.Navigation.HoldSearchOpenLink": @NO,
        @"YTMACE.Preference.ActionBar.LikeHidden": @NO,
        @"YTMACE.Preference.ActionBar.DislikeHidden": @NO,
        @"YTMACE.Preference.ActionBar.ReturnDislike": @NO,
        @"YTMACE.Preference.ActionBar.ReturnDislikeVotes": @NO,
        @"YTMACE.Preference.Shorts.DislikeCount": @NO,
        @"YTMACE.Preference.ActionBar.ShareHidden": @NO,
        @"YTMACE.Preference.ActionBar.DownloadHidden": @NO,
        @"YTMACE.Preference.ActionBar.SaveHidden": @NO,
        @"YTMACE.Preference.ActionBar.ClipHidden": @NO,
        @"YTMACE.Preference.ActionBar.RemixHidden": @NO,
        @"YTMACE.Preference.ActionBar.ThanksHidden": @NO,
        @"YTMACE.Preference.ActionBar.HypeHidden": @NO,
        @"YTMACE.Preference.ActionBar.ReportHidden": @NO,
        @"YTMACE.Preference.ActionBar.AskHidden": @NO,
        @"YTMACE.Preference.ActionBar.OverflowHidden": @NO,
        @"YTMACE.Preference.Overlay.FullscreenActionsHidden": @NO,
        @"YTMACE.Preference.Player.HoldSpeedEnabled": @NO,
        @"YTMACE.Preference.Player.HoldSpeedRate": @2.0,
        @"YTMACE.Preference.Gestures.LandscapeOnly": @NO,
        @"YTMACE.Preference.Profiles.Preview": @YES,
        @"YTMACE.Preference.Posts.SaveImage": @YES,
        @"YTMACE.Preference.Downloads.SaveLocation": @0,
        @"YTMACE.Preference.Appearance.LaunchAnimationDisabled": @NO,
        @"YTMACE.Preference.Appearance.ClassicFont": @NO,
        @"YTMACE.Preference.Overlay.CommentGIFsHidden": @NO,
        @"YTMACE.Preference.Player.StartRate": @0,
        @"YTMACE.Preference.Player.CustomRate": @1.5,
        @"YTMACE.Preference.Playback.DoubleTapSeconds": @10.0,
        @"YTMACE.Preference.Gestures.HoldSeekSeconds": @10.0,
        @"YTMACE.Preference.Gestures.VolumeSide": @2,
        @"YTMACE.Preference.Gestures.BrightnessSide": @2,
        @"YTMACE.Preference.Gestures.Enabled": @NO,
        @"YTMACE.Preference.Gestures.ActivationArea": @20.0,
        @"YTMACE.Preference.Gestures.LeftAction": @0,
        @"YTMACE.Preference.Gestures.RightAction": @0,
        @"YTMACE.Preference.Gestures.HUDEnabled": @YES,
        @"YTMACE.Preference.Gestures.HUDSize": @1,
        @"YTMACE.Preference.Gestures.HUDPosition": @0,
        @"YTMACE.Preference.Tabs.Startup": @"",
        @"YTMACE.Preference.Feed.HomeTabsHidden": @NO,
        @"YTMACE.Preference.Shorts.LimitEnabled": @NO,
        @"YTMACE.Preference.Shorts.FeedHidden": @NO,
        @"YTMACE.Preference.Shorts.HomeKept": @NO,
        @"YTMACE.Preference.Shorts.SubscriptionsKept": @NO,
        @"YTMACE.Preference.Shorts.SearchKept": @NO,
        @"YTMACE.Preference.Shorts.ChannelsKept": @NO,
        @"YTMACE.Preference.Playback.HLSMode": @NO,
        @"YTMACE.Preference.Playback.Fix": @NO,
        @"YTMACE.Preference.Shorts.LimitCount": @20,
        @"YTMACE.Preference.Tabs.FrostedHidden": @NO,
        @"YTMACE.Preference.Tabs.GlassMinimize": @NO,
        @"YTMACE.Preference.Tabs.SelectedTint": @0,
        @"YTMACE.Preference.Glass.Menus": @NO,
        @"YTMACE.Preference.Glass.Notices": @NO,
        @"YTMACE.Preference.Glass.Player": @NO,
        @"YTMACE.Preference.Playback.WiFiQuality": @0,
        @"YTMACE.Preference.Playback.CellularQuality": @0,
        @"YTMACE.Preference.Playback.AirPlayWiFiQuality": @(-1),
        @"YTMACE.Preference.Playback.AirPlayCellularQuality": @(-1),
        @"YTMACE.Preference.Playback.LowPowerQuality": @(-1),
        @"YTMACE.Preference.SponsorBlock.Mode": @0,
        @"YTMACE.Preference.SponsorBlock.SkipAlertSeconds": @4.0,
        @"YTMACE.Preference.SponsorBlock.UnskipAlertSeconds": @4.0,
        @"YTMACE.Preference.Downloads.ClearOnStartup": @NO,
        @"YTMACE.Preference.Tabs.Hidden.Create": @YES,
        @"YTMACE.Preference.Tabs.Hidden.Music": @YES,
        @"YTMACE.Preference.Tabs.Hidden.Live": @YES,
        @"YTMACE.Preference.Tabs.Hidden.Gaming": @YES,
        @"YTMACE.Preference.Tabs.Hidden.News": @YES,
        @"YTMACE.Preference.Tabs.Hidden.Posts": @YES,
        @"YTMACE.Preference.Tabs.Hidden.Sports": @YES,
        @"YTMACE.Preference.Tabs.Hidden.Learning": @YES,
        @"YTMACE.Preference.Tabs.Hidden.Fashion": @YES,
        @"YTMACE.Preference.Tabs.Hidden.Playlists": @YES,
        @"YTMACE.Preference.Tabs.Hidden.History": @YES,
        @"YTMACE.Preference.Tabs.Hidden.Notifs": @YES,
        @"YTMACE.Preference.Tabs.Hidden.WatchLater": @YES,
        @"YTMACE.Preference.Tabs.Hidden.CustomPlaylist": @YES,
        @"YTMACE.Preference.Tabs.Order": @[@"home", @"samples", @"explore", @"search", @"library", @"upgrade"]
    }];
    if (!hasPlacement && [legacyDownloadButton boolValue]) {
        [YTMACEDefaults() setInteger:1
                              forKey:@"YTMACE.Preference.Downloads.Placement"];
    }
    if ((!hasLeftAction || !hasRightAction) &&
        (legacyBrightnessSide != nil || legacyVolumeSide != nil)) {
        NSInteger brightness = legacyBrightnessSide != nil
            ? [legacyBrightnessSide integerValue] : 2;
        NSInteger volume = legacyVolumeSide != nil
            ? [legacyVolumeSide integerValue] : 2;
        BOOL leftBrightness = brightness == 1;
        BOOL rightBrightness = brightness == 0;
        BOOL leftVolume = volume == 1 || volume == 3;
        BOOL rightVolume = volume == 0 || volume == 3;
        NSInteger leftAction = leftBrightness && leftVolume
            ? 3 : (leftVolume ? 2 : (leftBrightness ? 1 : 0));
        NSInteger rightAction = rightBrightness && rightVolume
            ? 3 : (rightVolume ? 2 : (rightBrightness ? 1 : 0));
        if (!hasLeftAction) {
            [YTMACEDefaults() setInteger:leftAction
                                  forKey:@"YTMACE.Preference.Gestures.LeftAction"];
        }
        if (!hasRightAction) {
            [YTMACEDefaults() setInteger:rightAction
                                   forKey:@"YTMACE.Preference.Gestures.RightAction"];
        }
    }
    [YTMACEDefaults() setBool:YES forKey:YTMACEMasterEnabledKey];
    if ([YTMACEDefaults() objectForKey:@"YTMACE.Preference.Shorts.ProductsHidden"] != nil) {
        if ([YTMACEDefaults() boolForKey:@"YTMACE.Preference.Shorts.ProductsHidden"]) {
            [YTMACEDefaults() setBool:YES
                               forKey:@"YTMACE.Preference.Overlay.ProductsHidden"];
        }
        [YTMACEDefaults() removeObjectForKey:@"YTMACE.Preference.Shorts.ProductsHidden"];
    }
    if ([YTMACEDefaults() boolForKey:@"YTMACE.Preference.Downloads.ClearOnStartup"]) {
        NSDate *lastClear = [YTMACEDefaults() objectForKey:@"YTMACE.Preference.Downloads.LastCacheClear"];
        if (![lastClear isKindOfClass:NSDate.class] ||
            -lastClear.timeIntervalSinceNow >= 86400.0) {
            NSURL *cache = [YTMACEApplicationSupportDirectory()
                URLByAppendingPathComponent:@"Cache"
                                isDirectory:YES];
            [NSFileManager.defaultManager removeItemAtURL:cache error:nil];
            YTMACEPurgeSystemCaches();
            [YTMACEDefaults() setObject:NSDate.date
                                 forKey:@"YTMACE.Preference.Downloads.LastCacheClear"];
        }
    }
    YTMACEPurgeDownloadScratch(NO);
}

NSInteger YTMACEDownloadPlacement(void) {
    return [YTMACEDefaults() integerForKey:@"YTMACE.Preference.Downloads.Placement"];
}

BOOL YTMACEDownloadsEnabled(void) {
    return YTMACEDownloadPlacement() != 0;
}

BOOL YTMACEMasterEnabled(void) {
    return YES;
}

BOOL YTMACEFeatureEnabled(NSString *key) {
    if (!YTMACEMasterEnabled() || key.length == 0) {
        return NO;
    }
    return [YTMACEDefaults() boolForKey:key];
}

BOOL YTMACEOLEDActive(UITraitCollection *traits) {
    if (!YTMACEFeatureEnabled(YTMACEOLEDKey)) {
        return NO;
    }
    UITraitCollection *current = traits;
    if (current == nil) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class] ||
                scene.activationState != UISceneActivationStateForegroundActive) continue;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                if (window.isKeyWindow) {
                    current = window.traitCollection;
                    break;
                }
            }
            if (current != nil) break;
        }
    }
    current = current ?: UIScreen.mainScreen.traitCollection;
    return current.userInterfaceStyle == UIUserInterfaceStyleDark;
}

UIColor *YTMACEInterfaceBackgroundColor(UITraitCollection *traits) {
    if (YTMACEOLEDActive(traits)) return UIColor.blackColor;
    UIUserInterfaceStyle style = traits.userInterfaceStyle;
    if (style == UIUserInterfaceStyleUnspecified) {
        style = UIScreen.mainScreen.traitCollection.userInterfaceStyle;
    }
    return style == UIUserInterfaceStyleDark
        ? [UIColor colorWithWhite:0.075 alpha:1.0]
        : UIColor.whiteColor;
}

UIColor *YTMACEInterfaceSurfaceColor(UITraitCollection *traits) {
    if (YTMACEOLEDActive(traits)) {
        return UIColor.blackColor;
    }
    UIUserInterfaceStyle style = traits.userInterfaceStyle;
    if (style == UIUserInterfaceStyleUnspecified) {
        style = UIScreen.mainScreen.traitCollection.userInterfaceStyle;
    }
    return style == UIUserInterfaceStyleDark
        ? [UIColor colorWithWhite:0.16 alpha:1.0]
        : [UIColor colorWithWhite:0.95 alpha:1.0];
}

BOOL YTMACESponsorBlockEnabled(void) {
    if (!YTMACEMasterEnabled()) {
        return NO;
    }

    return [YTMACEDefaults() boolForKey:YTMACESponsorBlockKey];
}

void YTMACESetPreference(NSString *key, BOOL enabled) {
    if (key.length == 0) {
        return;
    }

    if ([key isEqualToString:YTMACEMasterEnabledKey]) {
        [YTMACEDefaults() setBool:YES forKey:key];
        YTMACEAnnouncePreferenceChange(key);
        return;
    }
    [YTMACEDefaults() setBool:enabled forKey:key];
    YTMACEAnnouncePreferenceChange(key);
}

id YTMACEPreferenceObject(NSString *key) {
    if (key.length == 0) {
        return nil;
    }
    return [YTMACEDefaults() objectForKey:key];
}

void YTMACESetPreferenceObject(NSString *key, id value) {
    if (key.length == 0) {
        return;
    }
    if (value == nil) {
        [YTMACEDefaults() removeObjectForKey:key];
    } else {
        [YTMACEDefaults() setObject:value forKey:key];
    }
    YTMACEAnnouncePreferenceChange(key);
}

static NSString *YTMACERelativeStoragePath(NSURL *URL, NSURL *baseURL) {
    NSString *path = URL.URLByResolvingSymlinksInPath.path.stringByStandardizingPath;
    NSString *base = baseURL.URLByResolvingSymlinksInPath.path.stringByStandardizingPath;
    NSString *prefix = [base stringByAppendingString:@"/"];
    if (![path hasPrefix:prefix]) return nil;
    return [path substringFromIndex:prefix.length];
}

static void YTMACERepairDownloads(NSURL *root) {
    NSFileManager *manager = NSFileManager.defaultManager;
    NSURL *downloads = [root URLByAppendingPathComponent:@"Downloads" isDirectory:YES];
    NSArray<NSURL *> *items = [[manager enumeratorAtURL:downloads
        includingPropertiesForKeys:@[NSURLIsDirectoryKey]
                           options:0 errorHandler:nil] allObjects];
    for (NSURL *source in items) {
        NSNumber *directory = nil;
        [source getResourceValue:&directory forKey:NSURLIsDirectoryKey error:nil];
        if (directory.boolValue) continue;
        NSString *relative = YTMACERelativeStoragePath(source, downloads);
        NSArray<NSString *> *components = relative.pathComponents;
        NSUInteger categoryIndex = NSNotFound;
        NSString *category = nil;
        for (NSUInteger index = 0; index < components.count; index++) {
            for (NSString *candidate in @[@"Video", @"Audio", @"Shorts"]) {
                if ([components[index] caseInsensitiveCompare:candidate] == NSOrderedSame) {
                    categoryIndex = index;
                    category = candidate;
                    break;
                }
            }
            if (categoryIndex != NSNotFound) break;
        }
        if (categoryIndex == NSNotFound || categoryIndex + 1 >= components.count) continue;
        NSURL *target = [downloads URLByAppendingPathComponent:category isDirectory:YES];
        for (NSUInteger index = categoryIndex + 1; index < components.count; index++) {
            target = [target URLByAppendingPathComponent:components[index]];
        }
        if ([source.URLByResolvingSymlinksInPath.path
                isEqualToString:target.URLByResolvingSymlinksInPath.path]) continue;
        [manager createDirectoryAtURL:target.URLByDeletingLastPathComponent
          withIntermediateDirectories:YES attributes:nil error:nil];
        if ([manager fileExistsAtPath:target.path]) {
            [manager removeItemAtURL:source error:nil];
        } else {
            [manager moveItemAtURL:source toURL:target error:nil];
        }
    }
    for (NSString *name in @[@"Downloads", @"ownloads"]) {
        [manager removeItemAtURL:[downloads URLByAppendingPathComponent:name isDirectory:YES]
                           error:nil];
    }
}

NSUInteger YTMACEPurgeSystemCaches(void) {
    NSFileManager *manager = NSFileManager.defaultManager;
    NSArray<NSURL *> *roots = [manager URLsForDirectory:NSCachesDirectory
                                             inDomains:NSUserDomainMask];
    NSUInteger freed = 0;
    for (NSURL *root in roots) {
        NSArray<NSURL *> *entries = [manager contentsOfDirectoryAtURL:root
            includingPropertiesForKeys:@[NSURLTotalFileAllocatedSizeKey]
                               options:0 error:nil];
        for (NSURL *entry in entries) {
            NSDirectoryEnumerator *walker = [manager enumeratorAtURL:entry
                includingPropertiesForKeys:@[NSURLTotalFileAllocatedSizeKey]
                                   options:0 errorHandler:nil];
            NSNumber *own = nil;
            [entry getResourceValue:&own forKey:NSURLTotalFileAllocatedSizeKey
                              error:nil];
            freed += own.unsignedIntegerValue;
            for (NSURL *child in walker) {
                NSNumber *size = nil;
                [child getResourceValue:&size
                                 forKey:NSURLTotalFileAllocatedSizeKey error:nil];
                freed += size.unsignedIntegerValue;
            }
            [manager removeItemAtURL:entry error:nil];
        }
    }
    return freed;
}

NSURL *YTMACEApplicationSupportDirectory(void) {
    NSFileManager *manager = NSFileManager.defaultManager;
    NSURL *documents = [manager URLsForDirectory:NSDocumentDirectory
                                        inDomains:NSUserDomainMask].firstObject;
    NSURL *directory = [documents URLByAppendingPathComponent:@"YTMACE"
                                                   isDirectory:YES];
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURL *support = [manager URLsForDirectory:NSApplicationSupportDirectory
                                         inDomains:NSUserDomainMask].firstObject;
        NSURL *legacy = [support URLByAppendingPathComponent:@"YTMACE"
                                                  isDirectory:YES];
        BOOL targetExists = [manager fileExistsAtPath:directory.path];
        if (!targetExists && [manager fileExistsAtPath:legacy.path]) {
            [manager moveItemAtURL:legacy toURL:directory error:nil];
        }
        [manager createDirectoryAtURL:directory
          withIntermediateDirectories:YES
                           attributes:nil
                                error:nil];
        if ([manager fileExistsAtPath:legacy.path]) {
            NSDirectoryEnumerator<NSURL *> *items = [manager
                enumeratorAtURL:legacy
     includingPropertiesForKeys:@[NSURLIsDirectoryKey]
                        options:0
                   errorHandler:nil];
            for (NSURL *source in items) {
                NSString *relative = YTMACERelativeStoragePath(source, legacy);
                if (relative.length == 0) continue;
                NSURL *destination = [directory URLByAppendingPathComponent:relative];
                NSNumber *isDirectory = nil;
                [source getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:nil];
                if (isDirectory.boolValue) {
                    [manager createDirectoryAtURL:destination
                      withIntermediateDirectories:YES attributes:nil error:nil];
                } else if (![manager fileExistsAtPath:destination.path]) {
                    [manager createDirectoryAtURL:destination.URLByDeletingLastPathComponent
                      withIntermediateDirectories:YES attributes:nil error:nil];
                    [manager moveItemAtURL:source toURL:destination error:nil];
                }
            }
            [manager removeItemAtURL:legacy error:nil];
        }
        YTMACERepairDownloads(directory);
    });
    return directory;
}
