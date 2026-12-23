#import "../../YTMACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadLog.h"

#import <objc/runtime.h>
#import <objc/message.h>
#import <UIKit/UIKit.h>
#import <MediaPlayer/MediaPlayer.h>
#import <dlfcn.h>

// Background play for free accounts. Selectors are from YouTube Music 9.49.

static BOOL YTMACEMusicBackground(void) {
    return YTMACEFeatureEnabled(YTMACEBackgroundPlaybackKey);
}

// Picture in picture for video mode, using Music's own PiP controller.
static BOOL YTMACEMusicPiP(void) {
    return YTMACEFeatureEnabled(@"YTMACE.Preference.Music.PiP");
}

static BOOL YTMACEMusicPrompts(void) {
    return YTMACEFeatureEnabled(@"YTMACE.Preference.Ads.PremiumPromosHidden");
}

#define YTMACE_BOOL_GETTER(name, gate)                                      \
    static IMP Original##name;                                              \
    static BOOL YTMACE##name(id self, SEL _cmd) {                           \
        if (gate()) return YES;                                             \
        return Original##name != NULL && ((BOOL (*)(id, SEL))Original##name)(self, _cmd); \
    }

#define YTMACE_NIL_GETTER(name, gate)                                       \
    static IMP Original##name;                                              \
    static id YTMACE##name(id self, SEL _cmd) {                             \
        if (gate()) return nil;                                             \
        return Original##name != NULL ? ((id (*)(id, SEL))Original##name)(self, _cmd) : nil; \
    }

#define YTMACE_VOID_SKIP(name, gate)                                        \
    static IMP Original##name;                                              \
    static void YTMACE##name(id self, SEL _cmd) {                           \
        if (gate()) return;                                                 \
        if (Original##name != NULL) ((void (*)(id, SEL))Original##name)(self, _cmd); \
    }

YTMACE_BOOL_GETTER(StatusPlayable, YTMACEMusicBackground)
YTMACE_BOOL_GETTER(DataPlayable, YTMACEMusicBackground)
YTMACE_BOOL_GETTER(MetadataBackground, YTMACEMusicBackground)
YTMACE_BOOL_GETTER(LocalBackgroundable, YTMACEMusicBackground)
YTMACE_BOOL_GETTER(RendererBackgroundable, YTMACEMusicBackground)
YTMACE_VOID_SKIP(PauseIneligible, YTMACEMusicBackground)
YTMACE_VOID_SKIP(SkipIneligible, YTMACEMusicBackground)
YTMACE_VOID_SKIP(MaybeStopBackground, YTMACEMusicBackground)
YTMACE_VOID_SKIP(ScheduleUpsellNotification, YTMACEMusicBackground)
YTMACE_NIL_GETTER(UpsellNotificationTrigger, YTMACEMusicBackground)
YTMACE_NIL_GETTER(StatusBackgroundUpsell, YTMACEMusicBackground)
YTMACE_NIL_GETTER(ResponseBackgroundUpsell, YTMACEMusicBackground)
YTMACE_NIL_GETTER(RendererBackgroundUpsell, YTMACEMusicBackground)
YTMACE_NIL_GETTER(StatusOfflineUpsell, YTMACEMusicPrompts)
YTMACE_NIL_GETTER(ResponseOfflineUpsell, YTMACEMusicPrompts)

YTMACE_BOOL_GETTER(PiPHotEnabled, YTMACEMusicPiP)
YTMACE_BOOL_GETTER(PiPNonBackgroundable, YTMACEMusicPiP)
YTMACE_BOOL_GETTER(PiPNonPremium, YTMACEMusicPiP)
YTMACE_BOOL_GETTER(PiPUserSettings, YTMACEMusicPiP)
YTMACE_BOOL_GETTER(PiPCanEnable, YTMACEMusicPiP)
YTMACE_BOOL_GETTER(PiPStatusPlayable, YTMACEMusicPiP)
YTMACE_BOOL_GETTER(PiPStatusHas, YTMACEMusicPiP)
YTMACE_BOOL_GETTER(PiPSupported, YTMACEMusicPiP)

