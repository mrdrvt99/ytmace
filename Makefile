ARCHS = arm64
TARGET = iphone:clang:latest:15.0
THEOS_PACKAGE_SCHEME ?= rootless

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = YTMACE

YTMACE_FILES = \
	Tweak/Entry.mm \
	Tweak/Runtime/Hooking.mm \
	Tweak/Runtime/Preferences.mm \
	Tweak/Runtime/Localization.mm \
	Tweak/UI/Assets.mm \
	Tweak/UI/Notice.mm \
	Tweak/UI/OverlayButtonHost.mm \
	Tweak/UI/OverlayButtonLayout.mm \
	Tweak/Features/Experiments/ExperimentFlags.mm \
	Tweak/Features/Appearance/LowContrast.mm \
	Tweak/Settings/YTMACEExperimentsController.mm \
	Tweak/Features/Ads/AdsHooks.mm \
	Tweak/Features/Ads/PromoHooks.mm \
	Tweak/Features/SponsorBlock/SponsorClient.mm \
	Tweak/Features/SponsorBlock/SponsorPreferences.mm \
	Tweak/Features/SponsorBlock/SponsorHooks.mm \
	Tweak/Features/Downloads/StreamResolver.mm \
	Tweak/Features/Downloads/SABRDownloader.mm \
	Tweak/Features/Downloads/DirectDownloader.mm \
	Tweak/Features/Downloads/FFmpegMuxer.mm \
	Tweak/Features/Downloads/YTMACEBackupManager.mm \
	Tweak/Features/Downloads/YTMACEMediaImporter.mm \
	Tweak/Features/Downloads/MediaArtwork.mm \
	Tweak/Features/Downloads/DownloadLog.mm \
	Tweak/Features/Downloads/DownloadProgressView.mm \
	Tweak/Features/Downloads/DownloadCoordinator.mm \
	Tweak/Features/Downloads/DownloadSponsor.mm \
	Tweak/Features/Downloads/DownloadHooks.mm \
	Tweak/Features/Downloads/PlaylistDownloader.mm \
	Tweak/Features/Downloads/DownloadPlaylists.mm \
	Tweak/Features/Downloads/YTMACEDownloadPlayerController.mm \
	Tweak/Features/Downloads/YTMACEAudioPlayerController.mm \
	Tweak/Features/Interface/CommentGIFs.mm \
	Tweak/Features/Playback/PlaybackFixHooks.mm \
	Tweak/Features/Playback/PlaybackHeartbeat.mm \
	Tweak/Features/Playback/ChallengeSolver.mm \
	Tweak/Features/Playback/SleepTimerControls.mm \
	Tweak/Features/Playback/ProgressBarStyle.mm \
	Tweak/Features/Streaming/StreamingHooks.mm \
	Tweak/Features/Streaming/TVClient.mm \
	Tweak/Features/Streaming/HLSPlayback.mm \
	Tweak/Features/Streaming/TVPlayback.mm \
	Tweak/Features/Streaming/CastDiscovery.mm \
	Tweak/Features/Playback/RemoteSkip.mm \
	Tweak/Runtime/Availability.mm \
	Tweak/Features/Playback/SpeedControls.mm \
	Tweak/Features/Playback/YouTubeVolume.mm \
	Tweak/Features/Music/MusicGestures.mm \
	Tweak/Features/Music/MusicLightTheme.mm \
	Tweak/Features/Playback/CaptionControls.mm \
	Tweak/Features/Playback/TranscriptExport.mm \
	Tweak/Features/Compatibility/SideloadCompatibility.mm \
	Tweak/Features/Compatibility/CastCompatibility.mm \
	Tweak/Features/Onboarding/FirstLaunch.mm \
	Tweak/Features/Onboarding/UpdateCheck.mm \
	Tweak/Features/Navigation/TabBarHooks.mm \
	Tweak/Features/Navigation/DuoTabBar.mm \
	Vendor/DuoKit/DuoKit.m \
	Vendor/DuoKit/DuoMirroredTabBar.m \
	Vendor/DuoKit/DuoDeskPosture.m \
	Tweak/Features/Navigation/GlassChrome.mm \
	Tweak/Features/Navigation/GlassSheets.mm \
	Tweak/Features/Playback/PlayerGlass.mm \
	Tweak/Features/Interface/ActionBarModel.mm \
	Tweak/Features/Interface/AiSListReport.mm \
	Tweak/Features/Interface/LinkCleaning.mm \
	Tweak/Features/Interface/ReturnDislike.mm \
	Tweak/Features/Interface/OpenLink.mm \
	Tweak/Features/Music/MusicPlaybackHooks.mm \
	Tweak/Features/Music/MusicPlayerHooks.mm \
	Tweak/Features/Music/MusicInterfaceHooks.mm \
	Tweak/Features/Music/MusicExtrasHooks.mm \
	Tweak/Features/Music/MusicDownloadHooks.mm \
	Tweak/Features/Music/MusicWatch.mm \
	Tweak/Features/Music/MusicActionBar.mm \
	Tweak/Features/Music/MusicMenuHooks.mm \
	Tweak/Settings/MusicSettingsEntry.mm \
	Tweak/Settings/YTMACERootOptionsController.mm \
	Tweak/Settings/YTMACESettingsPages.mm \
	Tweak/Settings/YTMACESettingsSearch.mm \
	Tweak/Settings/YTMACETabEditorController.mm \
	Tweak/Settings/YTMACEAppIconController.mm \
	Tweak/Settings/YTMACEActionBarLayoutView.mm \
	Tweak/Settings/YTMACEButtonLayoutView.mm \
	Tweak/Settings/YTMACEDownloadsController.mm \
	Tweak/Settings/YTMACEDownloadPlaylistController.mm

