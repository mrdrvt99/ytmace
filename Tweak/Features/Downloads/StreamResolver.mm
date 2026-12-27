#import "StreamResolver.h"
#import "DownloadLog.h"
#import "../../Runtime/Localization.h"

#import <UIKit/UIKit.h>
#import <VideoToolbox/VideoToolbox.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdlib.h>
#import <string.h>

@implementation YTMACEStreamOption
@end

static id YTMACEStreamObject(id receiver, NSArray<NSString *> *selectors) {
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

static NSInteger YTMACEStreamInteger(id receiver, NSArray<NSString *> *selectors) {
    for (NSString *name in selectors) {
        SEL selector = NSSelectorFromString(name);
        if ([receiver respondsToSelector:selector]) {
            return ((NSInteger (*)(id, SEL))objc_msgSend)(receiver, selector);
        }
    }
    return 0;
}

static NSArray *YTMACEArrayValue(id receiver, NSArray<NSString *> *selectors) {
    id value = YTMACEStreamObject(receiver, selectors);
    return [value isKindOfClass:NSArray.class] ? value : @[];
}

static NSURL *YTMACEURLValue(id value) {
    if ([value isKindOfClass:NSURL.class]) {
        return value;
    }
    if ([value isKindOfClass:NSString.class]) {
        return [NSURL URLWithString:value];
    }
    return nil;
}

static id YTMACEFindNestedObject(id object,
                                 NSString *target,
                                 NSHashTable *visited,
                                 NSUInteger depth) {
    if (object == nil || depth > 8 || [visited containsObject:object]) {
        return nil;
    }
    [visited addObject:object];
    id value = YTMACEStreamObject(object, @[target]);
    if (value != nil) {
        return value;
    }
    for (NSString *name in @[@"playerData", @"contentPlayerResponse",
                              @"playerResponse", @"playbackData", @"video",
                              @"response", @"shortsPlayerData"]) {
        id nested = YTMACEStreamObject(object, @[name]);
        id found = YTMACEFindNestedObject(nested, target, visited, depth + 1);
        if (found != nil) {
            return found;
        }
    }
    return nil;
}

static id YTMACENestedObject(id object, NSString *target) {
    NSHashTable *visited = [NSHashTable hashTableWithOptions:
        NSPointerFunctionsObjectPointerPersonality];
    return YTMACEFindNestedObject(object, target, visited, 0);
}

static NSString *YTMACEStringValue(id value) {
    if ([value isKindOfClass:NSString.class]) {
        return value;
    }
    for (NSString *name in @[@"text", @"string", @"simpleText"]) {
        id nested = YTMACEStreamObject(value, @[name]);
        if ([nested isKindOfClass:NSString.class]) {
            return nested;
        }
    }
    return nil;
}

static NSInteger YTMACEQualityHeight(NSString *label) {
    NSScanner *scanner = [NSScanner scannerWithString:label ?: @""];
    NSInteger height = 0;
    return [scanner scanInteger:&height] ? height : 0;
}

static NSInteger YTMACEVideoPreference(YTMACEStreamOption *option) {
    NSString *mime = option.mimeType.lowercaseString;
    if ([mime containsString:@"avc1"]) return 4;
    if ([mime containsString:@"av01"] || [mime containsString:@"av1"]) return 3;
    if ([mime containsString:@"vp09"] || [mime containsString:@"vp9"]) return 2;
    if ([mime containsString:@"video/mp4"]) return 1;
    return 0;
}

static BOOL YTMACEHighResolutionSupported(YTMACEStreamOption *option) {
    if (option.height <= 1080) return YES;
    NSString *mime = option.mimeType.lowercaseString;
    if ([mime containsString:@"av01"] || [mime containsString:@"av1"]) {
        return VTIsHardwareDecodeSupported('av01');
    }
    if ([mime containsString:@"vp09"] || [mime containsString:@"vp9"]) {
        return VTIsHardwareDecodeSupported('vp09');
    }
    if ([mime containsString:@"hvc1"] || [mime containsString:@"hev1"] ||
        [mime containsString:@"hevc"]) {
        return VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC);
    }
    if ([mime containsString:@"avc1"] || [mime containsString:@"h264"]) {
        return VTIsHardwareDecodeSupported(kCMVideoCodecType_H264);
    }
    return NO;
}

