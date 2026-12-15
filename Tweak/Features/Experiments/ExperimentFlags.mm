#import "ExperimentFlags.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadLog.h"

#import <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>

// Our own take on YTABConfig: YouTube Music reads its A/B tests through BOOL getters
// on three config objects. A flag the user changed gets a getter that returns
// their value; everything else is left alone. Flags YTMACE already hooks are
// locked so an override can't undo a YTMACE feature.

static NSString *const YTMACEExperimentOverridesKey = @"YTMACE.Preference.Experiments.Overrides";
static NSString *const YTMACEExperimentPausedKey = @"YTMACE.Experiments.Paused";
static NSString *const YTMACEExperimentPendingKey = @"YTMACE.Experiments.PendingLaunches";

static NSArray<NSString *> *YTMACEExperimentClasses(void) {
    return @[@"YTColdConfig", @"YTHotConfig", @"YTGlobalConfig"];
}

// Getters YouTube had before an override replaced them, keyed like the flags.
static NSMutableDictionary<NSString *, NSValue *> *YTMACEExperimentOriginals;

// The live config objects, caught as YouTube makes them, to read its values.
static __weak id YTMACEExperimentInstances[3];
static IMP YTMACEExperimentAllocOriginals[3];

#define YTMACE_CONFIG_ALLOC(index) \
    static id YTMACEConfigAlloc##index(id cls, SEL selector, struct _NSZone *zone) { \
        id object = ((id (*)(id, SEL, struct _NSZone *))YTMACEExperimentAllocOriginals[index])(cls, selector, zone); \
        if (object != nil && [cls isEqual:NSClassFromString(YTMACEExperimentClasses()[index])]) { \
            YTMACEExperimentInstances[index] = object; \
        } \
        return object; \
    }
YTMACE_CONFIG_ALLOC(0)
YTMACE_CONFIG_ALLOC(1)
YTMACE_CONFIG_ALLOC(2)

static BOOL YTMACEIsOwnCode(IMP imp) {
    static const void *ownBase;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Dl_info info;
        if (dladdr((const void *)&YTMACEInstallExperimentHooks, &info) != 0) ownBase = info.dli_fbase;
    });
    Dl_info info;
    return imp != NULL && ownBase != NULL && dladdr((const void *)imp, &info) != 0 && info.dli_fbase == ownBase;
}

static BOOL YTMACEIsFlagMethod(Method method) {
    if (method_getNumberOfArguments(method) != 2) return NO;
    char type[8] = {0};
    method_getReturnType(method, type, sizeof(type));
    return type[0] == 'B' || type[0] == 'c';
}

static NSString *YTMACEExperimentKey(NSString *className, NSString *name) {
    return [NSString stringWithFormat:@"%@.%@", className, name];
}

static BOOL YTMACESplitKey(NSString *key, Class *cls, SEL *selector, NSUInteger *index) {
    NSRange dot = [key rangeOfString:@"."];
    if (dot.location == NSNotFound) return NO;
    NSString *className = [key substringToIndex:dot.location];
    NSUInteger position = [YTMACEExperimentClasses() indexOfObject:className];
    Class found = NSClassFromString(className);
    if (position == NSNotFound || found == Nil) return NO;
    if (cls) *cls = found;
    if (selector) *selector = NSSelectorFromString([key substringFromIndex:dot.location + 1]);
    if (index) *index = position;
    return YES;
}

NSDictionary<NSString *, NSNumber *> *YTMACEExperimentOverrides(void) {
    id stored = YTMACEPreferenceObject(YTMACEExperimentOverridesKey);
    return [stored isKindOfClass:NSDictionary.class] ? stored : @{};
}

void YTMACESetExperimentOverride(NSString *key, NSNumber *value) {
    if (key.length == 0) return;
    NSMutableDictionary *overrides = [YTMACEExperimentOverrides() mutableCopy];
    overrides[key] = value != nil ? @(value.boolValue) : nil;
    YTMACESetPreferenceObject(YTMACEExperimentOverridesKey, overrides.count ? overrides : nil);
}

void YTMACEResetExperimentOverrides(void) {
    YTMACESetPreferenceObject(YTMACEExperimentOverridesKey, nil);
}

BOOL YTMACEExperimentsPaused(void) {
    return [NSUserDefaults.standardUserDefaults boolForKey:YTMACEExperimentPausedKey];
}

void YTMACEResumeExperiments(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults removeObjectForKey:YTMACEExperimentPausedKey];
    [defaults removeObjectForKey:YTMACEExperimentPendingKey];
}

