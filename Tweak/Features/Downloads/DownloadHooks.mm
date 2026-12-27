#import "../Interface/AiSList.h"
#import "DownloadCoordinator.h"
#import "DownloadLog.h"
#import "SABRDownloader.h"
#import "StreamResolver.h"
#import "../../YTMACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../../UI/Notice.h"
#import "../../Runtime/Localization.h"
#import "../../UI/OverlayButtonHost.h"
#import "../../UI/Assets.h"
#import <objc/message.h>
#import <objc/runtime.h>

UIImage *YTMACEDownloadGlyphImage(void) {
    UIImageSymbolConfiguration *configuration =
        [UIImageSymbolConfiguration configurationWithPointSize:22.0
                                                        weight:UIImageSymbolWeightMedium];
    UIImage *image = [YTMACEDownloadTabImage(NO)
        imageByApplyingSymbolConfiguration:configuration];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static IMP OriginalSetPlayerResponse;
static IMP OriginalSetPoToken;
static IMP OriginalMintWithVideoID;
static IMP OriginalMakePlayerRequest;
static IMP OriginalMakePlaybackRequest;
static IMP OriginalMakePrefetchPlayerRequest;
static IMP OriginalFactoryRequest;
static IMP OriginalFactoryRequestExtended;
static IMP OriginalOnesieRequest;
static IMP OriginalOnesieRequestAsync;
static IMP OriginalOnesieRequestCompletion;
static IMP OriginalHAMBuildURLRequest;
static id YTMACELastPlayerService;
static id YTMACELastPlayerRequest;
static id YTMACELastPlaybackRequest;
static id YTMACELastPlayerFactory;
static id YTMACELastRequestProperties;
static NSMutableDictionary<NSString *, NSArray *> *YTMACEPlayerRequests;
static NSMutableDictionary<NSString *, id> *YTMACEPlaybackRequests;
static NSInteger YTMACEPlayerHookAttempts;
static NSString *YTMACELastCapturedVideoID;
id YTMACELatestPlayerAuthorization;

NSString *YTMACELastVideoID(void) {
    return [YTMACELastCapturedVideoID copy];
}
static NSString *YTMACERequestVideoID(id request);
static void YTMACEPersistPlayerRequest(id request);
static BOOL YTMACEUsingRestoredRequest;
static id YTMACECopyObject(id object);

static NSURLRequest *YTMACEURLRequestFromObject(id object) {
    if ([object isKindOfClass:NSURLRequest.class]) return object;
    SEL builder = NSSelectorFromString(@"buildURLRequest");
    if ([object respondsToSelector:builder]) {
        id result = ((id (*)(id, SEL))objc_msgSend)(object, builder);
        if ([result isKindOfClass:NSURLRequest.class]) return result;
    }
    return nil;
}

@interface YTMACEOnesieSessionState : NSObject
@property(nonatomic, strong) id factory;
@property(nonatomic, strong) id playerRequest;
@property(nonatomic, strong, nullable) id authorization;
@property(nonatomic, strong) id dataLoader;
@property(nonatomic, strong) id context;
@property(nonatomic, strong) id cryptor;
@property(nonatomic, copy) NSString *videoID;
@property(nonatomic, assign) NSInteger observedRequestNumber;
@property(nonatomic, assign) NSInteger nextRequestNumber;
@property(nonatomic, assign) BOOL asynchronous;
@property(nonatomic, strong) NSDate *capturedAt;
@end

@implementation YTMACEOnesieSessionState
@end

static NSMutableDictionary<NSString *, YTMACEOnesieSessionState *> *
    YTMACEOnesieSessions;
static YTMACEOnesieSessionState *YTMACELastOnesieSession;

static void YTMACEPruneOnesieSessions(void) {
    NSDate *cutoff = [NSDate dateWithTimeIntervalSinceNow:-900.0];
    NSMutableArray<NSString *> *expired = [NSMutableArray array];
    for (NSString *key in YTMACEOnesieSessions) {
        YTMACEOnesieSessionState *state = YTMACEOnesieSessions[key];
        if ([state.capturedAt compare:cutoff] == NSOrderedAscending) {
            [expired addObject:key];
        }
    }
    [YTMACEOnesieSessions removeObjectsForKeys:expired];
    if (YTMACEOnesieSessions.count <= 16) return;
    NSArray<NSString *> *keys = [YTMACEOnesieSessions keysSortedByValueUsingComparator:
        ^NSComparisonResult(YTMACEOnesieSessionState *left,
                            YTMACEOnesieSessionState *right) {
            return [left.capturedAt compare:right.capturedAt];
        }];
    NSUInteger removeCount = YTMACEOnesieSessions.count - 16;
    [YTMACEOnesieSessions removeObjectsForKeys:
        [keys subarrayWithRange:NSMakeRange(0, removeCount)]];
}

static void YTMACECaptureOnesieSession(id factory,
                                       id playerRequest,
                                       id authorization,
                                       id dataLoader,
                                       id context,
                                       id cryptor,
                                       NSInteger requestNumber,
                                       BOOL asynchronous) {
    if (factory == nil || playerRequest == nil || dataLoader == nil ||
        context == nil || cryptor == nil) {
        return;
    }
    NSString *videoID = YTMACERequestVideoID(playerRequest);
    if (videoID.length == 0) videoID = YTMACELastCapturedVideoID;
    YTMACEOnesieSessionState *state = [YTMACEOnesieSessionState new];
    state.factory = factory;
    state.playerRequest = YTMACECopyObject(playerRequest);
    state.authorization = YTMACECopyObject(authorization);
    if (authorization != nil) YTMACELatestPlayerAuthorization = authorization;
    state.dataLoader = dataLoader;
    state.context = context;
    state.cryptor = cryptor;
    state.videoID = videoID ?: @"";
    state.observedRequestNumber = requestNumber;
    state.nextRequestNumber = requestNumber + 1;
    state.asynchronous = asynchronous;
    state.capturedAt = NSDate.date;
    @synchronized (YTMACESABRDownloader.class) {
        if (YTMACEOnesieSessions == nil) {
            YTMACEOnesieSessions = [NSMutableDictionary dictionary];
        }
        YTMACELastOnesieSession = state;
        if (videoID.length != 0) YTMACEOnesieSessions[videoID] = state;
        YTMACEPruneOnesieSessions();
    }
}

static YTMACEOnesieSessionState *YTMACEOnesieSessionForVideo(
    NSString *videoID) {
    @synchronized (YTMACESABRDownloader.class) {
        YTMACEPruneOnesieSessions();
        YTMACEOnesieSessionState *state = YTMACEOnesieSessions[videoID];
        if (state != nil) return state;
        if (YTMACELastOnesieSession.videoID.length == 0 ||
            [YTMACELastOnesieSession.videoID isEqualToString:videoID]) {
            return YTMACELastOnesieSession;
        }
        return nil;
    }
}

BOOL YTMACEHasNativeOnesieSession(NSString *videoID) {
    return YTMACEOnesieSessionForVideo(videoID) != nil;
}

void YTMACEBuildNativeOnesieRequest(
    NSString *videoID,
    YTMACENativeRequestCompletion completion) {
    YTMACEOnesieSessionState *state = YTMACEOnesieSessionForVideo(videoID);
    if (state == nil) {
        completion(nil, NSNotFound, [NSError errorWithDomain:@"YTMACEOnesie"
            code:1 userInfo:@{NSLocalizedDescriptionKey:
                @"No native Onesie session is available."}]);
        return;
    }
    NSInteger requestNumber = 0;
    @synchronized (YTMACESABRDownloader.class) {
        requestNumber = MAX(state.nextRequestNumber,
            state.observedRequestNumber + 1);
        state.nextRequestNumber = requestNumber + 1;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (state.asynchronous && OriginalOnesieRequestAsync != NULL) {
            void (^nativeCompletion)(id, NSError *) = ^(id result, NSError *error) {
                NSURLRequest *request = YTMACEURLRequestFromObject(result);
                if (request != nil) YTMACESABRSetNativeRequest(request);
                completion(request, requestNumber, error);
            };
            ((void (*)(id, SEL, id, id, id, id, id, NSInteger, id))
                OriginalOnesieRequestAsync)(
                    state.factory,
                    NSSelectorFromString(
                        @"onesieRequestForPlayerRequest:authorization:dataLoader:"
                         "context:cryptor:requestNumber:completionHandler:"),
                    YTMACECopyObject(state.playerRequest), state.authorization,
                    state.dataLoader, state.context, state.cryptor,
                    requestNumber, nativeCompletion);
            return;
        }
        if (OriginalOnesieRequest != NULL) {
            NSError *error = nil;
            id result = ((id (*)(id, SEL, id, id, id, id, NSInteger, NSError **))
                OriginalOnesieRequest)(
                    state.factory,
                    NSSelectorFromString(
                        @"onesieRequestForPlayerRequest:dataLoader:context:"
                         "cryptor:requestNumber:error:"),
                    YTMACECopyObject(state.playerRequest), state.dataLoader,
                    state.context, state.cryptor, requestNumber, &error);
            NSURLRequest *request = YTMACEURLRequestFromObject(result);
            if (request != nil) YTMACESABRSetNativeRequest(request);
            completion(request, requestNumber, error);
            return;
        }
        completion(nil, requestNumber, [NSError errorWithDomain:@"YTMACEOnesie"
            code:2 userInfo:@{NSLocalizedDescriptionKey:
                @"YouTube's native Onesie factory is unavailable."}]);
    });
}