// PiP needs the sample buffer player view (type 6), like YouMusicPiP forces.
#define YTMACE_RENDER_TYPE(name)                                            \
    static IMP Original##name;                                              \
    static int YTMACE##name(id self, SEL _cmd) {                            \
        if (YTMACEMusicPiP()) return 6;                                     \
        return Original##name != NULL ? ((int (*)(id, SEL))Original##name)(self, _cmd) : 0; \
    }
YTMACE_RENDER_TYPE(PiPRenderHot)
YTMACE_RENDER_TYPE(PiPRenderConfig)

static IMP OriginalPiPPlayable;
static BOOL YTMACEPiPPlayable(id self, SEL _cmd, id video) {
    if (YTMACEMusicPiP()) return YES;
    return OriginalPiPPlayable != NULL && ((BOOL (*)(id, SEL, id))OriginalPiPPlayable)(self, _cmd, video);
}

static IMP OriginalPiPDidStart;
static void YTMACEPiPDidStart(id self, SEL _cmd) {
    YTMACEDebugLog(@"pip", @"started");
    if (OriginalPiPDidStart != NULL) ((void (*)(id, SEL))OriginalPiPDidStart)(self, _cmd);
}

static IMP OriginalPiPFailed;
static void YTMACEPiPFailed(id self, SEL _cmd, NSError *error) {
    YTMACEDebugLog(@"pip", @"failed %@", error);
    if (OriginalPiPFailed != NULL) ((void (*)(id, SEL, id))OriginalPiPFailed)(self, _cmd, error);
}

static IMP OriginalPiPResign;
static void YTMACEPiPResign(id self, SEL _cmd) {
    if (YTMACEMusicPiP()) {
        BOOL possible = [self respondsToSelector:@selector(isPictureInPicturePossible)]
            && ((BOOL (*)(id, SEL))objc_msgSend)(self, @selector(isPictureInPicturePossible));
        BOOL allowed = [self respondsToSelector:@selector(isPictureInPictureAllowed)]
            && ((BOOL (*)(id, SEL))objc_msgSend)(self, @selector(isPictureInPictureAllowed));
        id ml = nil, av = nil;
        @try { ml = [self valueForKey:@"_pipController"]; av = [ml valueForKey:@"_pictureInPictureController"]; } @catch (id e) {}
        BOOL autoStart = [av respondsToSelector:@selector(canStartPictureInPictureAutomaticallyFromInline)]
            && ((BOOL (*)(id, SEL))objc_msgSend)(av, @selector(canStartPictureInPictureAutomaticallyFromInline));
        BOOL avPossible = [av respondsToSelector:@selector(isPictureInPicturePossible)]
            && ((BOOL (*)(id, SEL))objc_msgSend)(av, @selector(isPictureInPicturePossible));
        YTMACEDebugLog(@"pip", @"resign active possible=%d allowed=%d ml=%@ av=%@ avPossible=%d auto=%d",
                       possible, allowed, NSStringFromClass([ml class]), av, avPossible, autoStart);
    }
    if (OriginalPiPResign != NULL) ((void (*)(id, SEL))OriginalPiPResign)(self, _cmd);
}

static IMP OriginalShouldSkipIneligible;
static BOOL YTMACEShouldSkipIneligible(id self, SEL _cmd, int policy) {
    if (YTMACEMusicBackground()) return NO;
    return OriginalShouldSkipIneligible != NULL &&
        ((BOOL (*)(id, SEL, int))OriginalShouldSkipIneligible)(self, _cmd, policy);
}

typedef id (*YTMACEPlayerStatusInit)(id, SEL, BOOL, BOOL, BOOL, int, BOOL, BOOL, id, id, id, BOOL, BOOL, int);
static IMP OriginalPlayerStatusInit;
static id YTMACEPlayerStatusInitHook(id self, SEL _cmd, BOOL external, BOOL background, BOOL inlineActive,
                                     int layout, BOOL audioOnly, BOOL embargo, id embargoToken, id clipID,
                                     id linkState, BOOL muted, BOOL pip, int loopStatus) {
    if (YTMACEMusicBackground()) background = YES;
    return ((YTMACEPlayerStatusInit)OriginalPlayerStatusInit)(self, _cmd, external, background, inlineActive,
        layout, audioOnly, embargo, embargoToken, clipID, linkState, muted, pip, loopStatus);
}

