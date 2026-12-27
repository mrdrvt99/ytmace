#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT UIImage *YTMACEDownloadGlyphImage(void);

FOUNDATION_EXPORT void YTMACESaveVideoToPhotosFile(
    NSURL *url, void (^_Nullable completion)(BOOL success, NSError *_Nullable error));

// Shows the playlist download menu (download all or select videos, then
// quality) for a list of videos; items need a "videoId" key.
FOUNDATION_EXPORT void YTMACEFetchPlaylistItems(NSString *playlistID,
    void (^completion)(NSArray<NSDictionary *> * _Nullable items));
FOUNDATION_EXPORT NSString *_Nullable YTMACEFetchedPlaylistTitle(void);
FOUNDATION_EXPORT void YTMACEPresentPlaylistDownloadMenu(NSArray<NSDictionary *> *items, NSString *_Nullable title,
    NSString *playlistID, UIView *source);
FOUNDATION_EXPORT void YTMACEPresentVideoListDownloadMenu(
    NSArray<NSDictionary *> *items, NSString *title, UIView *_Nullable source);

@interface YTMACEDownloadCoordinator : NSObject
+ (instancetype)sharedCoordinator;
@property(nonatomic, strong, nullable) id playerResponse;
- (void)showDownloadMenu;
- (void)showDownloadMenuFromButton:(nullable UIButton *)button;
- (void)showShortsDownloadMenuFromView:(UIView *)sourceView;
- (void)showDownloadMenuForResponse:(id)response
                        sourceView:(nullable UIView *)sourceView;
- (NSUInteger)activeJobCount;
// The job the last enqueueDownloadForResponse: started, nil if none did.
@property(nonatomic, copy, readonly, nullable) NSString *lastEnqueuedIdentifier;
// Whether that job's file was saved, and whether the user cancelled it.
- (BOOL)jobWasSaved:(nullable NSString *)identifier;
- (BOOL)jobWasCancelled:(nullable NSString *)identifier;
- (BOOL)enqueueDownloadForResponse:(id)response
                           quality:(NSInteger)quality
                         audioOnly:(BOOL)audioOnly
                      savesToPhotos:(BOOL)savesToPhotos
                        sharesFile:(BOOL)sharesFile;
- (void)beginBatchSharing;
// Playlist downloads ask for subtitles once and use that language for every
// video, instead of one sheet per video (later sheets replaced earlier ones
// and those downloads were lost).
- (void)beginBatchCaptions;
- (void)endBatchCaptions;
- (void)flushBatchSharingFromView:(nullable UIView *)sourceView;
- (void)resolvePlaylistDestinationFromView:(nullable UIView *)sourceView
                                 audioOnly:(BOOL)audioOnly
                                      then:(void (^)(BOOL savesToPhotos,
                                                     BOOL sharesFile))handler;
- (NSDictionary *)nativeSheetAction:(NSString *)title
                               icon:(NSString *)icon
                            handler:(dispatch_block_t)handler;
- (void)presentPlaylistSheetWithTitle:(nullable NSString *)title
                             subtitle:(nullable NSString *)subtitle
                           sourceView:(nullable UIView *)sourceView
                              actions:(NSArray<NSDictionary *> *)actions;
@end

FOUNDATION_EXPORT void YTMACEInstallPlaylistAuthHooks(void);

NS_ASSUME_NONNULL_END