// Newer YouTube versions renamed this to MLOnesieRequestFactoryImpl.
static NSString *YTMACEOnesieFactoryClass(void) {
    return NSClassFromString(@"MLOnesieRequestFactoryImpl") != Nil ? @"MLOnesieRequestFactoryImpl"
                                                                    : @"MLOnesieRequestFactory";
}

static id YTMACEOnesieRequest(id receiver,
                              SEL selector,
                              id playerRequest,
                              id dataLoader,
                              id context,
                              id cryptor,
                              NSInteger requestNumber,
                              NSError **error) {
    if (YTMACEPlaybackFixMode() == 2) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:@"YTMACEHLS" code:1
                userInfo:@{NSLocalizedDescriptionKey: @"Onesie is off for HLS streams."}];
        }
        return nil;
    }
    id result = OriginalOnesieRequest != NULL
        ? ((id (*)(id, SEL, id, id, id, id, NSInteger, NSError **))OriginalOnesieRequest)(
            receiver, selector, playerRequest, dataLoader, context, cryptor,
            requestNumber, error)
        : nil;
    NSURLRequest *builtRequest = YTMACEURLRequestFromObject(result);
    if (builtRequest != nil) {
        NSURLRequest *request = builtRequest;
        YTMACESABRSetNativeRequest(request);
    }
    YTMACECaptureOnesieSession(receiver, playerRequest, nil, dataLoader,
        context, cryptor, requestNumber, NO);
    return result;
}

static void YTMACEOnesieRequestAsync(id receiver,
                                     SEL selector,
                                     id playerRequest,
                                     id authorization,
                                     id dataLoader,
                                     id context,
                                     id cryptor,
                                     NSInteger requestNumber,
                                     void (^completion)(id, NSError *)) {
    if (YTMACEPlaybackFixMode() == 2) {
        if (completion != nil) {
            completion(nil, [NSError errorWithDomain:@"YTMACEHLS" code:1
                userInfo:@{NSLocalizedDescriptionKey: @"Onesie is off for HLS streams."}]);
        }
        return;
    }
    void (^wrapped)(id, NSError *) = ^(id result, NSError *error) {
        NSURLRequest *builtRequest = YTMACEURLRequestFromObject(result);
        if (builtRequest != nil) {
            NSURLRequest *request = builtRequest;
            YTMACESABRSetNativeRequest(request);
        }
        YTMACECaptureOnesieSession(receiver, playerRequest, authorization,
            dataLoader, context, cryptor, requestNumber, YES);
        if (completion != nil) completion(result, error);
    };
    if (OriginalOnesieRequestAsync != NULL) {
        ((void (*)(id, SEL, id, id, id, id, id, NSInteger, id))OriginalOnesieRequestAsync)(
            receiver, selector, playerRequest, authorization, dataLoader, context,
            cryptor, requestNumber, wrapped);
    }
}

static void YTMACEOnesieRequestCompletion(id receiver,
                                          SEL selector,
                                          id request,
                                          id error) {
    NSURLRequest *builtRequest = YTMACEURLRequestFromObject(request);
    if (builtRequest != nil) {
        NSURLRequest *URLRequest = builtRequest;
        YTMACESABRSetNativeRequest(URLRequest);
    }
    if (OriginalOnesieRequestCompletion != NULL) {
        ((void (*)(id, SEL, id, id))OriginalOnesieRequestCompletion)(
            receiver, selector, request, error);
    }
}

static id YTMACEHAMBuildURLRequest(id receiver, SEL selector) {
    id result = OriginalHAMBuildURLRequest != NULL
        ? ((id (*)(id, SEL))OriginalHAMBuildURLRequest)(receiver, selector)
        : nil;
    if ([result isKindOfClass:NSURLRequest.class]) {
        NSURLRequest *request = result;
        NSString *host = request.URL.host.lowercaseString;
        if ([host containsString:@"googlevideo.com"] &&
            [request.HTTPMethod.uppercaseString isEqualToString:@"POST"]) {
            NSData *rawBody = nil;
            SEL bodySelector = NSSelectorFromString(@"HTTPBody");
            if ([receiver respondsToSelector:bodySelector]) {
                rawBody = ((id (*)(id, SEL))objc_msgSend)(receiver, bodySelector);
            }
            NSMutableURLRequest *nativeRequest = [request mutableCopy];
            if ([rawBody isKindOfClass:NSData.class] && rawBody.length != 0) {
                nativeRequest.HTTPBody = rawBody;
                [nativeRequest setValue:nil forHTTPHeaderField:@"Content-Encoding"];
            }
            YTMACESABRSetNativeRequest(nativeRequest);
            if (YTMACETVPlaybackEnabled()) return YTMACETVRewriteStreamRequest(request, rawBody);
        }
    }
    return result;
}

static id YTMACEGetValue(id object, NSArray<NSString *> *keys) {
    if (object == nil) return nil;
    for (NSString *key in keys) {
        SEL selector = NSSelectorFromString(key);
        if ([object respondsToSelector:selector]) {
            id value = ((id (*)(id, SEL))objc_msgSend)(object, selector);
            if (value != nil) return value;
        }
        @try {
            id value = [object valueForKey:key];
            if (value != nil) return value;
        } @catch (__unused NSException *exception) {
        }
    }
    return nil;
}

static BOOL YTMACESetValue(id object, NSString *key, id value) {
    if (object == nil || key.length == 0) return NO;
    NSString *first = [[key substringToIndex:1] uppercaseString];
    NSString *setterName = [NSString stringWithFormat:@"set%@%@:", first,
        [key substringFromIndex:1]];
    SEL setter = NSSelectorFromString(setterName);
    if ([object respondsToSelector:setter]) {
        ((void (*)(id, SEL, id))objc_msgSend)(object, setter, value);
        return YES;
    }
    @try {
        [object setValue:value forKey:key];
        return YES;
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

static id YTMACECopyObject(id object) {
    if ([object respondsToSelector:@selector(copyWithZone:)]) {
        return [object copy];
    }
    return object;
}

static NSString *YTMACERequestVideoID(id request) {
    id value = YTMACEGetValue(request, @[@"videoId", @"videoID", @"videoIdString"]);
    return [value isKindOfClass:NSString.class] ? value : nil;
}

static void YTMACECaptureService(id receiver, id request) {
    NSString *videoID = YTMACERequestVideoID(request);
    if (videoID.length != 0) YTMACELastCapturedVideoID = videoID;
    YTMACESABRSetCurrentVideoID(videoID);
    id requestCopy = YTMACECopyObject(request);
    @synchronized (YTMACESABRDownloader.class) {
        YTMACELastPlayerService = receiver;
        YTMACELastPlayerRequest = requestCopy;
        YTMACEUsingRestoredRequest = NO;
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
            YTMACEPersistPlayerRequest(requestCopy ?: request);
        });
        if (YTMACEPlayerRequests == nil) YTMACEPlayerRequests = [NSMutableDictionary dictionary];
        if (videoID.length != 0) {
            YTMACEPlayerRequests[videoID] = @[receiver, requestCopy ?: request];
        }
    }
}

static NSMutableDictionary<NSString *, id> *YTMACEPlayerResponses;
static NSMutableArray<NSString *> *YTMACEPlayerResponseOrder;

static NSString *YTMACEResponseVideoID(id response) {
    if (response == nil) return nil;
    id details = YTMACEGetValue(response, @[@"videoDetails"]);
    id value = YTMACEGetValue(details != nil ? details : response,
                              @[@"videoId", @"videoID", @"videoIdString"]);
    return [value isKindOfClass:NSString.class] ? value : nil;
}