// With background play on, iOS shows Now Playing in the Dynamic Island even
// while the app is open. Hold the info back while the app is active and hand
// it over as soon as the app resigns active.
static IMP OriginalSetNowPlayingInfo;
static NSDictionary *YTMACEHeldNowPlaying;
static BOOL YTMACEAppActive;

// Tapping Now Playing on the lock screen or in the Dynamic Island opens the
// app MediaRemote has as its parent. On sideloaded installs that isn't the
// installed app, so nothing opens. Point it at the bundle ID on disk.
static void YTMACEFixNowPlayingParent(void) {
    static NSString *installed;
    static void *(*getOrigin)(void);
    static void (*setParent)(void *, CFStringRef);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *plist = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Info.plist"];
        installed = [[NSDictionary dictionaryWithContentsOfFile:plist][@"CFBundleIdentifier"] copy];
        void *handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
        if (handle != NULL) {
            getOrigin = (void *(*)(void))dlsym(handle, "MRMediaRemoteGetLocalOrigin");
            setParent = (void (*)(void *, CFStringRef))dlsym(handle, "MRMediaRemoteSetParentApplication");
        }
        YTMACEDebugLog(@"island", @"now playing parent=%@ api=%d/%d", installed, getOrigin != NULL, setParent != NULL);
    });
    if (installed.length == 0 || getOrigin == NULL || setParent == NULL) return;
    void *origin = getOrigin();
    if (origin != NULL) setParent(origin, (__bridge CFStringRef)installed);
}

static void YTMACESetNowPlaying(id center, SEL selector, NSDictionary *info) {
    if (info != nil) dispatch_async(dispatch_get_main_queue(), ^{ YTMACEFixNowPlayingParent(); });
    if (YTMACEAppActive && YTMACEMusicBackground()) {
        @synchronized ([MPNowPlayingInfoCenter class]) {
            YTMACEHeldNowPlaying = [info copy];
        }
        ((void (*)(id, SEL, NSDictionary *))OriginalSetNowPlayingInfo)(center, selector, nil);
        return;
    }
    ((void (*)(id, SEL, NSDictionary *))OriginalSetNowPlayingInfo)(center, selector, info);
}

static void YTMACEReleaseNowPlaying(void) {
    NSDictionary *info;
    @synchronized ([MPNowPlayingInfoCenter class]) {
        info = YTMACEHeldNowPlaying;
        YTMACEHeldNowPlaying = nil;
    }
    YTMACEDebugLog(@"island", @"resign active, release now playing=%d", info != nil);
    if (info == nil || OriginalSetNowPlayingInfo == NULL) return;
    ((void (*)(id, SEL, NSDictionary *))OriginalSetNowPlayingInfo)(
        [MPNowPlayingInfoCenter defaultCenter], @selector(setNowPlayingInfo:), info);
    YTMACEFixNowPlayingParent();
}

static void YTMACEInstallNowPlayingHold(void) {
    if (!YTMACEInstallInstanceHook(@"MPNowPlayingInfoCenter", @"setNowPlayingInfo:",
                                   (IMP)YTMACESetNowPlaying, &OriginalSetNowPlayingInfo)) return;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                     queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *note) {
        YTMACEAppActive = YES;
        if (!YTMACEMusicBackground()) return;
        MPNowPlayingInfoCenter *center = [MPNowPlayingInfoCenter defaultCenter];
        NSDictionary *current = center.nowPlayingInfo;
        YTMACEDebugLog(@"island", @"became active, hold now playing=%d", current != nil);
        if (current != nil) center.nowPlayingInfo = current;
    }];
    [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil
                     queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *note) {
        YTMACEAppActive = NO;
        YTMACEReleaseNowPlaying();
    }];
}

