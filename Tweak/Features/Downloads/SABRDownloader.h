#import <Foundation/Foundation.h>

@class YTMACEStreamOption;

NS_ASSUME_NONNULL_BEGIN

typedef void (^YTMACESABRProgress)(double audioProgress,
                                  double videoProgress,
                                  int64_t audioBytes,
                                  int64_t videoBytes,
                                  NSInteger mediaPhase);
typedef void (^YTMACESABRCompletion)(NSURL * _Nullable videoURL,
                                    NSURL * _Nullable audioURL,
                                    NSError * _Nullable error);
typedef void (^YTMACEPlayerReloadCompletion)(id _Nullable playerResponse,
                                             NSError * _Nullable error);
typedef void (^YTMACENativeRequestCompletion)(
    NSURLRequest * _Nullable request,
    NSInteger requestNumber,
    NSError * _Nullable error);

FOUNDATION_EXPORT void YTMACESABRSetPoToken(id _Nullable token);
FOUNDATION_EXPORT void YTMACESABRSetStandaloneClient(NSString *identifier,
    NSData * _Nullable clientInfo, NSDictionary<NSString *, NSString *> * _Nullable headers);
FOUNDATION_EXPORT NSString *_Nullable YTMACESABRPoTokenString(void);
FOUNDATION_EXPORT NSUInteger YTMACESABRPoTokenLength(void);
FOUNDATION_EXPORT void YTMACESABRSetNativeHeaders(
    NSDictionary<NSString *, NSString *> *headers);
FOUNDATION_EXPORT void YTMACESABRSetNativeRequest(NSURLRequest *request);
FOUNDATION_EXPORT void YTMACESABRSetCurrentVideoID(NSString * _Nullable videoID);
FOUNDATION_EXPORT id _Nullable YTMACECachedPlayerResponse(NSString *videoID);
FOUNDATION_EXPORT void YTMACEStorePlayerResponse(NSString *videoID, id response);
FOUNDATION_EXPORT NSString * _Nullable YTMACESABRCurrentVideoIDValue(void);
FOUNDATION_EXPORT NSUInteger YTMACEPurgeDownloadScratch(BOOL includeActive);
FOUNDATION_EXPORT void YTMACEPreparePlayerWithRoute(NSString *videoID,
                                                    BOOL forcePlayerRoute,
                                                    YTMACEPlayerReloadCompletion completion);
FOUNDATION_EXPORT void YTMACEPreparePlayer(NSString *videoID,
                                           YTMACEPlayerReloadCompletion completion);
FOUNDATION_EXPORT BOOL YTMACEPlaybackTemplateReady(void);
FOUNDATION_EXPORT void YTMACESABRRestoreSeed(void);
FOUNDATION_EXPORT void YTMACERestorePlayerRequest(void);
FOUNDATION_EXPORT void YTMACEInstallFeedDownloadHooks(void);
FOUNDATION_EXPORT void YTMACEDiscardRestoredRequest(void);
FOUNDATION_EXPORT void YTMACEResolvePlayerResponse(
    NSString *videoID,
    YTMACEPlayerReloadCompletion completion);
FOUNDATION_EXPORT void YTMACEReloadPlayer(NSString * _Nullable videoID,
                                         NSString *token,
                                         YTMACEPlayerReloadCompletion completion);
FOUNDATION_EXPORT BOOL YTMACEHasNativeOnesieSession(NSString *videoID);
FOUNDATION_EXPORT void YTMACEBuildNativeOnesieRequest(
    NSString *videoID,
    YTMACENativeRequestCompletion completion);

@interface YTMACESABRTask : NSObject
- (void)cancel;
// Stops after the request in flight; nothing is torn down, so resume re-downloads nothing.
- (void)pause;
- (void)resume;
@end

@interface YTMACESABRDownloader : NSObject

+ (YTMACESABRTask *)downloadPlayerResponse:(id)playerResponse
                   videoOption:(YTMACEStreamOption *)videoOption
                   audioOption:(YTMACEStreamOption *)audioOption
                     audioOnly:(BOOL)audioOnly
                       videoID:(NSString *)videoID
                     identifier:(NSString *)identifier
                      progress:(nullable YTMACESABRProgress)progress
                    completion:(YTMACESABRCompletion)completion;

@end

NS_ASSUME_NONNULL_END