__attribute__((unused))
static void YTMACEReportStreamingData(id response) {
    static NSUInteger logged = 0;
    if (response == nil || logged >= 2) return;
    SEL selector = NSSelectorFromString(@"streamingData");
    if (![response respondsToSelector:selector]) {
        YTMACEDownloadLog(@"spoof", @"player response has no streamingData (%@)",
                          NSStringFromClass([response class]));
        logged++;
        return;
    }
    id streaming = ((id (*)(id, SEL))objc_msgSend)(response, selector);
    if (streaming == nil) {
        YTMACEDownloadLog(@"spoof", @"player response streamingData nil");
        logged++;
        return;
    }
    logged++;
    NSString *text = [[streaming description]
        stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    while ([text containsString:@"  "]) {
        text = [text stringByReplacingOccurrencesOfString:@"  " withString:@" "];
    }
    const NSUInteger limit = 1500;
    for (NSUInteger offset = 0; offset < text.length && offset < limit * 3;
         offset += limit) {
        const NSUInteger length = MIN(limit, text.length - offset);
        YTMACEDownloadLog(@"spoof", @"streaming[%lu] %@",
                          (unsigned long)(offset / limit),
                          [text substringWithRange:NSMakeRange(offset, length)]);
    }
}

static void YTMACECachePlayerResponse(id response) {
    if (response == nil) return;
    NSString *videoID =
        [YTMACEStreamResolver videoIDFromPlayerResponse:response];
    if (videoID.length == 0) videoID = YTMACEResponseVideoID(response);
    if (videoID.length == 0) return;
    @synchronized (YTMACESABRDownloader.class) {
        if (YTMACEPlayerResponses == nil) {
            YTMACEPlayerResponses = [NSMutableDictionary dictionary];
            YTMACEPlayerResponseOrder = [NSMutableArray array];
        }
        if (YTMACEPlayerResponses[videoID] == nil) {
            [YTMACEPlayerResponseOrder addObject:videoID];
        }
        YTMACEPlayerResponses[videoID] = response;
        while (YTMACEPlayerResponseOrder.count > 8) {
            NSString *oldest = YTMACEPlayerResponseOrder.firstObject;
            [YTMACEPlayerResponseOrder removeObjectAtIndex:0];
            [YTMACEPlayerResponses removeObjectForKey:oldest];
        }
    }
}

void YTMACEStorePlayerResponse(NSString *videoID, id response) {
    if (videoID.length == 0 || response == nil) return;
    @synchronized (YTMACESABRDownloader.class) {
        if (YTMACEPlayerResponses == nil) {
            YTMACEPlayerResponses = [NSMutableDictionary dictionary];
            YTMACEPlayerResponseOrder = [NSMutableArray array];
        }
        if (YTMACEPlayerResponses[videoID] == nil) {
            [YTMACEPlayerResponseOrder addObject:videoID];
        }
        YTMACEPlayerResponses[videoID] = response;
        while (YTMACEPlayerResponseOrder.count > 8) {
            NSString *oldest = YTMACEPlayerResponseOrder.firstObject;
            [YTMACEPlayerResponseOrder removeObjectAtIndex:0];
            [YTMACEPlayerResponses removeObjectForKey:oldest];
        }
    }
}

// A retry needs a new response: the saved one's stream links may be dead.
void YTMACEForgetPlayerResponse(NSString *videoID) {
    if (videoID.length == 0) return;
    @synchronized (YTMACESABRDownloader.class) {
        [YTMACEPlayerResponses removeObjectForKey:videoID];
        [YTMACEPlayerResponseOrder removeObject:videoID];
    }
}

id YTMACECachedPlayerResponse(NSString *videoID) {
    if (videoID.length == 0) return nil;
    id original = YTMACEHLSOriginalResponse(videoID);
    if (original != nil) return original;
    @synchronized (YTMACESABRDownloader.class) {
        return YTMACEPlayerResponses[videoID];
    }
}

static id YTMACEObservedResponseBlock(id responseBlock) {
    if (responseBlock == nil) return nil;
    void (^original)(id, void *) = responseBlock;
    return [^(id playerResponse, void *cacheContext) {
        YTMACECachePlayerResponse(playerResponse);
        original(playerResponse, cacheContext);
    } copy];
}

static void YTMACEMakePlayerRequest(id receiver,
                                    SEL selector,
                                    id request,
                                    id responseBlock,
                                    id errorBlock) {
    YTMACECaptureService(receiver, request);
    if (YTMACETVPlaybackEnabled()) YTMACETVPrefetch(YTMACERequestVideoID(request));
    YTMACEMusicDislikePrefetch(YTMACERequestVideoID(request));
    if (OriginalMakePlayerRequest != NULL) {
        ((void (*)(id, SEL, id, id, id))OriginalMakePlayerRequest)(
            receiver, selector, request,
            YTMACEObservedResponseBlock(responseBlock), errorBlock
        );
    }
}

static id YTMACEMakePlaybackRequest(id receiver,
                                    SEL selector,
                                    id request,
                                    id responseBlock,
                                    id errorBlock) {
    YTMACECaptureService(receiver, request);
    if (YTMACETVPlaybackEnabled()) YTMACETVPrefetch(YTMACERequestVideoID(request));
    YTMACEMusicDislikePrefetch(YTMACERequestVideoID(request));
    @synchronized (YTMACESABRDownloader.class) {
        YTMACELastPlaybackRequest = YTMACECopyObject(request);
        NSString *videoID = YTMACERequestVideoID(request);
        if (YTMACEPlaybackRequests == nil) {
            YTMACEPlaybackRequests = [NSMutableDictionary dictionary];
        }
        if (videoID.length != 0) {
            YTMACEPlaybackRequests[videoID] = YTMACECopyObject(request);
        }
    }
    return OriginalMakePlaybackRequest != NULL
        ? ((id (*)(id, SEL, id, id, id))OriginalMakePlaybackRequest)(
            receiver, selector, request,
            YTMACEObservedResponseBlock(responseBlock), errorBlock)
        : nil;
}

static void YTMACEMakePrefetchPlayerRequest(id receiver,
                                            SEL selector,
                                            id request,
                                            id responseBlock,
                                            id errorBlock) {
    YTMACECaptureService(receiver, request);
    if (OriginalMakePrefetchPlayerRequest != NULL) {
        ((void (*)(id, SEL, id, id, id))OriginalMakePrefetchPlayerRequest)(
            receiver, selector, request, responseBlock, errorBlock
        );
    }
}

static void YTMACECaptureFactory(id receiver, id request, id properties, id result) {
    NSString *videoID = YTMACERequestVideoID(request);
    if (videoID.length != 0) YTMACELastCapturedVideoID = videoID;
    YTMACESABRSetCurrentVideoID(videoID);
    @synchronized (YTMACESABRDownloader.class) {
        YTMACELastPlayerFactory = receiver;
        YTMACELastPlayerRequest = YTMACECopyObject(request);
        YTMACEUsingRestoredRequest = NO;
        id persistCopy = YTMACELastPlayerRequest;
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
            YTMACEPersistPlayerRequest(persistCopy);
        });
        YTMACELastRequestProperties = properties;
        if (videoID.length != 0 && YTMACELastPlayerService != nil) {
            if (YTMACEPlayerRequests == nil) {
                YTMACEPlayerRequests = [NSMutableDictionary dictionary];
            }
            YTMACEPlayerRequests[videoID] = @[
                YTMACELastPlayerService, YTMACECopyObject(request)
            ];
            if (YTMACELastPlaybackRequest != nil) {
                if (YTMACEPlaybackRequests == nil) {
                    YTMACEPlaybackRequests = [NSMutableDictionary dictionary];
                }
                YTMACEPlaybackRequests[videoID] =
                    YTMACECopyObject(YTMACELastPlaybackRequest);
            }
        }
    }
    static BOOL dumped = YES;
    if (!dumped) {
        dumped = YES;
        for (NSArray *pair in @[@[@"request", request ?: [NSNull null]],
                                @[@"result", result ?: [NSNull null]]]) {
            id value = pair[1];
            if (value == [NSNull null]) continue;
            NSString *text = [[value description]
                stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
            while ([text containsString:@"  "]) {
                text = [text stringByReplacingOccurrencesOfString:@"  "
                                                       withString:@" "];
            }
            const NSUInteger limit = 1800;
            for (NSUInteger offset = 0; offset < text.length && offset < limit * 3;
                 offset += limit) {
                const NSUInteger length = MIN(limit, text.length - offset);
                YTMACEDownloadLog(@"spoof", @"%@[%lu] %@", pair[0],
                                  (unsigned long)(offset / limit),
                                  [text substringWithRange:NSMakeRange(offset, length)]);
            }
        }
    }
}

