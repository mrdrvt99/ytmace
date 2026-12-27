#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface YTMACEStreamOption : NSObject
@property(nonatomic, strong, nullable) NSURL *URL;
@property(nonatomic, copy) NSString *mimeType;
@property(nonatomic, copy) NSString *qualityLabel;
@property(nonatomic, copy) NSString *languageLabel;
@property(nonatomic, copy) NSString *audioTrackID;
@property(nonatomic, copy) NSString *xtags;
@property(nonatomic, assign) NSInteger bitrate;
@property(nonatomic, assign) NSInteger itag;
@property(nonatomic, assign) NSInteger contentLength;
@property(nonatomic, assign) NSInteger lastModified;
@property(nonatomic, assign) NSInteger width;
@property(nonatomic, assign) NSInteger height;
@property(nonatomic, assign, getter=isAudioOnly) BOOL audioOnly;
@property(nonatomic, assign, getter=isAdaptive) BOOL adaptive;
@property(nonatomic, assign, getter=isDefaultAudio) BOOL defaultAudio;
@property(nonatomic, strong) id rawFormat;
@end

@interface YTMACEStreamResolver : NSObject
+ (NSArray<YTMACEStreamOption *> *)optionsFromPlayerResponse:(id)playerResponse;
+ (NSArray<YTMACEStreamOption *> *)videoOptionsFromPlayerResponse:(id)playerResponse;
+ (NSArray<YTMACEStreamOption *> *)audioOptionsFromPlayerResponse:(id)playerResponse;
// Every bitrate of every language, best first within a language.
+ (NSArray<YTMACEStreamOption *> *)allAudioOptionsFromPlayerResponse:(id)playerResponse;
// The one the Audio Quality setting asks for; nil when it's set to Ask.
+ (nullable YTMACEStreamOption *)audioForQualitySettingInOptions:(NSArray<YTMACEStreamOption *> *)options;
+ (nullable YTMACEStreamOption *)bestVideoFromPlayerResponse:(id)playerResponse;
+ (nullable YTMACEStreamOption *)bestPiPVideoFromPlayerResponse:(id)playerResponse;
+ (nullable YTMACEStreamOption *)bestAudioFromPlayerResponse:(id)playerResponse;
+ (void)setFallbackTitle:(nullable NSString *)title author:(nullable NSString *)author forResponse:(id)playerResponse;
+ (NSString *)titleFromPlayerResponse:(id)playerResponse;
+ (NSString *)authorFromPlayerResponse:(id)playerResponse;
+ (NSString *)descriptionFromPlayerResponse:(id)playerResponse;
+ (nullable NSString *)videoIDFromPlayerResponse:(id)playerResponse;
+ (nullable NSURL *)thumbnailURLFromPlayerResponse:(id)playerResponse;
@end

NS_ASSUME_NONNULL_END
