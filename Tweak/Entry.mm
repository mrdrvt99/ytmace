#import "Features/Experiments/ExperimentFlags.h"
#import "YTMACE.h"
#import "Features/Downloads/SABRDownloader.h"
#import "Features/Downloads/DownloadLog.h"
#import "Runtime/Preferences.h"
#import "Features/Playback/YouTubeVolume.h"

#import <UIKit/UIKit.h>

#ifndef YTMACE_COMBINED_SABR
#define YTMACE_COMBINED_SABR 0
#endif

NSString * const YTMACEVersion = @YTMACE_VERSION_STRING;

// Developer: names in YTMACE.Preference.Developer.SkipModules are not installed.
#define YTMACE_MODULE(name) do { \
    if (![skip containsObject:@#name]) name(); \
    else YTMACEDownloadLog(@"modules", @"skipped %s", #name); \
} while (0)

static void YTMACEInstallModules(void) {
    NSArray *skip = [NSUserDefaults.standardUserDefaults arrayForKey:@"YTMACE.Preference.Developer.SkipModules"] ?: @[];
    YTMACE_MODULE(YTMACEInstallSideloadCompatibilityHooks);
    YTMACE_MODULE(YTMACEInstallCastCompatibilityHooks);
    YTMACE_MODULE(YTMACEInstallAdsHooks);
    YTMACE_MODULE(YTMACEInstallPromoHooks);
    YTMACE_MODULE(YTMACEInstallSponsorBlockHooks);
    YTMACE_MODULE(YTMACEInstallMusicPlaybackHooks);
    YTMACE_MODULE(YTMACEInstallMusicPlayerHooks);
    YTMACE_MODULE(YTMACEInstallMusicInterfaceHooks);
    YTMACE_MODULE(YTMACEInstallMusicExtrasHooks);
    YTMACE_MODULE(YTMACEInstallTabBarHooks);
    YTMACE_MODULE(YTMACEInstallDuoTabBarHooks);
    YTMACE_MODULE(YTMACEInstallPlaybackFixHooks);
    YTMACE_MODULE(YTMACEInstallDownloadHooks);
    YTMACE_MODULE(YTMACEInstallMusicDownloadHooks);
    YTMACE_MODULE(YTMACEInstallMusicWatchHooks);
    YTMACE_MODULE(YTMACEInstallLinkCleaningHooks);
    YTMACE_MODULE(YTMACESABRRestoreSeed);
    YTMACE_MODULE(YTMACERestorePlayerRequest);
    YTMACE_MODULE(YTMACEInstallStreamingHooks);
    YTMACE_MODULE(YTMACEInstallHLSPlaybackHooks);
    YTMACE_MODULE(YTMACEInstallTVPlaybackHooks);
    YTMACE_MODULE(YTMACEInstallReturnDislikeHooks);
    YTMACE_MODULE(YTMACEInstallMusicActionBarHooks);
    YTMACE_MODULE(YTMACEInstallMusicMenuHooks);
    YTMACE_MODULE(YTMACEInstallCommentGIFHooks);
    YTMACE_MODULE(YTMACEInstallMusicSettingsEntryHooks);
    YTMACE_MODULE(YTMACEInstallUpdateCheck);
    YTMACE_MODULE(YTMACEInstallYouTubeVolumeHooks);
    YTMACE_MODULE(YTMACEInstallMusicGestureHooks);
    YTMACE_MODULE(YTMACEInstallMusicLightThemeHooks);
    YTMACE_MODULE(YTMACEInstallLowContrastHooks);
    // Last, so it can tell which flags YTMACE already hooks.
    YTMACE_MODULE(YTMACEInstallExperimentHooks);
}

__attribute__((constructor))
static void YTMACEEntryPoint(void) {
    @autoreleasepool {
        YTMACEClearDownloadLog();
        YTMACERegisterDefaults();
        YTMACEScheduleFirstLaunch();
        YTMACEInstallModules();
    }
}