static id YTMACEFactoryRequest(id receiver, SEL selector, id request, id properties) {
    YTMACESABRSetCurrentVideoID(YTMACERequestVideoID(request));
    id result = OriginalFactoryRequest != NULL
        ? ((id (*)(id, SEL, id, id))OriginalFactoryRequest)(receiver, selector, request, properties)
        : nil;
    YTMACECaptureFactory(receiver, request, properties, result);
    return result;
}

static id YTMACEFactoryRequestExtended(id receiver,
                                       SEL selector,
                                       id request,
                                       id properties,
                                       BOOL relaxation,
                                       id cacheToken,
                                       BOOL skipCache) {
    YTMACESABRSetCurrentVideoID(YTMACERequestVideoID(request));
    id result = OriginalFactoryRequestExtended != NULL
        ? ((id (*)(id, SEL, id, id, BOOL, id, BOOL))OriginalFactoryRequestExtended)(
            receiver, selector, request, properties, relaxation, cacheToken, skipCache)
        : nil;
    YTMACECaptureFactory(receiver, request, properties, result);
    return result;
}

static id YTMACELastInnerTubeContext;
static IMP OriginalContextShort;
static IMP OriginalContextMedium;
static IMP OriginalContextLong;

static void YTMACECaptureContext(id context) {
    if (context == nil) return;
    @synchronized (YTMACESABRDownloader.class) {
        if (YTMACELastInnerTubeContext == nil) {
        }
        YTMACELastInnerTubeContext = context;
    }
}

static id YTMACEContextShort(id receiver, SEL selector, id pageID,
                             BOOL incognito, int criticality, id tracking,
                             BOOL sendIdentifier, long long serviceType) {
    id result = OriginalContextShort == NULL ? nil :
        ((id (*)(id, SEL, id, BOOL, int, id, BOOL, long long))OriginalContextShort)(
            receiver, selector, pageID, incognito, criticality, tracking,
            sendIdentifier, serviceType);
    YTMACECaptureContext(result);
    return result;
}

static id YTMACEContextMedium(id receiver, SEL selector, id pageID,
                              BOOL incognito, int criticality, id tracking,
                              BOOL sendIdentifier, id nonce, id jars,
                              id attestation, long long serviceType) {
    id result = OriginalContextMedium == NULL ? nil :
        ((id (*)(id, SEL, id, BOOL, int, id, BOOL, id, id, id, long long))
            OriginalContextMedium)(receiver, selector, pageID, incognito,
                criticality, tracking, sendIdentifier, nonce, jars,
                attestation, serviceType);
    YTMACECaptureContext(result);
    return result;
}

static id YTMACEContextLong(id receiver, SEL selector, id pageID,
                            BOOL incognito, int criticality, id tracking,
                            BOOL sendIdentifier, id nonce, id jars,
                            id attestation, id reauth, long long serviceType,
                            BOOL isPrefetch) {
    id result = OriginalContextLong == NULL ? nil :
        ((id (*)(id, SEL, id, BOOL, int, id, BOOL, id, id, id, id, long long, BOOL))
            OriginalContextLong)(receiver, selector, pageID, incognito,
                criticality, tracking, sendIdentifier, nonce, jars, attestation,
                reauth, serviceType, isPrefetch);
    YTMACECaptureContext(result);
    return result;
}

static IMP OriginalPlayerServiceInit;

static id YTMACEPlayerServiceInit(id receiver, SEL selector) {
    id result = OriginalPlayerServiceInit == NULL ? receiver :
        ((id (*)(id, SEL))OriginalPlayerServiceInit)(receiver, selector);
    if (result != nil) {
        @synchronized (YTMACESABRDownloader.class) {
            if (YTMACELastPlayerService == nil) {
                YTMACELastPlayerService = result;
            }
        }
    }
    return result;
}

static void YTMACEInstallPlayerServiceHook(void) {
    YTMACEInstallInstanceHook(@"YTPlayerService", @"init",
                              (IMP)YTMACEPlayerServiceInit,
                              &OriginalPlayerServiceInit);
    YTMACEInstallInstanceHook(@"YTAccountScopedInnerTubeContextFactory",
        @"contextWithPageID:isIncognitoActive:criticality:clickTrackingInfo:sendDeviceIdentifier:serviceType:",
        (IMP)YTMACEContextShort, &OriginalContextShort);
    YTMACEInstallInstanceHook(@"YTAccountScopedInnerTubeContextFactory",
        @"contextWithPageID:isIncognitoActive:criticality:clickTrackingInfo:sendDeviceIdentifier:clientScreenNonce:consistencyTokenJars:attestationResponseData:serviceType:",
        (IMP)YTMACEContextMedium, &OriginalContextMedium);
    YTMACEInstallInstanceHook(@"YTAccountScopedInnerTubeContextFactory",
        @"contextWithPageID:isIncognitoActive:criticality:clickTrackingInfo:sendDeviceIdentifier:clientScreenNonce:consistencyTokenJars:attestationResponseData:reauthProofToken:serviceType:isPrefetch:",
        (IMP)YTMACEContextLong, &OriginalContextLong);
    BOOL serviceInstalled = YTMACEInstallInstanceHook(
        @"YTPlayerService",
        @"makePlayerRequest:responseBlock:errorBlock:",
        (IMP)YTMACEMakePlayerRequest,
        &OriginalMakePlayerRequest
    );
    BOOL playbackInstalled = YTMACEInstallInstanceHook(
        @"YTPlayerService",
        @"makePlaybackRequest:responseBlock:errorBlock:",
        (IMP)YTMACEMakePlaybackRequest,
        &OriginalMakePlaybackRequest
    );
    BOOL prefetchInstalled = YTMACEInstallInstanceHook(
        @"YTPlayerService",
        @"makePrefetchPlayerRequest:responseBlock:errorBlock:",
        (IMP)YTMACEMakePrefetchPlayerRequest,
        &OriginalMakePrefetchPlayerRequest
    );
    BOOL factoryInstalled = YTMACEInstallInstanceHook(
        @"YTPlayerRequestFactoryImpl",
        @"requestForPlayerWithPlayerRequest:URLRequestProperties:",
        (IMP)YTMACEFactoryRequest,
        &OriginalFactoryRequest
    );
    BOOL extendedInstalled = YTMACEInstallInstanceHook(
        @"YTPlayerRequestFactoryImpl",
        @"requestForPlayerWithPlayerRequest:URLRequestProperties:enablePlayerResponseCacheKeyRelaxation:playerResponseCacheToken:skipInnertubeCacheLookup:",
        (IMP)YTMACEFactoryRequestExtended,
        &OriginalFactoryRequestExtended
    );
    BOOL onesieInstalled = YTMACEInstallInstanceHook(
        YTMACEOnesieFactoryClass(),
        @"onesieRequestForPlayerRequest:dataLoader:context:cryptor:requestNumber:error:",
        (IMP)YTMACEOnesieRequest,
        &OriginalOnesieRequest
    );
    BOOL onesieAsyncInstalled = YTMACEInstallInstanceHook(
        YTMACEOnesieFactoryClass(),
        @"onesieRequestForPlayerRequest:authorization:dataLoader:context:cryptor:requestNumber:completionHandler:",
        (IMP)YTMACEOnesieRequestAsync,
        &OriginalOnesieRequestAsync
    );
    BOOL onesieCompletionInstalled = YTMACEInstallInstanceHook(
        @"MLOnesieUMPFetcherTask",
        @"onRequestFactoryCompletionWithRequest:error:",
        (IMP)YTMACEOnesieRequestCompletion,
        &OriginalOnesieRequestCompletion
    );
    BOOL HAMRequestInstalled = YTMACEInstallInstanceHook(
        @"HAMDataLoadRequest",
        @"buildURLRequest",
        (IMP)YTMACEHAMBuildURLRequest,
        &OriginalHAMBuildURLRequest
    );
    if (serviceInstalled && playbackInstalled && prefetchInstalled &&
        factoryInstalled && extendedInstalled && onesieInstalled &&
        onesieAsyncInstalled && onesieCompletionInstalled && HAMRequestInstalled) {
        YTMACEDownloadLog(@"reload", @"player path hooked");
        return;
    }
    YTMACEPlayerHookAttempts += 1;
    if (YTMACEPlayerHookAttempts >= 30) {
        YTMACEDownloadLog(@"reload", @"player path unavailable service=%d playback=%d prefetch=%d factory=%d extended=%d onesie=%d async=%d completion=%d ham=%d",
            serviceInstalled, playbackInstalled, prefetchInstalled,
            factoryInstalled, extendedInstalled, onesieInstalled,
            onesieAsyncInstalled, onesieCompletionInstalled, HAMRequestInstalled);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)NSEC_PER_SEC),
        dispatch_get_main_queue(), ^{ YTMACEInstallPlayerServiceHook(); });
}