static NSString *YTMACEVideoRejectReason(YTMACEStreamOption *option) {
    if (![option.mimeType hasPrefix:@"video/"]) return @"not video";
    if (option.itag <= 0) return @"no itag";
    if (![option.mimeType containsString:@"video/mp4"] &&
        ![option.mimeType containsString:@"video/webm"]) {
        return @"container unsupported";
    }
    if (option.height <= 0) return @"no height";
    if (!YTMACEHighResolutionSupported(option)) return @"no hardware decode";
    return nil;
}

static id YTMACEPlayerData(id playerResponse) {
    return YTMACENestedObject(playerResponse, @"playerData") ?: playerResponse;
}

static id YTMACEVideoDetails(id playerResponse) {
    return YTMACENestedObject(playerResponse, @"videoDetails") ?:
        YTMACEPlayerData(playerResponse);
}

static id YTMACEStreamingData(id playerResponse) {
    id direct = YTMACEStreamObject(playerResponse, @[@"streamingData"]);
    return direct ?: YTMACEStreamObject(YTMACEPlayerData(playerResponse),
                                         @[@"streamingData"]);
}


static YTMACEStreamOption *YTMACEOptionFromFormat(id format, BOOL adaptive) {
    NSURL *url = YTMACEURLValue(YTMACEStreamObject(format, @[@"URL", @"url"]));
    if (url != nil && ![url.scheme.lowercaseString hasPrefix:@"http"]) {
        url = nil;
    }

    NSString *mime = YTMACEStreamObject(format, @[@"mimeType"]);
    if (![mime isKindOfClass:NSString.class]) {
        mime = @"application/octet-stream";
    }

    YTMACEStreamOption *option = [YTMACEStreamOption new];
    option.URL = url;
    option.mimeType = mime;
    option.qualityLabel = YTMACEStreamObject(format, @[@"qualityLabel", @"audioQuality"]) ?: @"";
    option.xtags = YTMACEStreamObject(format, @[@"xtags"]) ?: @"";
    option.bitrate = YTMACEStreamInteger(format, @[@"bitrate"]);
    option.itag = YTMACEStreamInteger(format, @[@"itag"]);
    option.contentLength = YTMACEStreamInteger(format, @[@"contentLength"]);
    option.lastModified = YTMACEStreamInteger(format, @[@"lastModified"]);
    option.width = YTMACEStreamInteger(format, @[@"width"]);
    option.height = YTMACEStreamInteger(format, @[@"height"]);
    option.audioOnly = [mime hasPrefix:@"audio/"] ||
        (adaptive && ![mime hasPrefix:@"video/"]);
    option.adaptive = adaptive;
    option.rawFormat = format;
    id audioTrack = YTMACEStreamObject(format, @[@"audioTrack"]);
    NSString *language = YTMACEStringValue(YTMACEStreamObject(
        audioTrack, @[@"displayName", @"display_name", @"name"]));
    if (language.length == 0) {
        NSString *description = [audioTrack description];
        NSRange marker = [description rangeOfString:@"display_name: \""];
        if (marker.location != NSNotFound) {
            NSUInteger start = NSMaxRange(marker);
            NSRange rest = NSMakeRange(start, description.length - start);
            NSRange end = [description rangeOfString:@"\"" options:0 range:rest];
            if (end.location != NSNotFound) {
                language = [description substringWithRange:
                    NSMakeRange(start, end.location - start)];
            }
        }
    }
    option.languageLabel = language.length != 0 ? language : YTMACELocalized(@"Original audio");
    NSString *trackID = YTMACEStringValue(YTMACEStreamObject(
        audioTrack, @[@"id_p", @"audioTrackId", @"audioTrackID"]));
    if (trackID.length == 0) {
        NSString *description = [audioTrack description];
        NSRange marker = [description rangeOfString:@"id: \""];
        if (marker.location != NSNotFound) {
            NSUInteger start = NSMaxRange(marker);
            NSRange rest = NSMakeRange(start, description.length - start);
            NSRange end = [description rangeOfString:@"\"" options:0 range:rest];
            if (end.location != NSNotFound) {
                trackID = [description substringWithRange:
                    NSMakeRange(start, end.location - start)];
            }
        }
    }
    option.audioTrackID = trackID ?: @"";
    option.defaultAudio = YTMACEStreamInteger(
        audioTrack, @[@"audioIsDefault", @"isDefault", @"defaultAudio"]) != 0;
    return option;
}

@implementation YTMACEStreamResolver