NSArray<NSDictionary *> *YTMACEExperimentFlags(void) {
    static NSArray *cached;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableArray *flags = [NSMutableArray array];
        NSArray *sources = @[@"Cold", @"Hot", @"Global"];
        [YTMACEExperimentClasses() enumerateObjectsUsingBlock:^(NSString *className, NSUInteger index, BOOL *stop) {
            (void)stop;
            Class top = NSClassFromString(className);
            NSMutableSet *seen = [NSMutableSet set];
            for (Class cls = top; cls != Nil && cls != NSObject.class; cls = class_getSuperclass(cls)) {
                unsigned int count = 0;
                Method *methods = class_copyMethodList(cls, &count);
                for (unsigned int i = 0; i < count; i++) {
                    if (!YTMACEIsFlagMethod(methods[i])) continue;
                    NSString *name = NSStringFromSelector(method_getName(methods[i]));
                    if ([name hasPrefix:@"_"] || [name hasPrefix:@"."] || [seen containsObject:name]) continue;
                    [seen addObject:name];
                    [flags addObject:@{@"key": YTMACEExperimentKey(className, name), @"name": name,
                                       @"source": sources[index]}];
                }
                free(methods);
            }
        }];
        [flags sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [a[@"name"] caseInsensitiveCompare:b[@"name"]];
        }];
        cached = [flags copy];
    });
    // Locked is worked out each time: YTMACE installs some hooks late.
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:cached.count];
    for (NSDictionary *flag in cached) {
        Class cls = Nil;
        SEL selector = NULL;
        YTMACESplitKey(flag[@"key"], &cls, &selector, NULL);
        BOOL overridden = YTMACEExperimentOriginals[flag[@"key"]] != nil;
        BOOL locked = !overridden && YTMACEIsOwnCode(class_getMethodImplementation(cls, selector));
        NSMutableDictionary *entry = [flag mutableCopy];
        entry[@"locked"] = @(locked);
        [result addObject:entry];
    }
    return result;
}

NSNumber *YTMACEExperimentYouTubeValue(NSString *key) {
    Class cls = Nil;
    SEL selector = NULL;
    NSUInteger index = 0;
    if (!YTMACESplitKey(key, &cls, &selector, &index)) return nil;
    id instance = YTMACEExperimentInstances[index];
    if (instance == nil) return nil;
    IMP imp = (IMP)YTMACEExperimentOriginals[key].pointerValue ?: class_getMethodImplementation(cls, selector);
    if (imp == NULL) return nil;
    @try {
        return @(((BOOL (*)(id, SEL))imp)(instance, selector));
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static void YTMACEInstallOverride(NSString *key, BOOL value) {
    Class cls = Nil;
    SEL selector = NULL;
    if (!YTMACESplitKey(key, &cls, &selector, NULL)) return;
    Method method = class_getInstanceMethod(cls, selector);
    if (method == NULL || !YTMACEIsFlagMethod(method)) return;
    // YTMACE already uses this flag; leave it to that feature.
    if (YTMACEIsOwnCode(method_getImplementation(method))) {
        YTMACEDownloadLog(@"experiments", @"skipped %@: used by YTMACE", key);
        return;
    }
    char type[8] = {0};
    method_getReturnType(method, type, sizeof(type));
    IMP replacement = type[0] == 'B'
        ? imp_implementationWithBlock(^BOOL(__unused id receiver) { return value; })
        : imp_implementationWithBlock(^signed char(__unused id receiver) { return value ? 1 : 0; });
    IMP original = NULL;
    if (YTMACEInstallInstanceHook(NSStringFromClass(cls), NSStringFromSelector(selector), replacement, &original) &&
        original != NULL) {
        YTMACEExperimentOriginals[key] = [NSValue valueWithPointer:(const void *)original];
    }
}

void YTMACEInstallExperimentHooks(void) {
    YTMACEExperimentOriginals = [NSMutableDictionary dictionary];
    IMP allocs[3] = {(IMP)YTMACEConfigAlloc0, (IMP)YTMACEConfigAlloc1, (IMP)YTMACEConfigAlloc2};
    NSArray<NSString *> *classes = YTMACEExperimentClasses();
    for (NSUInteger index = 0; index < classes.count; index++) {
        YTMACEInstallClassHook(classes[index], @"allocWithZone:", allocs[index], &YTMACEExperimentAllocOriginals[index]);
    }

    NSDictionary *overrides = YTMACEExperimentOverrides();
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (overrides.count == 0) {
        [defaults removeObjectForKey:YTMACEExperimentPendingKey];
        return;
    }
    if (YTMACEExperimentsPaused()) {
        YTMACEDownloadLog(@"experiments", @"paused, %lu overrides not applied", (unsigned long)overrides.count);
        return;
    }
    // Two launches in a row that never got going: an override may be the
    // cause, so they stay off until the user turns them back on.
    NSInteger pending = [defaults integerForKey:YTMACEExperimentPendingKey];
    if (pending >= 2) {
        [defaults setBool:YES forKey:YTMACEExperimentPausedKey];
        [defaults removeObjectForKey:YTMACEExperimentPendingKey];
        YTMACEDownloadLog(@"experiments", @"paused after %ld failed launches", (long)pending);
        return;
    }
    [defaults setInteger:pending + 1 forKey:YTMACEExperimentPendingKey];
    [overrides enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSNumber *value, BOOL *stop) {
        (void)stop;
        if ([key isKindOfClass:NSString.class] && [value respondsToSelector:@selector(boolValue)]) {
            YTMACEInstallOverride(key, value.boolValue);
        }
    }];
    YTMACEDownloadLog(@"experiments", @"applied %lu of %lu overrides",
                      (unsigned long)YTMACEExperimentOriginals.count, (unsigned long)overrides.count);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [NSUserDefaults.standardUserDefaults removeObjectForKey:YTMACEExperimentPendingKey];
    });
}