void YTMACEPreparePlayerWithRoute(NSString *videoID,
                                  BOOL forcePlayerRoute,
                                  YTMACEPlayerReloadCompletion completion) {
    id service = nil;
    id request = nil;
    id playbackRequest = nil;
    @synchronized (YTMACESABRDownloader.class) {
        NSArray *pair = YTMACEPlayerRequests[videoID];
        service = pair.count > 0 ? pair[0] : nil;
        request = pair.count > 1 ? pair[1] : nil;
        playbackRequest = YTMACEPlaybackRequests[videoID];
        if (service == nil &&
            [YTMACERequestVideoID(YTMACELastPlayerRequest) isEqualToString:videoID]) {
            service = YTMACELastPlayerService;
            request = YTMACELastPlayerRequest;
            playbackRequest = YTMACELastPlaybackRequest;
        }
    }
    if (service == nil || request == nil) {
        NSError *error = [NSError errorWithDomain:@"YTMACEPlayerPrepare" code:1
            userInfo:@{NSLocalizedDescriptionKey:
                @"YouTube has not created a player request for this video."}];
        completion(nil, error);
        return;
    }
    if (forcePlayerRoute) playbackRequest = nil;
    YTMACESABRSetCurrentVideoID(videoID);
    YTMACEDownloadLog(@"prepare", @"native request video=%@ route=%@", videoID,
        playbackRequest != nil && OriginalMakePlaybackRequest != NULL
            ? @"playback" : @"player");
    dispatch_async(dispatch_get_main_queue(), ^{
        void (^response)(id, id) = ^(id playerResponse, __unused id cacheContext) {
            completion(YTMACEHLSOriginalResponse(videoID) ?: playerResponse, nil);
        };
        void (^failure)(NSError *) = ^(NSError *error) {
            completion(nil, error);
        };
        if (playbackRequest != nil && OriginalMakePlaybackRequest != NULL) {
            ((id (*)(id, SEL, id, id, id))OriginalMakePlaybackRequest)(
                service,
                NSSelectorFromString(@"makePlaybackRequest:responseBlock:errorBlock:"),
                YTMACECopyObject(playbackRequest), response, failure);
        } else if (OriginalMakePlayerRequest != NULL) {
            ((void (*)(id, SEL, id, id, id))OriginalMakePlayerRequest)(
                service,
                NSSelectorFromString(@"makePlayerRequest:responseBlock:errorBlock:"),
                YTMACECopyObject(request), response, failure);
        } else {
            NSError *error = [NSError errorWithDomain:@"YTMACEPlayerPrepare" code:2
                userInfo:@{NSLocalizedDescriptionKey:
                    @"YouTube's player service is unavailable."}];
            completion(nil, error);
        }
    });
}

void YTMACEPreparePlayer(NSString *videoID,
                         YTMACEPlayerReloadCompletion completion) {
    YTMACEPreparePlayerWithRoute(videoID, NO, completion);
}

static NSURL *YTMACERequestSeedURL(void) {
    return [YTMACEApplicationSupportDirectory()
        URLByAppendingPathComponent:@"player-request.pb"];
}

static void YTMACEPersistPlayerRequest(id request) {
    static NSTimeInterval lastWrite;
    NSTimeInterval now = NSDate.date.timeIntervalSinceReferenceDate;
    if (now - lastWrite < 60.0) return;
    if (![request respondsToSelector:NSSelectorFromString(@"data")]) {
        return;
    }
    NSData *encoded = ((id (*)(id, SEL))objc_msgSend)(
        request, NSSelectorFromString(@"data"));
    if (![encoded isKindOfClass:NSData.class] || encoded.length == 0) return;
    lastWrite = now;
    [encoded writeToURL:YTMACERequestSeedURL() atomically:YES];
}