+ (NSArray<YTMACEStreamOption *> *)optionsFromPlayerResponse:(id)playerResponse {
    id streamingData = YTMACEStreamingData(playerResponse);
    if (streamingData == nil) {
        return @[];
    }
    NSMutableArray<YTMACEStreamOption *> *result = [NSMutableArray array];
    for (id format in YTMACEArrayValue(streamingData, @[@"formatsArray", @"formats"])) {
        YTMACEStreamOption *option = YTMACEOptionFromFormat(format, NO);
        if (option != nil) {
            [result addObject:option];
        }
    }
    for (id format in YTMACEArrayValue(
             streamingData,
             @[@"adaptiveFormatsArray", @"adaptiveFormats"])) {
        YTMACEStreamOption *option = YTMACEOptionFromFormat(format, YES);
        if (option != nil) {
            [result addObject:option];
        }
    }
    return result;
}

+ (NSArray<YTMACEStreamOption *> *)videoOptionsFromPlayerResponse:(id)playerResponse {
    NSArray *options = [self optionsFromPlayerResponse:playerResponse];
    NSMutableDictionary<NSString *, YTMACEStreamOption *> *byQuality =
        [NSMutableDictionary dictionary];
    YTMACEDownloadLog(@"quality", @"formats=%lu video=%@ decode avc1=%d hevc=%d vp9=%d av1=%d",
        (unsigned long)options.count,
        [self videoIDFromPlayerResponse:playerResponse] ?: @"?",
        VTIsHardwareDecodeSupported(kCMVideoCodecType_H264),
        VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC),
        VTIsHardwareDecodeSupported('vp09'),
        VTIsHardwareDecodeSupported('av01'));
    for (YTMACEStreamOption *option in options) {
        if (option.height <= 0) {
            option.height = YTMACEQualityHeight(option.qualityLabel);
        }
        NSString *reason = YTMACEVideoRejectReason(option);
        if (reason != nil) {
            if (option.height >= 1080) {
                YTMACEDownloadLog(@"quality", @"dropped itag=%ld %@ %@ -> %@",
                    (long)option.itag,
                    option.qualityLabel.length != 0 ? option.qualityLabel : @"-",
                    option.mimeType, reason);
            }
            continue;
        }
        NSString *key = option.qualityLabel.length != 0
            ? option.qualityLabel : [NSString stringWithFormat:@"%ldp", (long)option.height];
        YTMACEStreamOption *current = byQuality[key];
        NSInteger preference = YTMACEVideoPreference(option);
        NSInteger currentPreference = YTMACEVideoPreference(current);
        if (current == nil || preference > currentPreference ||
            (preference == currentPreference && option.bitrate > current.bitrate)) {
            byQuality[key] = option;
        }
    }
    YTMACEDownloadLog(@"quality", @"offering %@",
        [[byQuality.allKeys sortedArrayUsingSelector:@selector(compare:)]
            componentsJoinedByString:@", "]);
    return [byQuality.allValues sortedArrayUsingComparator:
        ^NSComparisonResult(YTMACEStreamOption *left, YTMACEStreamOption *right) {
            if (left.height == right.height) {
                return left.bitrate > right.bitrate ? NSOrderedAscending : NSOrderedDescending;
            }
            return left.height > right.height ? NSOrderedAscending : NSOrderedDescending;
        }];
}