// 8.x builds have no playlistLoopStatus: argument.
typedef id (*YTMACEPlayerStatusInitOld)(id, SEL, BOOL, BOOL, BOOL, int, BOOL, BOOL, id, id, id, BOOL, BOOL);
static IMP OriginalPlayerStatusInitOld;
static id YTMACEPlayerStatusInitOldHook(id self, SEL _cmd, BOOL external, BOOL background, BOOL inlineActive,
                                        int layout, BOOL audioOnly, BOOL embargo, id embargoToken, id clipID,
                                        id linkState, BOOL muted, BOOL pip) {
    if (YTMACEMusicBackground()) background = YES;
    return ((YTMACEPlayerStatusInitOld)OriginalPlayerStatusInitOld)(self, _cmd, external, background, inlineActive,
        layout, audioOnly, embargo, embargoToken, clipID, linkState, muted, pip);
}

void YTMACEInstallMusicPlaybackHooks(void) {
    YTMACEInstallNowPlayingHold();
    YTMACEInstallInstanceHook(@"YTPlayerStatus",
        @"initWithExternalPlayback:backgroundPlayback:inlinePlaybackActive:layout:userAudioOnlyModeActive:embargoActive:embargoStatusToken:clipID:accountLinkState:muted:pictureInPicture:",
        (IMP)YTMACEPlayerStatusInitOldHook, &OriginalPlayerStatusInitOld);
    struct { NSString *cls; NSString *sel; IMP imp; IMP *orig; } hooks[] = {
        {@"YTIPlayabilityStatus", @"isPlayableInBackground", (IMP)YTMACEStatusPlayable, &OriginalStatusPlayable},
        {@"YTIPlayabilityStatus", @"backgroundUpsell", (IMP)YTMACEStatusBackgroundUpsell, &OriginalStatusBackgroundUpsell},
        {@"YTIPlayabilityStatus", @"offlineUpsell", (IMP)YTMACEStatusOfflineUpsell, &OriginalStatusOfflineUpsell},
        {@"YTIPlayerResponse", @"backgroundUpsell", (IMP)YTMACEResponseBackgroundUpsell, &OriginalResponseBackgroundUpsell},
        {@"YTIPlayerResponse", @"offlineUpsell", (IMP)YTMACEResponseOfflineUpsell, &OriginalResponseOfflineUpsell},
        {@"YTIBackgroundabilityRenderer", @"backgroundable", (IMP)YTMACERendererBackgroundable, &OriginalRendererBackgroundable},
        {@"YTIBackgroundabilityRenderer", @"backgroundUpsell", (IMP)YTMACERendererBackgroundUpsell, &OriginalRendererBackgroundUpsell},
        {@"YTPlaybackData", @"isPlayableInBackground", (IMP)YTMACEDataPlayable, &OriginalDataPlayable},
        {@"YTMMusicAppMetadataImpl", @"canPlayBackgroundableContent", (IMP)YTMACEMetadataBackground, &OriginalMetadataBackground},
        {@"YTLocalPlaybackController", @"isPlaybackBackgroundable", (IMP)YTMACELocalBackgroundable, &OriginalLocalBackgroundable},
        {@"YTLocalPlaybackController", @"shouldSkipBackgroundIneligiblePlaybackWithPolicy:", (IMP)YTMACEShouldSkipIneligible, &OriginalShouldSkipIneligible},
        {@"YTLocalPlaybackController", @"pauseBackgroundIneligiblePlayback", (IMP)YTMACEPauseIneligible, &OriginalPauseIneligible},
        {@"YTLocalPlaybackController", @"skipBackgroundIneligiblePlayback", (IMP)YTMACESkipIneligible, &OriginalSkipIneligible},
        {@"YTLocalPlaybackController", @"maybeStopBackgroundPlayback", (IMP)YTMACEMaybeStopBackground, &OriginalMaybeStopBackground},
        {@"YTMBackgroundUpsellNotificationController", @"maybeScheduleBackgroundUpsellNotification", (IMP)YTMACEScheduleUpsellNotification, &OriginalScheduleUpsellNotification},
        {@"YTMBackgroundUpsellNotificationController", @"upsellNotificationTriggerOnBackground", (IMP)YTMACEUpsellNotificationTrigger, &OriginalUpsellNotificationTrigger},
        {@"YTPlayerStatus", @"initWithExternalPlayback:backgroundPlayback:inlinePlaybackActive:layout:userAudioOnlyModeActive:embargoActive:embargoStatusToken:clipID:accountLinkState:muted:pictureInPicture:playlistLoopStatus:", (IMP)YTMACEPlayerStatusInitHook, &OriginalPlayerStatusInit},
    };
    NSUInteger count = sizeof(hooks) / sizeof(hooks[0]), installed = 0;
    if (YTMACEMusicPiP()) {
        struct { NSString *cls; NSString *sel; IMP imp; IMP *orig; } pip[] = {
            {@"YTIIosMediaHotConfig", @"enablePictureInPicture", (IMP)YTMACEPiPHotEnabled, &OriginalPiPHotEnabled},
            {@"YTIIosMediaHotConfig", @"enablePipForNonBackgroundableContent", (IMP)YTMACEPiPNonBackgroundable, &OriginalPiPNonBackgroundable},
            {@"YTIIosMediaHotConfig", @"enablePipForNonPremiumUsers", (IMP)YTMACEPiPNonPremium, &OriginalPiPNonPremium},
            {@"YTBackgroundabilityPolicyImpl", @"isPlayableInPictureInPictureByUserSettings", (IMP)YTMACEPiPUserSettings, &OriginalPiPUserSettings},
            {@"YTPlayerPIPController", @"canEnablePictureInPicture", (IMP)YTMACEPiPCanEnable, &OriginalPiPCanEnable},
            {@"YTIPlayabilityStatus", @"isPlayableInPictureInPicture", (IMP)YTMACEPiPStatusPlayable, &OriginalPiPStatusPlayable},
            {@"YTIPlayabilityStatus", @"hasPictureInPicture", (IMP)YTMACEPiPStatusHas, &OriginalPiPStatusHas},
            {@"MLPIPControllerImpl", @"pictureInPictureSupported", (IMP)YTMACEPiPSupported, &OriginalPiPSupported},
            {@"YTIHamplayerHotConfig", @"renderViewType", (IMP)YTMACEPiPRenderHot, &OriginalPiPRenderHot},
            {@"YTIHamplayerConfig", @"renderViewType", (IMP)YTMACEPiPRenderConfig, &OriginalPiPRenderConfig},
            {@"YTPlayerPIPController", @"isPlayableInPictureInPicture:", (IMP)YTMACEPiPPlayable, &OriginalPiPPlayable},
            {@"YTPlayerPIPController", @"didStartPictureInPicture", (IMP)YTMACEPiPDidStart, &OriginalPiPDidStart},
            {@"YTPlayerPIPController", @"pictureInPictureFailedToStartWithError:", (IMP)YTMACEPiPFailed, &OriginalPiPFailed},
            {@"YTPlayerPIPController", @"appWillResignActive", (IMP)YTMACEPiPResign, &OriginalPiPResign},
        };
        NSUInteger pipInstalled = 0, pipCount = sizeof(pip) / sizeof(pip[0]);
        for (NSUInteger i = 0; i < pipCount; i++) {
            if (YTMACEInstallInstanceHook(pip[i].cls, pip[i].sel, pip[i].imp, pip[i].orig)) pipInstalled++;
        }
        YTMACEDownloadLog(@"pip", @"hooks %lu/%lu", (unsigned long)pipInstalled, (unsigned long)pipCount);
    }
    NSMutableArray *missing = [NSMutableArray array];
    for (NSUInteger i = 0; i < count; i++) {
        if (YTMACEInstallInstanceHook(hooks[i].cls, hooks[i].sel, hooks[i].imp, hooks[i].orig)) installed++;
        else [missing addObject:[NSString stringWithFormat:@"%@ %@", hooks[i].cls, hooks[i].sel]];
    }
    YTMACEDownloadLog(@"music", @"playback hooks %lu/%lu missing=%@", (unsigned long)installed,
                      (unsigned long)count, missing);
}