NSString *YTMACEPlayerOnBehalfOfUser(void) {
    id request = nil;
    @synchronized (YTMACESABRDownloader.class) {
        request = YTMACELastPlayerRequest;
    }
    if (request == nil) return nil;
    @try {
        id value = [request valueForKeyPath:@"context.user.onBehalfOfUser"];
        return [value isKindOfClass:NSString.class] && [value length] != 0 ? value : nil;
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

void YTMACEDiscardRestoredRequest(void) {
    BOOL restored = NO;
    @synchronized (YTMACESABRDownloader.class) {
        restored = YTMACEUsingRestoredRequest;
        if (restored) {
            YTMACELastPlayerRequest = nil;
            YTMACEUsingRestoredRequest = NO;
        }
    }
    if (!restored) return;
    [NSFileManager.defaultManager removeItemAtURL:YTMACERequestSeedURL()
                                            error:NULL];
    YTMACEDownloadLog(@"resolve", @"discarded stale player request seed");
}

void YTMACERestorePlayerRequest(void) {
    @synchronized (YTMACESABRDownloader.class) {
        if (YTMACELastPlayerRequest != nil) return;
    }
    NSData *encoded = [NSData dataWithContentsOfURL:YTMACERequestSeedURL()];
    if (encoded.length == 0) return;
    Class requestClass = NSClassFromString(@"YTIPlayerRequest");
    SEL parse = NSSelectorFromString(@"parseFromData:error:");
    if (requestClass == Nil || ![requestClass respondsToSelector:parse]) return;
    NSError *error = nil;
    id restored = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(
        requestClass, parse, encoded, &error);
    if (restored == nil) {
        YTMACEDownloadLog(@"resolve", @"request seed parse failed error=%@",
            error.localizedDescription ?: @"unknown");
        return;
    }
    @synchronized (YTMACESABRDownloader.class) {
        YTMACELastPlayerRequest = restored;
        YTMACEUsingRestoredRequest = YES;
    }
    YTMACEDownloadLog(@"resolve", @"restored player request bytes=%lu",
        (unsigned long)encoded.length);
}

static IMP OriginalOfflineVideoExecute;
static IMP OriginalOfflineVideoExecuteCompletion;

static __weak UIView *YTMACEMenuSourceView;

static void YTMACECaptureMenuSource(id view) {
    if ([view isKindOfClass:UIView.class]) {
        YTMACEMenuSourceView = view;
    }
}

static IMP OriginalShowMenuCompletion;
static IMP OriginalShowMenuSkipCompletion;
static IMP OriginalActionsForRenderersLog;

static void YTMACEShowMenuCompletion(id receiver, SEL selector, id renderer,
                                     id view, id entry, id block, BOOL cancel,
                                     BOOL log, id responder, id completion) {
    YTMACECaptureMenuSource(view);
    if (OriginalShowMenuCompletion == NULL) return;
    YTMACEPrepareNativeMenu(view);
    ((void (*)(id, SEL, id, id, id, id, BOOL, BOOL, id, id))
        OriginalShowMenuCompletion)(receiver, selector, renderer, view, entry,
                                    block, cancel, log, responder, completion);
    YTMACEPrepareNativeMenu(nil);
}

static void YTMACEShowMenuSkipCompletion(id receiver, SEL selector, id renderer,
                                         id view, id entry, id block,
                                         BOOL cancel, BOOL log, BOOL skip,
                                         id responder, id completion) {
    YTMACECaptureMenuSource(view);
    if (OriginalShowMenuSkipCompletion == NULL) return;
    YTMACEPrepareNativeMenu(view);
    ((void (*)(id, SEL, id, id, id, id, BOOL, BOOL, BOOL, id, id))
        OriginalShowMenuSkipCompletion)(receiver, selector, renderer, view,
                                        entry, block, cancel, log, skip,
                                        responder, completion);
    YTMACEPrepareNativeMenu(nil);
}

static NSString *YTMACEMenuItemIcon(id renderer) {
    NSString *text = nil;
    @try {
        text = [renderer description];
    } @catch (__unused NSException *exception) {
        return nil;
    }
    NSRange range = [text rangeOfString:@"icon_type: "];
    if (range.location == NSNotFound) return nil;
    NSUInteger start = NSMaxRange(range);
    NSUInteger end = start;
    while (end < text.length) {
        unichar character = [text characterAtIndex:end];
        if (!((character >= 'A' && character <= 'Z') || character == '_' || (character >= '0' && character <= '9'))) break;
        end++;
    }
    return end > start ? [text substringWithRange:NSMakeRange(start, end - start)] : nil;
}

static id YTMACEFilteredMenuRenderers(id renderers) {
    if (![renderers isKindOfClass:NSArray.class] || [renderers count] == 0) return renderers;
    if (YTMACEDebugLogsEnabled()) {
        NSMutableArray *icons = [NSMutableArray array];
        for (id renderer in (NSArray *)renderers) [icons addObject:YTMACEMenuItemIcon(renderer) ?: NSStringFromClass([renderer class])];
        YTMACEDebugLog(@"menu", @"items %@", [icons componentsJoinedByString:@","]);
    }
    NSDictionary<NSString *, NSString *> *hidden = @{
        @"CAST_ICON": @"YTMACE.Preference.Menu.CastHidden",
        @"QUEUE_PLAY_NEXT": @"YTMACE.Preference.Menu.PlayNextHidden",
        @"QUEUE_PLAY_LAST": @"YTMACE.Preference.Menu.PlayLastHidden",
        @"ADD_TO_REMOTE_QUEUE": @"YTMACE.Preference.Menu.PlayLastHidden",
        @"FLAG": @"YTMACE.Preference.Menu.ReportHidden",
        @"ADD_TO_WATCH_LATER": @"YTMACE.Preference.Menu.WatchLaterHidden",
        @"BOOKMARK_BORDER": @"YTMACE.Preference.Menu.SaveHidden",
        @"OFFLINE_ADD": @"YTMACE.Preference.Menu.DownloadHidden",
        @"SHARE_ARROW": @"YTMACE.Preference.Menu.ShareHidden",
        @"HIDE": @"YTMACE.Preference.Menu.NotInterestedHidden",
        @"PERSON_CIRCLE_SLASH": @"YTMACE.Preference.Menu.DontRecommendHidden",
        @"OUTLINE_YOUTUBE_MUSIC": @"YTMACE.Preference.Menu.YouTubeMusicHidden"
    };
    BOOL any = NO;
    for (NSString *key in [NSSet setWithArray:hidden.allValues]) {
        if (YTMACEFeatureEnabled(key)) any = YES;
    }
    if (!any) return renderers;
    NSMutableArray *kept = [NSMutableArray arrayWithCapacity:[renderers count]];
    for (id renderer in (NSArray *)renderers) {
        NSString *key = hidden[YTMACEMenuItemIcon(renderer) ?: @""];
        if (key != nil && YTMACEFeatureEnabled(key)) continue;
        [kept addObject:renderer];
    }
    return kept.count == [renderers count] ? renderers : kept;
}

static id YTMACEActionsForRenderersLog(id receiver, SEL selector, id renderers,
                                       id view, id entry, BOOL log,
                                       id responder) {
    id allRenderers = renderers;
    renderers = YTMACEFilteredMenuRenderers(renderers);
    YTMACECaptureMenuSource(view);
    if (OriginalActionsForRenderersLog == NULL) return nil;
    id actions = ((id (*)(id, SEL, id, id, id, BOOL, id))OriginalActionsForRenderersLog)(
        receiver, selector, renderers, view, entry, log, responder);
    YTMACERouteSpeedMenuItem(renderers, actions, view, responder);
    return YTMACEAiSListAppendMenuAction(allRenderers, actions);
}

static UIView *YTMACEOverflowButtonInside(UIView *root) {
    if (root == nil || root.window == nil) return nil;
    NSString *identifier = root.accessibilityIdentifier.lowercaseString ?: @"";
    if ([identifier containsString:@"menu"] ||
        [identifier containsString:@"overflow"] ||
        [identifier containsString:@"action_button"]) {
        CGRect frame = root.bounds;
        if (CGRectGetWidth(frame) > 8.0 && CGRectGetWidth(frame) < 80.0 &&
            CGRectGetHeight(frame) > 8.0) {
            return root;
        }
    }
    for (UIView *child in root.subviews) {
        UIView *found = YTMACEOverflowButtonInside(child);
        if (found != nil) return found;
    }
    return nil;
}

static NSString *YTMACEOfflineCommandVideoID(id command) {
    for (NSString *name in @[@"offlineVideoEndpoint", @"offlineVideoCommand"]) {
        id endpoint = YTMACEGetValue(command, @[name]);
        id value = YTMACEGetValue(endpoint, @[@"videoId", @"videoID"]);
        if ([value isKindOfClass:NSString.class] && [value length] != 0) {
            return value;
        }
    }
    id direct = YTMACEGetValue(command, @[@"videoId", @"videoID"]);
    if ([direct isKindOfClass:NSString.class] && [direct length] != 0) {
        return direct;
    }
    NSString *dump = nil;
    @try {
        dump = [command description];
    } @catch (__unused NSException *exception) {
        return nil;
    }
    if (dump.length == 0) return nil;
    static NSRegularExpression *expression;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        expression = [NSRegularExpression
            regularExpressionWithPattern:
                @"video_?[Ii]d:\\s*\"([A-Za-z0-9_-]{11})\""
                                 options:0
                                   error:NULL];
    });
    NSTextCheckingResult *match = [expression firstMatchInString:dump options:0
        range:NSMakeRange(0, dump.length)];
    if (match != nil) {
        return [dump substringWithRange:[match rangeAtIndex:1]];
    }
    static NSRegularExpression *packed;
    static dispatch_once_t packedToken;
    dispatch_once(&packedToken, ^{
        packed = [NSRegularExpression
            regularExpressionWithPattern:@"\\\\n\\\\013([A-Za-z0-9_-]{11})"
                                 options:0
                                   error:NULL];
    });
    NSTextCheckingResult *packedMatch = [packed firstMatchInString:dump options:0
        range:NSMakeRange(0, dump.length)];
    if (packedMatch != nil) {
        return [dump substringWithRange:[packedMatch rangeAtIndex:1]];
    }
    YTMACEDownloadLog(@"feed", @"no video id in command dump=%@",
        dump.length > 300 ? [dump substringToIndex:300] : dump);
    return nil;
}

static BOOL YTMACEHandleFeedDownload(id command, id view, id sender) {
    const NSInteger placement = YTMACEDownloadPlacement();
    NSString *videoID = YTMACEOfflineCommandVideoID(command);
    UIView *anchor = [view isKindOfClass:UIView.class] ? view : nil;
    if (anchor.window == nil && [sender isKindOfClass:UIView.class]) {
        anchor = sender;
    }
    if (anchor.window == nil) {
        id senderView = YTMACEGetValue(sender, @[@"view", @"contentView", @"cell", @"_cell"]);
        if ([senderView respondsToSelector:@selector(contentView)] &&
            ![senderView isKindOfClass:UIView.class]) {
            senderView = YTMACEGetValue(senderView, @[@"contentView"]);
        }
        if ([senderView isKindOfClass:UIView.class]) {
            UIView *cell = senderView;
            UIView *overflow = YTMACEOverflowButtonInside(cell);
            anchor = overflow ?: cell;
        }
    }
    if (anchor.window == nil && YTMACEMenuSourceView.window != nil) {
        anchor = YTMACEMenuSourceView;
    }
    if (placement != 2 && placement != 3) return NO;
    if (videoID.length == 0) return NO;
    YTMACEShowNotice(YTMACELocalized(@"Preparing download"));
    YTMACEResolvePlayerResponse(videoID, ^(id response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (response == nil) {
                YTMACEDownloadLog(@"feed", @"resolve failed video=%@ error=%@",
                    videoID, error.localizedDescription ?: @"unknown");
                YTMACEShowNotice(YTMACELocalized(@"Download unavailable"));
                return;
            }
            [YTMACEDownloadCoordinator.sharedCoordinator
                showDownloadMenuForResponse:response
                                 sourceView:anchor];
        });
    });
    return YES;
}

static void YTMACEOfflineVideoExecute(id receiver, SEL selector, id command,
                                      id entry, id view, id sender) {
    if (YTMACEHandleFeedDownload(command, view, sender)) return;
    if (OriginalOfflineVideoExecute == NULL) return;
    ((void (*)(id, SEL, id, id, id, id))OriginalOfflineVideoExecute)(
        receiver, selector, command, entry, view, sender);
}

