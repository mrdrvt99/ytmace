#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// YouTube's on/off experiment flags (the BOOL getters on YTColdConfig,
// YTHotConfig and YTGlobalConfig), and the user's overrides of them.
// Overrides apply from the next launch.

// One entry per flag, sorted by name: @"key" (Class.selector), @"name",
// @"source" (Cold, Hot or Global), @"locked" (YTMACE uses it).
FOUNDATION_EXPORT NSArray<NSDictionary *> *YTMACEExperimentFlags(void);
// YouTube's own value for the flag, or nil when it can't be read yet.
FOUNDATION_EXPORT NSNumber * _Nullable YTMACEExperimentYouTubeValue(NSString *key);
FOUNDATION_EXPORT NSDictionary<NSString *, NSNumber *> *YTMACEExperimentOverrides(void);
// nil goes back to YouTube's value.
FOUNDATION_EXPORT void YTMACESetExperimentOverride(NSString *key, NSNumber * _Nullable value);
FOUNDATION_EXPORT void YTMACEResetExperimentOverrides(void);
// Overrides are switched off when YouTube fails to open twice in a row.
FOUNDATION_EXPORT BOOL YTMACEExperimentsPaused(void);
FOUNDATION_EXPORT void YTMACEResumeExperiments(void);
// Runs last, after every other YTMACE hook.
FOUNDATION_EXPORT void YTMACEInstallExperimentHooks(void);

NS_ASSUME_NONNULL_END