// Audio Quality setting: 0 ask (best where nothing can ask, like playlists),
// -1 best, 1 medium (128 kbps), 2 low (48 kbps).
static BOOL YTMACEAudioIsStableVolume(YTMACEStreamOption *option) {
    if (option.xtags.length == 0) return NO;
    NSString *padded = [[option.xtags stringByReplacingOccurrencesOfString:@"-" withString:@"+"]
        stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    while (padded.length % 4 != 0) padded = [padded stringByAppendingString:@"="];
    NSData *data = [[NSData alloc] initWithBase64EncodedString:padded options:0];
    NSString *text = data == nil ? nil : [[NSString alloc] initWithData:data encoding:NSASCIIStringEncoding];
    return [text containsString:@"drc"];
}

static BOOL YTMACEAudioFitsBetter(YTMACEStreamOption *option, YTMACEStreamOption *current, NSInteger quality) {
    if (option.isDefaultAudio != current.isDefaultAudio) return option.isDefaultAudio;
    const BOOL stable = YTMACEAudioIsStableVolume(option), currentStable = YTMACEAudioIsStableVolume(current);
    if (stable != currentStable) return !stable;
    if (quality <= 0) return option.bitrate > current.bitrate;
    // The best one under the limit, or the smallest when none is under it.
    const NSInteger limit = quality == 1 ? 192000 : 96000;
    const BOOL fits = option.bitrate <= limit, currentFits = current.bitrate <= limit;
    if (fits != currentFits) return fits;
    return fits ? option.bitrate > current.bitrate : option.bitrate < current.bitrate;
}

+ (NSArray<YTMACEStreamOption *> *)allAudioOptionsFromPlayerResponse:(id)playerResponse {
    NSMutableDictionary<NSString *, YTMACEStreamOption *> *byFormat = [NSMutableDictionary dictionary];
    for (YTMACEStreamOption *option in [self optionsFromPlayerResponse:playerResponse]) {
        if (![option.mimeType hasPrefix:@"audio/mp4"]) continue;
        // Stable volume repeats every format; keep the normal one.
        NSString *key = [NSString stringWithFormat:@"%@|%ld", option.languageLabel ?: @"", (long)option.itag];
        YTMACEStreamOption *current = byFormat[key];
        if (current == nil || (YTMACEAudioIsStableVolume(current) && !YTMACEAudioIsStableVolume(option))) {
            byFormat[key] = option;
        }
    }
    return [byFormat.allValues sortedArrayUsingComparator:
        ^NSComparisonResult(YTMACEStreamOption *left, YTMACEStreamOption *right) {
            if (left.isDefaultAudio != right.isDefaultAudio) {
                return left.isDefaultAudio ? NSOrderedAscending : NSOrderedDescending;
            }
            NSComparisonResult language = [left.languageLabel localizedCaseInsensitiveCompare:right.languageLabel];
            if (language != NSOrderedSame || left.bitrate == right.bitrate) return language;
            return left.bitrate > right.bitrate ? NSOrderedAscending : NSOrderedDescending;
        }];
}

+ (YTMACEStreamOption *)audioForQualitySettingInOptions:(NSArray<YTMACEStreamOption *> *)options {
    const NSInteger quality = [NSUserDefaults.standardUserDefaults
        integerForKey:@"YTMACE.Preference.Downloads.AudioQuality"];
    if (quality == 0) return nil;
    YTMACEStreamOption *best = nil;
    for (YTMACEStreamOption *option in options) {
        if (![option.mimeType hasPrefix:@"audio/mp4"]) continue;
        if (best == nil || YTMACEAudioFitsBetter(option, best, quality)) best = option;
    }
    return best;
}

+ (NSArray<YTMACEStreamOption *> *)audioOptionsFromPlayerResponse:(id)playerResponse {
    const NSInteger quality = [NSUserDefaults.standardUserDefaults
        integerForKey:@"YTMACE.Preference.Downloads.AudioQuality"];
    NSArray *options = [self optionsFromPlayerResponse:playerResponse];
    NSMutableDictionary<NSString *, YTMACEStreamOption *> *byLanguage =
        [NSMutableDictionary dictionary];
    for (YTMACEStreamOption *option in options) {
        if (![option.mimeType hasPrefix:@"audio/mp4"]) {
            continue;
        }
        NSString *key = option.languageLabel.length != 0
            ? option.languageLabel : YTMACELocalized(@"Original audio");
        YTMACEStreamOption *current = byLanguage[key];
        if (current == nil || YTMACEAudioFitsBetter(option, current, quality)) {
            byLanguage[key] = option;
        }
    }
    return [byLanguage.allValues sortedArrayUsingComparator:
        ^NSComparisonResult(YTMACEStreamOption *left, YTMACEStreamOption *right) {
            if (left.isDefaultAudio != right.isDefaultAudio) {
                return left.isDefaultAudio ? NSOrderedAscending : NSOrderedDescending;
            }
            return [left.languageLabel localizedCaseInsensitiveCompare:right.languageLabel];
        }];
}

+ (YTMACEStreamOption *)bestPiPVideoFromPlayerResponse:(id)playerResponse {
    id streamingData = YTMACEStreamingData(playerResponse);
    NSURL *hls = YTMACEURLValue(YTMACEStreamObject(
        streamingData,
        @[@"hlsManifestURL", @"hlsManifestUrl"]
    ));
    if (hls != nil) {
        YTMACEStreamOption *option = [YTMACEStreamOption new];
        option.URL = hls;
        option.mimeType = @"application/x-mpegURL";
        option.qualityLabel = @"HLS";
        return option;
    }
    return [self bestVideoFromPlayerResponse:playerResponse];
}

+ (YTMACEStreamOption *)bestVideoFromPlayerResponse:(id)playerResponse {
    NSArray<YTMACEStreamOption *> *options = [self optionsFromPlayerResponse:playerResponse];
    NSPredicate *video = [NSPredicate predicateWithBlock:
        ^BOOL(YTMACEStreamOption *option, NSDictionary *bindings) {
            (void)bindings;
            return !option.isAdaptive &&
                !option.isAudioOnly &&
                [option.mimeType hasPrefix:@"video/"];
        }];
    return [[options filteredArrayUsingPredicate:video]
        sortedArrayUsingComparator:^NSComparisonResult(YTMACEStreamOption *left,
                                                        YTMACEStreamOption *right) {
            if (left.bitrate == right.bitrate) {
                return NSOrderedSame;
            }
            return left.bitrate > right.bitrate ? NSOrderedAscending : NSOrderedDescending;
        }].firstObject;
}

+ (YTMACEStreamOption *)bestAudioFromPlayerResponse:(id)playerResponse {
    NSArray<YTMACEStreamOption *> *options = [self optionsFromPlayerResponse:playerResponse];
    NSPredicate *audio = [NSPredicate predicateWithBlock:
        ^BOOL(YTMACEStreamOption *option, NSDictionary *bindings) {
            (void)bindings;
            return option.isAudioOnly || [option.mimeType hasPrefix:@"audio/"];
        }];
    return [[options filteredArrayUsingPredicate:audio]
        sortedArrayUsingComparator:^NSComparisonResult(YTMACEStreamOption *left,
                                                        YTMACEStreamOption *right) {
            if (left.bitrate == right.bitrate) {
                return NSOrderedSame;
            }
            return left.bitrate > right.bitrate ? NSOrderedAscending : NSOrderedDescending;
        }].firstObject;
}

// A title and author from where the download started (a playlist row), for
// responses that come back without them (the TV client's).
static const void *YTMACEFallbackTitleKey = &YTMACEFallbackTitleKey;
static const void *YTMACEFallbackAuthorKey = &YTMACEFallbackAuthorKey;

+ (void)setFallbackTitle:(NSString *)title author:(NSString *)author forResponse:(id)playerResponse {
    if (playerResponse == nil) return;
    objc_setAssociatedObject(playerResponse, YTMACEFallbackTitleKey, title, OBJC_ASSOCIATION_COPY_NONATOMIC);
    objc_setAssociatedObject(playerResponse, YTMACEFallbackAuthorKey, author, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

+ (NSString *)titleFromPlayerResponse:(id)playerResponse {
    id details = YTMACEVideoDetails(playerResponse);
    NSString *title = YTMACEStringValue(YTMACEStreamObject(
        details, @[@"title", @"videoTitle", @"headline"]));
    if (title.length != 0) return title;
    NSString *fallback = playerResponse ? objc_getAssociatedObject(playerResponse, YTMACEFallbackTitleKey) : nil;
    return fallback.length != 0 ? fallback : @"YouTube Video";
}

+ (NSString *)authorFromPlayerResponse:(id)playerResponse {
    id details = YTMACEVideoDetails(playerResponse);
    NSString *author = YTMACEStringValue(YTMACEStreamObject(
        details, @[@"author", @"channelTitle", @"ownerChannelName"]));
    if (author.length != 0) return author;
    NSString *fallback = playerResponse ? objc_getAssociatedObject(playerResponse, YTMACEFallbackAuthorKey) : nil;
    return fallback.length != 0 ? fallback : @"YouTube";
}

+ (NSString *)descriptionFromPlayerResponse:(id)playerResponse {
    id details = YTMACEVideoDetails(playerResponse);
    id description = YTMACEStreamObject(details,
        @[@"shortDescription", @"videoDescription", @"descriptionText"]);
    return [description isKindOfClass:NSString.class]
        ? description : @"";
}

+ (NSString *)videoIDFromPlayerResponse:(id)playerResponse {
    id details = YTMACEVideoDetails(playerResponse);
    id videoID = YTMACEStreamObject(details, @[@"videoId", @"videoID"]);
    if (![videoID isKindOfClass:NSString.class] || [videoID length] == 0) {
        videoID = YTMACEStreamObject(playerResponse, @[@"videoId", @"videoID"]);
    }
    return [videoID isKindOfClass:NSString.class] ? videoID : nil;
}

+ (NSURL *)thumbnailURLFromPlayerResponse:(id)playerResponse {
    id details = YTMACEVideoDetails(playerResponse);
    id thumbnail = YTMACEStreamObject(details, @[@"thumbnail"]);
    NSArray *items = YTMACEArrayValue(thumbnail, @[@"thumbnailsArray", @"thumbnails"]);
    id candidate = items.lastObject;
    return YTMACEURLValue(YTMACEStreamObject(candidate, @[@"URL", @"url"]));
}

@end