static IMP OriginalLegacyOfflineVideoExecute;

static void YTMACELegacyOfflineVideoExecute(id receiver, SEL selector, id command,
                                            id entry, id view, id sender) {
    if (YTMACEHandleFeedDownload(command, view, sender)) return;
    if (OriginalLegacyOfflineVideoExecute == NULL) return;
    ((void (*)(id, SEL, id, id, id, id))OriginalLegacyOfflineVideoExecute)(
        receiver, selector, command, entry, view, sender);
}

static void YTMACEOfflineVideoExecuteCompletion(id receiver, SEL selector,
                                                id command, id entry, id view,
                                                id sender, id block) {
    if (YTMACEHandleFeedDownload(command, view, sender)) return;
    if (OriginalOfflineVideoExecuteCompletion == NULL) return;
    ((void (*)(id, SEL, id, id, id, id, id))OriginalOfflineVideoExecuteCompletion)(
        receiver, selector, command, entry, view, sender, block);
}

void YTMACEInstallFeedDownloadHooks(void) {
    YTMACEInstallInstanceHook(@"YTMenuController",
        @"showMenuWithMenuRenderer:fromView:entry:dismissalBlock:addCancelAction:shouldLogItems:firstResponder:completion:",
        (IMP)YTMACEShowMenuCompletion, &OriginalShowMenuCompletion);
    YTMACEInstallInstanceHook(@"YTMenuController",
        @"showMenuWithMenuRenderer:fromView:entry:dismissalBlock:addCancelAction:shouldLogItems:skipCollapsedState:firstResponder:completion:",
        (IMP)YTMACEShowMenuSkipCompletion, &OriginalShowMenuSkipCompletion);
    YTMACEInstallInstanceHook(@"YTMenuController",
        @"actionsForRenderers:fromView:entry:shouldLogItems:firstResponder:",
        (IMP)YTMACEActionsForRenderersLog, &OriginalActionsForRenderersLog);
    BOOL a = YTMACEInstallInstanceHook(@"YTOfflineVideoEndpointCommandHandlerImpl",
        @"executeWithCommand:entry:fromView:sender:",
        (IMP)YTMACEOfflineVideoExecute, &OriginalOfflineVideoExecute);
    BOOL b = YTMACEInstallInstanceHook(@"YTOfflineVideoEndpointCommandHandlerImpl",
        @"executeWithCommand:entry:fromView:sender:completionBlock:",
        (IMP)YTMACEOfflineVideoExecuteCompletion,
        &OriginalOfflineVideoExecuteCompletion);
    BOOL legacy = NO;
    if (!a) {
        legacy = YTMACEInstallInstanceHook(@"YTOfflineVideoEndpointCommandHandler",
            @"executeWithCommand:entry:fromView:sender:",
            (IMP)YTMACELegacyOfflineVideoExecute, &OriginalLegacyOfflineVideoExecute);
    }
    YTMACEDownloadLog(@"feed", @"hooks execute=%d completion=%d legacy=%d", a, b, legacy);
}

BOOL YTMACEPlaybackTemplateReady(void) {
    @synchronized (YTMACESABRDownloader.class) {
        if (YTMACELastPlayerRequest == nil) return NO;
        if (YTMACELastPlayerService != nil) return YES;
    }
    return NSClassFromString(@"YTPlayerService") != Nil;
}

void YTMACEResolvePlayerResponse(NSString *videoID,
                                 YTMACEPlayerReloadCompletion completion) {
    if (videoID.length == 0) {
        completion(nil, [NSError errorWithDomain:@"YTMACEPlayerResolve" code:1
            userInfo:@{NSLocalizedDescriptionKey: @"No video identifier."}]);
        return;
    }
    id cached = YTMACECachedPlayerResponse(videoID);
    if (cached != nil) {
        YTMACEDownloadLog(@"resolve", @"cached video=%@", videoID);
        completion(cached, nil);
        return;
    }
    id service = nil;
    id sourceRequest = nil;
    @synchronized (YTMACESABRDownloader.class) {
        NSArray *pair = YTMACEPlayerRequests[videoID];
        if (pair.count > 1) {
            service = pair[0];
            sourceRequest = pair[1];
        } else {
            service = YTMACELastPlayerService;
            sourceRequest = YTMACELastPlayerRequest;
        }
    }
    if (service == nil) {
        Class serviceClass = NSClassFromString(@"YTPlayerService");
        if (serviceClass != Nil) {
            @try {
                service = [[serviceClass alloc] init];
            } @catch (__unused NSException *exception) {
                service = nil;
            }
            YTMACEDownloadLog(@"resolve", @"constructed player service=%d",
                service != nil);
            if (service != nil) {
                @synchronized (YTMACESABRDownloader.class) {
                    if (YTMACELastPlayerService == nil) {
                        YTMACELastPlayerService = service;
                    }
                }
            }
        }
    }
    if (sourceRequest == nil && YTMACELastInnerTubeContext != nil) {
        id built = [NSClassFromString(@"YTIPlayerRequest") new];
        if (YTMACESetValue(built, @"context",
                           YTMACECopyObject(YTMACELastInnerTubeContext))) {
            sourceRequest = built;
        }
    }
    if (service == nil || sourceRequest == nil || OriginalMakePlayerRequest == NULL) {
        completion(nil, [NSError errorWithDomain:@"YTMACEPlayerResolve" code:2
            userInfo:@{NSLocalizedDescriptionKey:
                [NSString stringWithFormat:
                    @"No player request template (service=%d context=%d).",
                    service != nil, YTMACELastInnerTubeContext != nil]}]);
        return;
    }
    id request = YTMACECopyObject(sourceRequest);
    if (!YTMACESetValue(request, @"videoId", videoID)) {
        completion(nil, [NSError errorWithDomain:@"YTMACEPlayerResolve" code:3
            userInfo:@{NSLocalizedDescriptionKey:
                @"YouTube's player request could not be retargeted."}]);
        return;
    }
    YTMACESetValue(request, @"playlistId", @"");
    YTMACESetValue(request, @"params", @"");
    YTMACESetValue(request, @"playlistIndex", @0);
    id playback = YTMACEGetValue(request, @[@"playbackContext"]);
    id contentPlayback = YTMACEGetValue(playback, @[@"contentPlaybackContext"]);
    YTMACESetValue(contentPlayback, @"currentUrl", @"");
    YTMACESetValue(contentPlayback, @"referer", @"");
    YTMACEDownloadLog(@"resolve", @"request video=%@", videoID);
    dispatch_async(dispatch_get_main_queue(), ^{
        ((void (*)(id, SEL, id, id, id))OriginalMakePlayerRequest)(
            service,
            NSSelectorFromString(@"makePlayerRequest:responseBlock:errorBlock:"),
            request,
            ^(id receivedResponse, __unused id cacheContext) {
                id playerResponse = YTMACEHLSOriginalResponse(videoID) ?: receivedResponse;
                NSString *resolved = nil;
                id details = YTMACEGetValue(playerResponse, @[@"videoDetails"]);
                id value = YTMACEGetValue(details, @[@"videoId", @"videoID"]);
                if ([value isKindOfClass:NSString.class]) resolved = value;
                id streaming = YTMACEGetValue(playerResponse, @[@"streamingData"]);
                if (streaming == nil) {
                    id nested = YTMACEGetValue(playerResponse, @[@"playerData"]);
                    streaming = YTMACEGetValue(nested, @[@"streamingData"]);
                }
                id ustreamer = YTMACEGetValue(streaming,
                    @[@"mediaUstreamerRequestConfig"]);
                id config = YTMACEGetValue(ustreamer,
                    @[@"videoPlaybackUstreamerConfig"]);
                YTMACEDownloadLog(@"resolve",
                    @"response video=%@ resolved=%@ streaming=%d ustreamer=%d config=%d",
                    videoID, resolved ?: @"none", streaming != nil,
                    ustreamer != nil, config != nil);
                if (playerResponse != nil) {
                    YTMACEStorePlayerResponse(videoID, playerResponse);
                }
                completion(playerResponse, nil);
            },
            ^(NSError *error) {
                YTMACEDownloadLog(@"resolve", @"error video=%@ error=%@",
                    videoID, error.localizedDescription ?: @"unknown");
                completion(nil, error);
            });
    });
}

