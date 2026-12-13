#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^YTMACEDownloadCancelHandler)(NSString *identifier);
// Pauses (paused YES) or resumes a job; NO if it can't right now.
typedef BOOL (^YTMACEDownloadPauseHandler)(NSString *identifier, BOOL paused);

FOUNDATION_EXPORT NSNotificationName const YTMACEDownloadJobsDidChangeNotification;

@interface YTMACEDownloadProgressView : NSObject
+ (instancetype)sharedView;
@property(nonatomic, copy, nullable) YTMACEDownloadCancelHandler cancelHandler;
@property(nonatomic, copy, nullable) YTMACEDownloadCancelHandler retryHandler;
@property(nonatomic, copy, nullable) YTMACEDownloadPauseHandler pauseHandler;
@property(nonatomic, assign) BOOL suppressed;
- (NSArray<NSDictionary *> *)jobSnapshot;
- (void)cancelOrDismissJob:(NSString *)identifier;
- (void)retryJob:(NSString *)identifier;
- (void)togglePauseJob:(NSString *)identifier;
- (void)beginJob:(NSString *)identifier
           title:(NSString *)title
    thumbnailURL:(nullable NSURL *)thumbnailURL;
- (void)updateJob:(NSString *)identifier
            stage:(NSString *)stage
         progress:(double)progress
  downloadedBytes:(int64_t)downloadedBytes
       totalBytes:(int64_t)totalBytes;
- (void)finishJob:(NSString *)identifier
          success:(BOOL)success
          message:(NSString *)message;
@end

NS_ASSUME_NONNULL_END