YTMACE_CFLAGS = -fobjc-arc -Wall -Wextra -Werror=return-type -Wno-deprecated-declarations
YTMACE_CFLAGS += -DYTMACE_COMBINED_SABR=1
YTMACE_CFLAGS += -DYTMACE_VERSION_STRING=\"$(shell awk '/^Version:/ {print $$2}' $(THEOS_PROJECT_DIR)/control)\"
YTMACE_CFLAGS += -Wno-module-import-in-extern-c
YTMACE_CFLAGS += -I$(THEOS_PROJECT_DIR)/Vendor/FFmpeg/include
YTMACE_CFLAGS += -I$(THEOS_PROJECT_DIR)/Vendor/DuoKit
YTMACE_CCFLAGS = -std=c++17
YTMACE_FRAMEWORKS = Foundation UIKit CoreText JavaScriptCore AVFoundation AVKit AudioToolbox Photos QuartzCore MediaPlayer Security SystemConfiguration UniformTypeIdentifiers VideoToolbox CoreMedia
YTMACE_LIBRARIES = z icucore
YTMACE_LDFLAGS = -Wl,-install_name,@rpath/YTMACE.dylib
YTMACE_LDFLAGS += $(THEOS_PROJECT_DIR)/Vendor/FFmpeg/lib/libavformat.a
YTMACE_LDFLAGS += $(THEOS_PROJECT_DIR)/Vendor/FFmpeg/lib/libavcodec.a
YTMACE_LDFLAGS += $(THEOS_PROJECT_DIR)/Vendor/FFmpeg/lib/libavutil.a
YTMACE_LDFLAGS += $(THEOS_PROJECT_DIR)/Vendor/FFmpeg/lib/libswscale.a
YTMACE_INSTALL_PATH = /Library/MobileSubstrate/DynamicLibraries

include $(THEOS_MAKE_PATH)/library.mk

after-all::
	@mkdir -p "$(THEOS_PROJECT_DIR)/dist"
	@cp "$(THEOS_OBJ_DIR)/YTMACE.dylib" "$(THEOS_PROJECT_DIR)/dist/YTMACE.dylib"

after-stage::
	@mkdir -p "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries" "$(THEOS_STAGING_DIR)/Library/Application Support"
	@cp -R "$(THEOS_PROJECT_DIR)/Resources/YTMACE.bundle" "$(THEOS_STAGING_DIR)/Library/Application Support/YTMACE.bundle"
	@cp "$(THEOS_PROJECT_DIR)/YTMACE.plist" "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/YTMACE.plist"