void YTMACEReloadPlayer(NSString * _Nullable videoID,
                        NSString *token,
                        YTMACEPlayerReloadCompletion completion) {
    id service = nil;
    id request = nil;
    id playbackRequest = nil;
    @synchronized (YTMACESABRDownloader.class) {
        NSArray *pair = videoID.length != 0 ? YTMACEPlayerRequests[videoID] : nil;
        service = pair.count > 0 ? pair[0] : YTMACELastPlayerService;
        request = pair.count > 1 ? pair[1] : YTMACELastPlayerRequest;
        playbackRequest = YTMACELastPlaybackRequest;
    }
    if ((OriginalMakePlayerRequest == NULL && OriginalMakePlaybackRequest == NULL) ||
        service == nil || request == nil || token.length == 0) {
        NSError *error = [NSError errorWithDomain:@"YTMACEPlayerReload" code:1
            userInfo:@{NSLocalizedDescriptionKey: @"No matching YouTube player request is available."}];
        completion(nil, error);
        return;
    }
    id mutableRequest = YTMACECopyObject(request);
    id playback = YTMACECopyObject(YTMACEGetValue(mutableRequest, @[@"playbackContext"]));
    if (playback == nil) playback = [NSClassFromString(@"YTIPlaybackContext") new];
    id params = [NSClassFromString(@"YTIReloadPlaybackParams") new];
    id reload = [NSClassFromString(@"YTIReloadPlaybackContext") new];
    BOOL configured = YTMACESetValue(params, @"token", token) &&
        YTMACESetValue(reload, @"reloadPlaybackParams", params) &&
        YTMACESetValue(playback, @"reloadPlaybackContext", reload) &&
        YTMACESetValue(mutableRequest, @"playbackContext", playback);
    if (!configured) {
        NSError *error = [NSError errorWithDomain:@"YTMACEPlayerReload" code:2
            userInfo:@{NSLocalizedDescriptionKey: @"YouTube's reload request could not be configured."}];
        completion(nil, error);
        return;
    }
    id routedRequest = nil;
    if (playbackRequest != nil && OriginalMakePlaybackRequest != NULL) {
        Class playbackClass = NSClassFromString(@"YTPlaybackRequest");
        SEL initializer = NSSelectorFromString(
            @"initWithProtoRequest:URLRequestProperties:CPN:QOEController:latencyLogger:streamingWatchEnabled:enablePlayerResponseCacheKeyRelaxation:playerResponseCacheToken:streamingWatchHandlers:");
        id allocated = [playbackClass alloc];
        if ([allocated respondsToSelector:initializer]) {
            BOOL streaming = ((BOOL (*)(id, SEL))objc_msgSend)(
                playbackRequest, NSSelectorFromString(@"streamingWatchEnabled"));
            BOOL relaxation = ((BOOL (*)(id, SEL))objc_msgSend)(
                playbackRequest, NSSelectorFromString(@"enablePlayerResponseCacheKeyRelaxation"));
            routedRequest = ((id (*)(id, SEL, id, id, id, id, id, BOOL, BOOL, id, id))objc_msgSend)(
                allocated,
                initializer,
                mutableRequest,
                YTMACEGetValue(playbackRequest, @[@"URLRequestProperties"]),
                YTMACEGetValue(playbackRequest, @[@"CPN"]),
                YTMACEGetValue(playbackRequest, @[@"QOEController"]),
                YTMACEGetValue(playbackRequest, @[@"latencyLogger"]),
                streaming,
                relaxation,
                YTMACEGetValue(playbackRequest, @[@"playerResponseCacheToken"]),
                YTMACEGetValue(playbackRequest, @[@"streamingWatchHandlers"])
            );
        }
    }
    YTMACEDownloadLog(@"reload", @"native request video=%@ token=%lu route=%@",
        videoID ?: @"unknown", (unsigned long)token.length,
        routedRequest != nil ? @"playback" : @"player");
    dispatch_async(dispatch_get_main_queue(), ^{
        void (^response)(id, id) = ^(id playerResponse, __unused id cacheContext) {
            YTMACEDownloadLog(@"reload", @"native response video=%@ class=%@",
                videoID ?: @"unknown", NSStringFromClass([playerResponse class]));
            completion(playerResponse, nil);
        };
        void (^failure)(NSError *) = ^(NSError *error) {
            YTMACEDownloadLog(@"reload", @"native error video=%@ error=%@",
                videoID ?: @"unknown", error.localizedDescription ?: @"unknown");
            completion(nil, error);
        };
        if (routedRequest != nil && OriginalMakePlaybackRequest != NULL) {
            ((id (*)(id, SEL, id, id, id))OriginalMakePlaybackRequest)(
                service, NSSelectorFromString(@"makePlaybackRequest:responseBlock:errorBlock:"),
                routedRequest, response, failure
            );
        } else {
            ((void (*)(id, SEL, id, id, id))OriginalMakePlayerRequest)(
                service, NSSelectorFromString(@"makePlayerRequest:responseBlock:errorBlock:"),
                mutableRequest, response, failure
            );
        }
    });
}

static id YTMACEMintWithVideoID(id receiver, SEL selector, id videoID) {
    if ([videoID isKindOfClass:NSString.class]) YTMACESABRSetCurrentVideoID(videoID);
    id result = nil;
    if (OriginalMintWithVideoID != NULL) {
        result = ((id (*)(id, SEL, id))OriginalMintWithVideoID)(receiver, selector, videoID);
    }
    YTMACESABRSetPoToken(result);
    if ([videoID isKindOfClass:NSString.class]) {
        static NSMutableArray<NSString *> *logged;
        static dispatch_once_t once;
        dispatch_once(&once, ^{ logged = [NSMutableArray array]; });
        BOOL fresh = NO;
        @synchronized (logged) {
            if (![logged containsObject:videoID]) {
                [logged addObject:videoID];
                if (logged.count > 30) [logged removeObjectAtIndex:0];
                fresh = YES;
            }
        }
        if (fresh) {
            YTMACEDownloadLog(@"token", @"video=%@ potoken=%lu", videoID,
                              (unsigned long)YTMACESABRPoTokenLength());
        }
    }
    return result;
}

static void YTMACESetPlayerResponse(id receiver,
                                    SEL selector,
                                    id playerResponse,
                                    id cpn) {
    if (OriginalSetPlayerResponse != NULL) {
        ((void (*)(id, SEL, id, id))OriginalSetPlayerResponse)(
            receiver, selector, playerResponse, cpn
        );
    }
    YTMACEDownloadCoordinator.sharedCoordinator.playerResponse = playerResponse;
}

static void YTMACESetPoToken(id receiver, SEL selector, NSData *token) {
    if (OriginalSetPoToken != NULL) {
        ((void (*)(id, SEL, id))OriginalSetPoToken)(receiver, selector, token);
    }
    YTMACESABRSetPoToken(token);
}

void YTMACEInstallDownloadHooks(void) {
    YTMACEInstallInstanceHook(@"YTProofOfOriginTokenManager",
                              @"mintWithVideoID:",
                              (IMP)YTMACEMintWithVideoID,
                              &OriginalMintWithVideoID);
    YTMACEInstallInstanceHook(@"YTIServiceIntegrityDimensions",
                              @"setPoToken:",
                              (IMP)YTMACESetPoToken,
                              &OriginalSetPoToken);
    YTMACEInstallPlayerServiceHook();
    YTMACEInstallInstanceHook(YTMACEOnesieFactoryClass(),
                              @"onesieRequestForPlayerRequest:dataLoader:context:cryptor:requestNumber:error:",
                              (IMP)YTMACEOnesieRequest,
                              &OriginalOnesieRequest);
    YTMACEInstallInstanceHook(@"YTMainAppVideoPlayerOverlayViewController",
                              @"setPlayerResponse:CPN:",
                              (IMP)YTMACESetPlayerResponse,
                              &OriginalSetPlayerResponse);


    YTMACERegisterOverlayConfigurator(@"downloads", ^(UIView *overlay, UIStackView *stack) {
        (void)overlay;
        UIButton *button = YTMACEOverlayButton(
            stack,
            @"YTMACE Download",
            @"arrow.down.circle.fill",
            YTMACEDownloadCoordinator.sharedCoordinator,
            @selector(showDownloadMenuFromButton:)
        );
        [button setImage:YTMACEDownloadGlyphImage()
                forState:UIControlStateNormal];
        const NSInteger placement = YTMACEDownloadPlacement();
        button.hidden = placement != 1 && placement != 3;
    });
}
