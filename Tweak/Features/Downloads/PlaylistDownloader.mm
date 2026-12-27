#import "../../YTMACE.h"
#import "StreamResolver.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Localization.h"
#import "../../Runtime/Preferences.h"
#import "../../UI/Notice.h"
#import "../../UI/Assets.h"
#import "DownloadCoordinator.h"
#import "DownloadPlaylists.h"
#import "DownloadLog.h"
#import "DownloadProgressView.h"
#import "SABRDownloader.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

// YouTube Music says songs where YouTube says videos.
static BOOL YTMACEPlaylistIsMusicApp(void) {
    return [NSBundle.mainBundle.bundleIdentifier containsString:@"youtubemusic"];
}


static NSString *const YTMACEPlaylistDownloadKey =
    @"YTMACE.Preference.Downloads.PlaylistEnabled";
static NSInteger const YTMACEPlaylistButtonTag = 0x59544B50;

static IMP OriginalPlaylistContents;
static IMP OriginalPlaylistHeaderModel;

static NSMutableDictionary<NSString *, NSMutableArray<NSDictionary *> *> *YTMACEPlaylistItems;
static NSMutableDictionary<NSString *, NSMutableSet<NSString *> *> *YTMACEPlaylistSeen;
static NSString *YTMACECurrentPlaylistID;
static __weak UIViewController *YTMACEPlaylistBrowseController;
static NSString *YTMACECurrentPlaylistTitle;

static NSArray<NSDictionary *> *YTMACECurrentPlaylistItems(void);

static BOOL YTMACEPlaylistDownloadEnabled(void) {
    return YTMACEDownloadsEnabled() &&
        YTMACEFeatureEnabled(YTMACEPlaylistDownloadKey);
}

static id YTMACEPlaylistValue(id object, NSString *name) {
    if (object == nil) return nil;
    SEL selector = NSSelectorFromString(name);
    if (![object respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

static NSString *YTMACEPlaylistText(id value) {
    if ([value isKindOfClass:NSString.class]) return value;
    for (NSString *name in @[@"text", @"simpleText", @"string"]) {
        id nested = YTMACEPlaylistValue(value, name);
        if ([nested isKindOfClass:NSString.class]) return nested;
    }
    return nil;
}

static id YTMACEPlaylistVideoRenderer(id entry) {
    id direct = YTMACEPlaylistValue(entry, @"playlistVideoRenderer");
    if (direct != nil) return direct;
    if (YTMACEPlaylistValue(entry, @"videoId") != nil) return entry;
    for (NSString *name in @[@"playlistPanelVideoRenderer", @"videoRenderer",
                             @"compactVideoRenderer", @"gridVideoRenderer"]) {
        id nested = YTMACEPlaylistValue(entry, name);
        if (nested != nil) return nested;
    }
    return nil;
}

static void YTMACERecordPlaylistItem(NSString *playlistID, id renderer) {
    NSString *videoID = YTMACEPlaylistText(YTMACEPlaylistValue(renderer, @"videoId"));
    if (videoID.length == 0) return;
    NSMutableSet<NSString *> *seen = YTMACEPlaylistSeen[playlistID];
    if (seen == nil) {
        seen = [NSMutableSet set];
        YTMACEPlaylistSeen[playlistID] = seen;
        YTMACEPlaylistItems[playlistID] = [NSMutableArray array];
    }
    if ([seen containsObject:videoID]) return;
    [seen addObject:videoID];
    NSString *title = YTMACEPlaylistText(YTMACEPlaylistValue(renderer, @"title"));
    NSString *author = YTMACEPlaylistText(
        YTMACEPlaylistValue(renderer, @"shortBylineText")) ?:
        YTMACEPlaylistText(YTMACEPlaylistValue(renderer, @"longBylineText"));
    [YTMACEPlaylistItems[playlistID] addObject:@{
        @"videoId": videoID,
        @"title": title ?: videoID,
        @"author": author ?: @""
    }];
}

static NSArray *YTMACEPlaylistContents(id receiver, SEL selector) {
    NSArray *items = OriginalPlaylistContents == NULL ? nil :
        ((id (*)(id, SEL))OriginalPlaylistContents)(receiver, selector);
    if (![items isKindOfClass:NSArray.class] || items.count == 0) return items;
    NSString *playlistID = YTMACEPlaylistText(
        YTMACEPlaylistValue(receiver, @"playlistId"));
    if (playlistID.length == 0) playlistID = YTMACECurrentPlaylistID;
    if (playlistID.length == 0) return items;
    NSUInteger before = YTMACEPlaylistItems[playlistID].count;
    for (id entry in items) {
        id renderer = YTMACEPlaylistVideoRenderer(entry);
        if (renderer != nil) YTMACERecordPlaylistItem(playlistID, renderer);
    }
    NSUInteger after = YTMACEPlaylistItems[playlistID].count;
    if (after != before) {
        YTMACECurrentPlaylistID = playlistID;
    }
    return items;
}

static void YTMACEPlaylistHeaderModel(id receiver, SEL selector, id model) {
    if (OriginalPlaylistHeaderModel != NULL) {
        ((void (*)(id, SEL, id))OriginalPlaylistHeaderModel)(receiver, selector, model);
    }
    id renderer = YTMACEPlaylistValue(model, @"playlistHeaderRenderer") ?: model;
    NSString *playlistID = YTMACEPlaylistText(
        YTMACEPlaylistValue(renderer, @"playlistId"));
    if (playlistID.length == 0) return;
    YTMACECurrentPlaylistID = playlistID;
    YTMACECurrentPlaylistTitle =
        YTMACEPlaylistText(YTMACEPlaylistValue(renderer, @"title")) ?: @"";
}

static NSMutableDictionary<NSString *, UIImage *> *YTMACEPlaylistThumbnails;

static UIImage *YTMACEPlaylistPlaceholderImage(void) {
    static UIImage *placeholder;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        CGSize size = CGSizeMake(80.0, 45.0);
        UIGraphicsBeginImageContextWithOptions(size, NO, 0.0);
        [[UIColor colorWithWhite:0.25 alpha:1.0] setFill];
        UIRectFill(CGRectMake(0.0, 0.0, size.width, size.height));
        placeholder = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
    });
    return placeholder;
}

@interface YTMACEPlaylistPickerController : UITableViewController
@property(nonatomic, copy) NSArray<NSDictionary *> *items;
@property(nonatomic, strong) NSMutableSet<NSString *> *selection;
@property(nonatomic, copy) void (^onDone)(NSSet<NSString *> *selection);
@end

@implementation YTMACEPlaylistPickerController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = YTMACELocalized(YTMACEPlaylistIsMusicApp() ? @"Select songs" : @"Select videos");
    self.tableView.allowsMultipleSelection = YES;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:YTMACELocalized(@"Done")
                style:UIBarButtonItemStyleDone
               target:self
               action:@selector(finish)];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:YTMACELocalized(@"Select all")
                style:UIBarButtonItemStylePlain
               target:self
               action:@selector(toggleAll)];
}

- (void)finish {
    if (self.onDone != nil) self.onDone(self.selection);
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)toggleAll {
    if (self.selection.count == self.items.count) {
        [self.selection removeAllObjects];
    } else {
        for (NSDictionary *item in self.items) {
            [self.selection addObject:item[@"videoId"]];
        }
    }
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.items.count;
}

- (CGFloat)tableView:(UITableView *)tableView
heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return 64.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ytmace"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:@"ytmace"];
    }
    NSDictionary *item = self.items[(NSUInteger)indexPath.row];
    cell.textLabel.text = item[@"title"];
    cell.textLabel.numberOfLines = 2;
    cell.detailTextLabel.text = item[@"author"];
    cell.accessoryType = [self.selection containsObject:item[@"videoId"]]
        ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    cell.imageView.image = YTMACEPlaylistPlaceholderImage();
    NSString *thumbnail = item[@"thumbnail"];
    NSString *videoID = item[@"videoId"];
    if (thumbnail.length != 0) {
        UIImage *cached = YTMACEPlaylistThumbnails[videoID];
        if (cached != nil) {
            cell.imageView.image = cached;
        } else {
            __weak UITableView *weakTable = tableView;
            dispatch_async(dispatch_get_global_queue(
                DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
                NSData *data = [NSData dataWithContentsOfURL:
                    [NSURL URLWithString:thumbnail]];
                UIImage *image = data != nil ? [UIImage imageWithData:data] : nil;
                if (image == nil) return;
                dispatch_async(dispatch_get_main_queue(), ^{
                    YTMACEPlaylistThumbnails[videoID] = image;
                    [weakTable reloadRowsAtIndexPaths:@[indexPath]
                                     withRowAnimation:UITableViewRowAnimationNone];
                });
            });
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView
didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *item = self.items[(NSUInteger)indexPath.row];
    NSString *videoID = item[@"videoId"];
    if ([self.selection containsObject:videoID]) {
        [self.selection removeObject:videoID];
    } else {
        [self.selection addObject:videoID];
    }
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    [tableView reloadRowsAtIndexPaths:@[indexPath]
                     withRowAnimation:UITableViewRowAnimationNone];
}

@end

static UIViewController *YTMACEPlaylistTopController(void) {
    UIWindow *window = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (candidate.isKeyWindow) window = candidate;
        }
    }
    UIViewController *controller = window.rootViewController;
    while (controller.presentedViewController != nil) {
        controller = controller.presentedViewController;
    }
    return controller;
}

static UIViewController *YTMACEOwningController(UIView *view) {
    UIResponder *responder = view;
    for (NSUInteger depth = 0; responder != nil && depth < 24; depth++) {
        if ([responder isKindOfClass:UIViewController.class]) {
            return (UIViewController *)responder;
        }
        responder = responder.nextResponder;
    }
    return nil;
}

static UIView *YTMACESheetAnchorForView(UIView *source) {
    if (source == nil || source.window == nil) return source;
    UIViewController *owner = YTMACEOwningController(source);
    UIViewController *browse = YTMACEPlaylistBrowseController;
    UIView *host = browse.viewIfLoaded ?: owner.viewIfLoaded;
    if (host == nil || host.window == nil) {
        host = YTMACEPlaylistTopController().viewIfLoaded;
    }
    if (host == nil) return source;
    if ([source isDescendantOfView:host]) return source;
    static UIView *anchor;
    if (anchor == nil) {
        anchor = [[UIView alloc] initWithFrame:CGRectZero];
        anchor.userInteractionEnabled = NO;
        anchor.backgroundColor = UIColor.clearColor;
        anchor.accessibilityIdentifier = @"YTMACE Sheet Anchor";
    }
    if (anchor.superview != host) {
        [anchor removeFromSuperview];
        [host addSubview:anchor];
    }
    anchor.frame = [source convertRect:source.bounds toView:host];
    [host sendSubviewToBack:anchor];
    return anchor;
}

static void YTMACEWaitForIdleDownloads(NSUInteger attempt,
                                       dispatch_block_t next) {
    NSUInteger active = [YTMACEDownloadCoordinator.sharedCoordinator activeJobCount];
    if (active == 0 || attempt > 1200) {
        if (attempt > 1200) {
            YTMACEDownloadLog(@"playlist", @"idle wait timed out active=%lu",
                (unsigned long)active);
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), next);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
        (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            YTMACEWaitForIdleDownloads(attempt + 1, next);
        });
}

extern void YTMACEForgetPlayerResponse(NSString *videoID);

// One playlist download. Songs that fail go round again after the rest, since
// most failures are a dropped connection or the app being suspended.
@interface YTMACEPlaylistRun : NSObject
@property(nonatomic, copy) NSArray<NSDictionary *> *queue;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *failed;
@property(nonatomic, assign) NSInteger quality;
@property(nonatomic, assign) BOOL audioOnly;
@property(nonatomic, assign) BOOL savesToPhotos;
@property(nonatomic, assign) BOOL sharesFile;
@property(nonatomic, assign) NSUInteger round;
@property(nonatomic, assign) NSUInteger saved;
@property(nonatomic, assign) NSUInteger unavailable;
@end
@implementation YTMACEPlaylistRun
@end

static const NSUInteger YTMACEPlaylistRetryRounds = 2;

static void YTMACEFinishPlaylistRun(YTMACEPlaylistRun *run) {
    const NSUInteger failed = run.unavailable + run.failed.count;
    YTMACEDownloadLog(@"playlist", @"queue finished saved=%lu unavailable=%lu failed=%lu rounds=%lu",
        (unsigned long)run.saved, (unsigned long)run.unavailable,
        (unsigned long)run.failed.count, (unsigned long)run.round + 1);
    NSString *message = failed == 0
        ? [NSString stringWithFormat:
            YTMACELocalized(YTMACEPlaylistIsMusicApp() ? @"Downloaded %lu songs" : @"Downloaded %lu videos"), (unsigned long)run.saved]
        : [NSString stringWithFormat:
            YTMACELocalized(YTMACEPlaylistIsMusicApp() ? @"Downloaded %lu songs, %lu unavailable" : @"Downloaded %lu videos, %lu unavailable"),
            (unsigned long)run.saved, (unsigned long)failed];
    if (run.saved == 0 && failed != 0) {
        YTMACEDiscardRestoredRequest();
        message = YTMACELocalized(
            @"Play any video once to refresh downloads, then try again.");
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        YTMACEDownloadProgressView.sharedView.playlistRunning = NO;
        YTMACEShowNotice(message);
        [YTMACEDownloadCoordinator.sharedCoordinator
            flushBatchSharingFromView:nil];
        [YTMACEDownloadCoordinator.sharedCoordinator endBatchCaptions];
    });
}

static void YTMACERunPlaylistItem(YTMACEPlaylistRun *run, NSUInteger index) {
    if (index >= run.queue.count) {
        if (run.failed.count == 0 || run.round >= YTMACEPlaylistRetryRounds) {
            YTMACEFinishPlaylistRun(run);
            return;
        }
        run.round += 1;
        run.queue = run.failed;
        run.failed = [NSMutableArray array];
        YTMACEDownloadLog(@"playlist", @"retry round %lu songs=%lu",
            (unsigned long)run.round, (unsigned long)run.queue.count);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ YTMACERunPlaylistItem(run, 0); });
        return;
    }
    NSDictionary *item = run.queue[index];
    NSString *videoID = item[@"videoId"];
    if (run.round > 0) {
        YTMACEForgetPlayerResponse(videoID);
        [YTMACEDownloadProgressView.sharedView dismissFailedJob:item[@"failedJob"]];
    }
    YTMACEResolvePlayerResponse(videoID, ^(id playerResponse, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            YTMACEDownloadCoordinator *coordinator = YTMACEDownloadCoordinator.sharedCoordinator;
            NSString *identifier = nil;
            if (playerResponse != nil) {
                [YTMACEStreamResolver setFallbackTitle:item[@"title"] author:item[@"author"] forResponse:playerResponse];
                if ([coordinator enqueueDownloadForResponse:playerResponse
                                                    quality:run.quality
                                                  audioOnly:run.audioOnly
                                              savesToPhotos:run.savesToPhotos
                                                 sharesFile:run.sharesFile]) {
                    identifier = coordinator.lastEnqueuedIdentifier;
                }
            }
            YTMACEDownloadLog(@"playlist", @"item %lu/%lu video=%@ queued=%d error=%@",
                (unsigned long)(index + 1), (unsigned long)run.queue.count, videoID,
                identifier != nil, error.localizedDescription ?: @"none");
            YTMACEWaitForIdleDownloads(0, ^{
                if ([coordinator jobWasSaved:identifier]) {
                    run.saved += 1;
                } else if (identifier == nil && playerResponse != nil) {
                    // YouTube answered, but the song has nothing to download.
                    run.unavailable += 1;
                } else if (![coordinator jobWasCancelled:identifier]) {
                    YTMACEDownloadLog(@"playlist", @"item failed video=%@ round=%lu", videoID, (unsigned long)run.round);
                    NSMutableDictionary *again = [item mutableCopy];
                    again[@"failedJob"] = identifier;
                    [run.failed addObject:again];
                }
                YTMACERunPlaylistItem(run, index + 1);
            });
        });
    });
}

static void YTMACEStartPlaylistDownload(NSArray<NSDictionary *> *items,
                                        NSSet<NSString *> *selection,
                                        NSInteger quality,
                                        BOOL audioOnly,
                                        UIView *source,
                                        NSDictionary *group) {
    NSMutableArray<NSDictionary *> *picked = [NSMutableArray array];
    for (NSDictionary *item in items) {
        if (selection == nil || [selection containsObject:item[@"videoId"]]) {
            [picked addObject:item];
        }
    }
    if (picked.count == 0) {
        YTMACEShowNotice(YTMACELocalized(YTMACEPlaylistIsMusicApp() ? @"No songs selected" : @"No videos selected"));
        return;
    }
    // Downloading a playlist again only fetches what isn't saved yet in
    // this format.
    YTMACEDownloadPlaylistStore *store = YTMACEDownloadPlaylistStore.sharedStore;
    NSDictionary<NSString *, NSURL *> *library = [store libraryFilesByKey];
    NSMutableArray<NSDictionary *> *queue = [NSMutableArray array];
    for (NSDictionary *item in picked) {
        NSString *key = [store keyForVideoID:item[@"videoId"] audioOnly:audioOnly];
        if (library[key] == nil) [queue addObject:item];
    }
    YTMACEDownloadLog(@"playlist", @"picked=%lu already saved=%lu",
        (unsigned long)picked.count, (unsigned long)(picked.count - queue.count));
    if (queue.count == 0) {
        if ([group[@"id"] length] != 0) {
            [store recordDownloadOfPlaylist:group[@"id"] title:group[@"title"]
                                   videoIDs:[picked valueForKey:@"videoId"] audioOnly:audioOnly];
        }
        YTMACEShowNotice(YTMACELocalized(@"Already downloaded"));
        return;
    }
    if (!YTMACEPlaybackTemplateReady()) {
        YTMACEShowNotice(YTMACELocalized(
            @"Play any video once so YTMACE can prepare downloads, then try again."));
        return;
    }
    YTMACEDownloadLog(@"playlist", @"start count=%lu quality=%ld audioOnly=%d",
        (unsigned long)queue.count, (long)quality, audioOnly);
    [YTMACEDownloadCoordinator.sharedCoordinator
        resolvePlaylistDestinationFromView:source
                                 audioOnly:audioOnly
                                      then:^(BOOL savesToPhotos,
                                             BOOL sharesFile) {
            YTMACEShowNotice([NSString stringWithFormat:
                YTMACELocalized(YTMACEPlaylistIsMusicApp() ? @"Preparing %lu songs" : @"Preparing %lu videos"),
                (unsigned long)queue.count]);
            if (!sharesFile && !savesToPhotos && [group[@"id"] length] != 0) {
                [YTMACEDownloadPlaylistStore.sharedStore
                    recordDownloadOfPlaylist:group[@"id"]
                                       title:group[@"title"]
                                    videoIDs:[picked valueForKey:@"videoId"]
                                   audioOnly:audioOnly];
            }
            if (sharesFile) {
                [YTMACEDownloadCoordinator.sharedCoordinator beginBatchSharing];
            }
            [YTMACEDownloadCoordinator.sharedCoordinator beginBatchCaptions];
            YTMACEWaitForIdleDownloads(0, ^{
                YTMACEPlaylistRun *run = [YTMACEPlaylistRun new];
                YTMACEDownloadProgressView.sharedView.playlistRunning = YES;
                run.queue = queue;
                run.failed = [NSMutableArray array];
                run.quality = quality;
                run.audioOnly = audioOnly;
                run.savesToPhotos = savesToPhotos;
                run.sharesFile = sharesFile;
                YTMACERunPlaylistItem(run, 0);
            });
        }];
}

static void YTMACEPresentCustomQualityMenu(UIView *source,
                                           NSArray<NSDictionary *> *items,
                                           NSSet<NSString *> *selection,
                                           NSDictionary *group) {
    YTMACEDownloadCoordinator *coordinator =
        YTMACEDownloadCoordinator.sharedCoordinator;
    NSArray<NSArray *> *heights = @[
        @[YTMACELocalized(@"Up to 1080p"), @1080],
        @[YTMACELocalized(@"Up to 720p"), @720],
        @[YTMACELocalized(@"Up to 480p"), @480],
        @[YTMACELocalized(@"Up to 360p"), @360]
    ];
    NSMutableArray *actions = [NSMutableArray array];
    for (NSArray *choice in heights) {
        NSInteger cap = [choice[1] integerValue];
        [actions addObject:[coordinator nativeSheetAction:choice[0]
            icon:@"play" handler:^{
                YTMACEStartPlaylistDownload(items, selection, cap, NO, source, group);
            }]];
    }
    [coordinator presentPlaylistSheetWithTitle:YTMACELocalized(@"Maximum quality")
                                      subtitle:nil
                                    sourceView:YTMACESheetAnchorForView(source)
                                       actions:actions];
}

static void YTMACEPresentQualityMenu(UIView *source,
                                     NSArray<NSDictionary *> *items,
                                     NSSet<NSString *> *selection,
                                     NSDictionary *group) {
    YTMACEDownloadCoordinator *coordinator =
        YTMACEDownloadCoordinator.sharedCoordinator;
    NSMutableArray *actions = [NSMutableArray array];
    [actions addObject:[coordinator nativeSheetAction:
        YTMACELocalized(@"Best available") icon:@"play" handler:^{
            YTMACEStartPlaylistDownload(items, selection, 0, NO, source, group);
        }]];
    [actions addObject:[coordinator nativeSheetAction:
        YTMACELocalized(@"Custom quality") icon:@"chevron.right" handler:^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    YTMACEPresentCustomQualityMenu(source, items, selection, group);
                });
        }]];
    [actions addObject:[coordinator nativeSheetAction:
        YTMACELocalized(@"Audio only") icon:@"music.note" handler:^{
            YTMACEStartPlaylistDownload(items, selection, 0, YES, source, group);
        }]];
    [coordinator presentPlaylistSheetWithTitle:YTMACELocalized(@"Download quality")
                                      subtitle:nil
                                    sourceView:YTMACESheetAnchorForView(source)
                                       actions:actions];
}

static NSString *YTMACEPlaylistRunsText(NSDictionary *text) {
    if (![text isKindOfClass:NSDictionary.class]) return nil;
    if ([text[@"simpleText"] isKindOfClass:NSString.class]) return text[@"simpleText"];
    NSMutableString *out = [NSMutableString string];
    for (NSDictionary *run in text[@"runs"]) {
        if ([run isKindOfClass:NSDictionary.class] && [run[@"text"] isKindOfClass:NSString.class]) [out appendString:run[@"text"]];
    }
    return out.length != 0 ? out : nil;
}

static void YTMACEAddPlaylistToken(NSMutableArray<NSString *> *tokens, id token, BOOL inList) {
    if (![token isKindOfClass:NSString.class] || [token length] == 0 || [tokens containsObject:token]) return;
    if (inList) [tokens insertObject:token atIndex:0];
    else [tokens addObject:token];
}

static NSString *YTMACEVideoIDInThumbnail(NSDictionary *thumbnail) {
    if (![thumbnail isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *image = thumbnail[@"musicThumbnailRenderer"][@"thumbnail"];
    NSArray *sizes = [image isKindOfClass:NSDictionary.class] ? image[@"thumbnails"] : nil;
    NSDictionary *first = [sizes isKindOfClass:NSArray.class] ? sizes.firstObject : nil;
    NSString *link = [first isKindOfClass:NSDictionary.class] ? first[@"url"] : nil;
    NSURL *url = [link isKindOfClass:NSString.class] ? [NSURL URLWithString:link] : nil;
    NSArray<NSString *> *parts = url.pathComponents;
    if (![url.host hasSuffix:@"ytimg.com"] || parts.count < 3 || ![parts[1] hasPrefix:@"vi"]) return nil;
    return parts[2];
}

static void YTMACECollectPlaylistJSON(id node, NSMutableArray<NSDictionary *> *items, NSMutableSet<NSString *> *seen,
                                      NSMutableArray<NSString *> *tokens, BOOL inList, NSUInteger depth) {
    if (depth > 40) return;
    if ([node isKindOfClass:NSArray.class]) {
        for (id child in node) YTMACECollectPlaylistJSON(child, items, seen, tokens, inList, depth + 1);
        return;
    }
    if (![node isKindOfClass:NSDictionary.class]) return;
    if (node[@"compactVideoModel"] != nil) return;
    // Sort and filter chips (Liked Music) reload the list as a filtered view;
    // their tokens aren't the next page.
    if (node[@"browseSectionListReloadEndpoint"] != nil) return;
    NSDictionary *context = node[@"videoWithContextModel"];
    if ([context isKindOfClass:NSDictionary.class]) {
        id url = nil;
        id title = nil;
        id author = nil;
        @try {
            NSDictionary *videoData = context[@"videoWithContextData"][@"videoData"];
            url = videoData[@"dragAndDropUrl"];
            NSDictionary *meta = videoData[@"lockupMetadata"][@"lockupMetadataViewModel"];
            title = meta[@"title"][@"content"];
            author = meta[@"metadata"][@"contentMetadataViewModel"][@"metadataRows"][0][@"metadataParts"][0][@"text"][@"content"];
        } @catch (__unused NSException *exception) {
        }
        NSString *videoID = nil;
        for (NSURLQueryItem *item in [url isKindOfClass:NSString.class] ? [NSURLComponents componentsWithString:url].queryItems : @[]) {
            if ([item.name isEqualToString:@"v"]) videoID = item.value;
        }
        if (videoID.length == 11 && ![seen containsObject:videoID]) {
            [seen addObject:videoID];
            [items addObject:@{
                @"videoId": videoID,
                @"title": [title isKindOfClass:NSString.class] ? title : videoID,
                @"author": [author isKindOfClass:NSString.class] ? author : @"",
                @"thumbnail": [NSString stringWithFormat:@"https://i.ytimg.com/vi/%@/hqdefault.jpg", videoID]
            }];
        }
        return;
    }
    // YouTube Music: the songs load from a reload token, one row each.
    NSDictionary *reloadData = node[@"reloadContinuationData"];
    if ([reloadData isKindOfClass:NSDictionary.class]) {
        YTMACEAddPlaylistToken(tokens, reloadData[@"continuation"], YES);
        return;
    }
    NSDictionary *musicRow = node[@"musicResponsiveListItemRenderer"];
    if ([musicRow isKindOfClass:NSDictionary.class]) {
        NSString *videoID = musicRow[@"playlistItemData"][@"videoId"];
        if ([videoID isKindOfClass:NSString.class] && videoID.length == 11 && ![seen containsObject:videoID]) {
            NSArray *columns = [musicRow[@"flexColumns"] isKindOfClass:NSArray.class] ? musicRow[@"flexColumns"] : @[];
            NSString *title = columns.count > 0 ? YTMACEPlaylistRunsText(columns[0][@"musicResponsiveListItemFlexColumnRenderer"][@"text"]) : nil;
            NSString *author = columns.count > 1 ? YTMACEPlaylistRunsText(columns[1][@"musicResponsiveListItemFlexColumnRenderer"][@"text"]) : nil;
            [seen addObject:videoID];
            [items addObject:@{
                @"videoId": videoID,
                @"title": title.length ? title : videoID,
                @"author": author ?: @"",
                @"thumbnail": [NSString stringWithFormat:@"https://i.ytimg.com/vi/%@/hqdefault.jpg", videoID]
            }];
        }
        return;
    }
    // The IOS_MUSIC client's song rows.
    NSDictionary *twoColumn = node[@"musicTwoColumnItemRenderer"];
    if ([twoColumn isKindOfClass:NSDictionary.class]) {
        NSString *videoID = twoColumn[@"navigationEndpoint"][@"watchEndpoint"][@"videoId"];
        // Podcast episodes and songs Music greys out don't open a song, but
        // their thumbnail link still has the ID.
        if (videoID == nil) videoID = YTMACEVideoIDInThumbnail(twoColumn[@"thumbnail"]);
        if ([videoID isKindOfClass:NSString.class] && videoID.length == 11 && ![seen containsObject:videoID]) {
            NSArray *runs = twoColumn[@"subtitle"][@"runs"];
            id first = [runs isKindOfClass:NSArray.class] && runs.count ? runs[0][@"text"] : nil;
            NSString *title = YTMACEPlaylistRunsText(twoColumn[@"title"]);
            [seen addObject:videoID];
            [items addObject:@{
                @"videoId": videoID,
                @"title": title.length ? title : videoID,
                @"author": [first isKindOfClass:NSString.class] ? first : @"",
                @"thumbnail": [NSString stringWithFormat:@"https://i.ytimg.com/vi/%@/hqdefault.jpg", videoID]
            }];
        }
        return;
    }
    NSDictionary *nextData = node[@"nextContinuationData"];
    if ([nextData isKindOfClass:NSDictionary.class]) {
        YTMACEAddPlaylistToken(tokens, nextData[@"continuation"], inList);
        return;
    }
    NSDictionary *lockup = node[@"lockupViewModel"];
    if ([lockup isKindOfClass:NSDictionary.class]) {
        NSString *videoID = lockup[@"contentId"];
        if ([lockup[@"contentType"] isEqual:@"LOCKUP_CONTENT_TYPE_VIDEO"] && [videoID isKindOfClass:NSString.class] &&
            ![seen containsObject:videoID]) {
            NSDictionary *meta = lockup[@"metadata"][@"lockupMetadataViewModel"];
            id title = nil;
            id author = nil;
            @try {
                title = meta[@"title"][@"content"];
                author = meta[@"metadata"][@"contentMetadataViewModel"][@"metadataRows"][0][@"metadataParts"][0][@"text"][@"content"];
            } @catch (__unused NSException *exception) {
            }
            [seen addObject:videoID];
            [items addObject:@{
                @"videoId": videoID,
                @"title": [title isKindOfClass:NSString.class] ? title : videoID,
                @"author": [author isKindOfClass:NSString.class] ? author : @"",
                @"thumbnail": [NSString stringWithFormat:@"https://i.ytimg.com/vi/%@/hqdefault.jpg", videoID]
            }];
        }
        return;
    }
    NSDictionary *nextPage = node[@"continuationItemViewModel"];
    if ([nextPage isKindOfClass:NSDictionary.class]) {
        id token = nil;
        @try {
            token = nextPage[@"continuationCommand"][@"innertubeCommand"][@"continuationCommand"][@"token"];
        } @catch (__unused NSException *exception) {
        }
        YTMACEAddPlaylistToken(tokens, token, inList);
        return;
    }
    NSDictionary *video = node[@"playlistVideoRenderer"];
    if ([video isKindOfClass:NSDictionary.class]) {
        NSString *videoID = video[@"videoId"];
        if ([videoID isKindOfClass:NSString.class] && ![seen containsObject:videoID]) {
            [seen addObject:videoID];
            [items addObject:@{
                @"videoId": videoID,
                @"title": YTMACEPlaylistRunsText(video[@"title"]) ?: videoID,
                @"author": YTMACEPlaylistRunsText(video[@"shortBylineText"]) ?: @"",
                @"thumbnail": [NSString stringWithFormat:@"https://i.ytimg.com/vi/%@/hqdefault.jpg", videoID]
            }];
        }
        return;
    }
    NSDictionary *more = node[@"continuationItemRenderer"];
    if ([more isKindOfClass:NSDictionary.class]) {
        YTMACEAddPlaylistToken(tokens, more[@"continuationEndpoint"][@"continuationCommand"][@"token"], inList);
        return;
    }
    static NSSet<NSString *> *listKeys;
    if (listKeys == nil) listKeys = [NSSet setWithArray:@[@"itemSectionRenderer", @"itemSectionContinuation",
        @"playlistVideoListRenderer", @"playlistVideoListContinuation", @"musicPlaylistShelfRenderer",
        @"musicPlaylistShelfContinuation"]];
    for (NSString *key in (NSDictionary *)node) {
        BOOL childInList = inList || ([key isKindOfClass:NSString.class] && [listKeys containsObject:key]);
        YTMACECollectPlaylistJSON(((NSDictionary *)node)[key], items, seen, tokens, childInList, depth + 1);
    }
}

extern id YTMACELatestPlayerAuthorization;
extern NSString *YTMACEPlayerOnBehalfOfUser(void);
static id YTMACERequestAuthorization;
static IMP OriginalAuthorizeCompletion;
static IMP OriginalAuthorizeCallback;

static void YTMACENoteAuthorization(id receiver, id request) {
    if (![request isKindOfClass:NSURLRequest.class]) return;
    NSString *host = ((NSURLRequest *)request).URL.host;
    if ([host containsString:@"youtube"]) YTMACERequestAuthorization = receiver;
}

static void YTMACEAuthorizeCompletion(id receiver, SEL selector, id request, id handler) {
    YTMACENoteAuthorization(receiver, request);
    ((void (*)(id, SEL, id, id))OriginalAuthorizeCompletion)(receiver, selector, request, handler);
}

static void YTMACEAuthorizeCallback(id receiver, SEL selector, id request, id callback) {
    YTMACENoteAuthorization(receiver, request);
    ((void (*)(id, SEL, id, id))OriginalAuthorizeCallback)(receiver, selector, request, callback);
}

// The signed-in account's "Bearer ..." header, from YouTube's own authorizer; nil when signed out.
NSString *YTMACEYouTubeAuthHeader(void) {
    id auth = YTMACELatestPlayerAuthorization ?: YTMACERequestAuthorization;
    if (auth == nil) return nil;
    for (NSString *selectorName in @[@"accessToken", @"token", @"authToken", @"oauthToken"]) {
        SEL selector = NSSelectorFromString(selectorName);
        if (![auth respondsToSelector:selector]) continue;
        id value = ((id (*)(id, SEL))objc_msgSend)(auth, selector);
        if ([value isKindOfClass:NSString.class] && [value length] != 0)
            return [@"Bearer " stringByAppendingString:value];
    }
    SEL authorize = NSSelectorFromString(@"authorizeRequest:completionHandler:");
    if ([auth respondsToSelector:authorize]) {
        NSMutableURLRequest *probe = [NSMutableURLRequest requestWithURL:
            [NSURL URLWithString:@"https://youtubei.googleapis.com/youtubei/v1/browse"]];
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        ((void (*)(id, SEL, NSMutableURLRequest *, void (^)(NSError *)))objc_msgSend)(auth, authorize, probe,
            ^(__unused NSError *error) { dispatch_semaphore_signal(done); });
        dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)));
        NSString *header = [probe valueForHTTPHeaderField:@"Authorization"];
        if (header.length != 0) return header;
    }
    return nil;
}

// The IOS client version to send. In YouTube Music the app's own version
// (9.x) isn't a valid YouTube iOS version and the request is refused.
static NSString *YTMACEPlaylistClientVersion(void) {
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier ?: @"";
    if ([bundle containsString:@"youtubemusic"]) return @"21.49.5";
    return [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"21.40.5";
}

static NSString *YTMACELastFetchedPlaylistTitle;
// A page of the last playlist never loaded, so its list is short.
static BOOL YTMACELastPlaylistIncomplete;

// Music album pages are titled "Album - Name" (the request asks for English).
static NSString *YTMACEPlaylistTitleWithoutKind(NSString *title) {
    for (NSString *kind in @[@"Album - ", @"EP - ", @"Single - "]) {
        if ([title hasPrefix:kind] && title.length > kind.length) return [title substringFromIndex:kind.length];
    }
    return title;
}

static NSString *YTMACEPlaylistTitleInJSON(NSDictionary *json) {
    id value = json[@"metadata"][@"playlistMetadataRenderer"][@"title"];
    if ([value isKindOfClass:NSString.class] && [value length] != 0) return value;
    value = json[@"microformat"][@"microformatDataRenderer"][@"title"];
    if ([value isKindOfClass:NSString.class] && [value length] != 0) return value;
    NSDictionary *header = json[@"header"];
    if (![header isKindOfClass:NSDictionary.class]) return nil;
    value = header[@"pageHeaderRenderer"][@"pageTitle"];
    if ([value isKindOfClass:NSString.class] && [value length] != 0) return value;
    for (NSString *name in @[@"playlistHeaderRenderer", @"musicDetailHeaderRenderer", @"musicElementHeaderRenderer",
                             @"musicResponsiveHeaderRenderer", @"musicEditablePlaylistDetailHeaderRenderer"]) {
        NSDictionary *renderer = header[name];
        if (![renderer isKindOfClass:NSDictionary.class]) continue;
        NSString *text = YTMACEPlaylistRunsText(renderer[@"title"]);
        if (text.length != 0) return text;
    }
    return nil;
}

static NSArray<NSDictionary *> *YTMACEFetchPlaylistPages(NSString *playlistID, NSString *authHeader, NSUInteger *pagesOut) {
    NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSString *continuation = nil;
    NSMutableArray<NSString *> *fallbacks = [NSMutableArray array];
    NSMutableSet<NSString *> *tried = [NSMutableSet set];
    NSUInteger empty = 0;
    NSString *visitor = nil;
    NSString *pageID = authHeader.length != 0 ? YTMACEPlayerOnBehalfOfUser() : nil;
    NSString *version = YTMACEPlaylistClientVersion();
    // Signed in from YouTube Music, the token only works as Music's own client.
    BOOL musicClient = authHeader.length != 0 && YTMACEPlaylistIsMusicApp();
    if (musicClient) version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: version;
    NSString *clientName = musicClient ? @"IOS_MUSIC" : @"IOS";
    NSString *agent = [NSString stringWithFormat:
        @"com.google.ios.%@/%@ (iPhone16,2; U; CPU iOS 18_6 like Mac OS X; en_US)",
        musicClient ? @"youtubemusic" : @"youtube", version];
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.HTTPCookieStorage = nil;
    config.HTTPShouldSetCookies = NO;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config];
    NSUInteger page = 0;
    for (; page < 200; page++) {
        NSMutableDictionary *client = [@{@"clientName": clientName, @"clientVersion": version, @"deviceMake": @"Apple",
            @"deviceModel": @"iPhone16,2", @"osName": @"iPhone", @"osVersion": @"18.6", @"hl": @"en", @"gl": @"US"} mutableCopy];
        if (visitor.length != 0) client[@"visitorData"] = visitor;
        NSMutableDictionary *context = [@{@"client": client} mutableCopy];
        if (authHeader.length != 0 && pageID.length != 0) context[@"user"] = @{@"onBehalfOfUser": pageID};
        NSMutableDictionary *body = [@{@"context": context} mutableCopy];
        // Music's Liked Music is YouTube's Liked videos to the iOS client.
        NSString *browseID = !musicClient && [playlistID isEqualToString:@"LM"] ? @"LL" : playlistID;
        if (page == 0) body[@"browseId"] = [browseID hasPrefix:@"VL"] ? browseID : [@"VL" stringByAppendingString:browseID];
        else body[@"continuation"] = continuation;
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:
            [NSURL URLWithString:musicClient ? @"https://music.youtube.com/youtubei/v1/browse?prettyPrint=false"
                                             : @"https://youtubei.googleapis.com/youtubei/v1/browse?prettyPrint=false"]];
        request.HTTPMethod = @"POST";
        request.timeoutInterval = 20.0;
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        [request setValue:agent forHTTPHeaderField:@"User-Agent"];
        [request setValue:musicClient ? @"26" : @"5" forHTTPHeaderField:@"X-Youtube-Client-Name"];
        [request setValue:version forHTTPHeaderField:@"X-Youtube-Client-Version"];
        if (visitor.length != 0) [request setValue:visitor forHTTPHeaderField:@"X-Goog-Visitor-Id"];
        if (authHeader.length != 0) [request setValue:authHeader forHTTPHeaderField:@"Authorization"];
        if (authHeader.length != 0 && pageID.length != 0) [request setValue:pageID forHTTPHeaderField:@"X-Goog-PageId"];
        request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
        NSData *data = nil;
        NSInteger status = 0;
        id json = nil;
        // One bad page would drop every song after it, so give it 3 tries.
        for (NSUInteger attempt = 0; attempt < 3; attempt++) {
            if (attempt != 0) [NSThread sleepForTimeInterval:(double)attempt];
            dispatch_semaphore_t done = dispatch_semaphore_create(0);
            __block NSData *received = nil;
            __block NSInteger code = 0;
            [[session dataTaskWithRequest:request
                completionHandler:^(NSData *result, NSURLResponse *response, __unused NSError *error) {
                received = result;
                if ([response isKindOfClass:NSHTTPURLResponse.class]) code = ((NSHTTPURLResponse *)response).statusCode;
                dispatch_semaphore_signal(done);
            }] resume];
            if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(25 * NSEC_PER_SEC))) == 0) {
                data = received;
                status = code;
            } else {
                data = nil;
                status = 0;
            }
            json = data != nil ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            if ([json isKindOfClass:NSDictionary.class] && status < 400) break;
            if (status >= 400 && status < 500 && status != 429) break;
            YTMACEDownloadLog(@"playlist", @"page %lu try %lu failed status=%ld", (unsigned long)page,
                              (unsigned long)attempt + 1, (long)status);
        }
        if (![json isKindOfClass:NSDictionary.class] || status >= 400) {
            YTMACEDownloadLog(@"playlist", @"page %lu failed status=%ld bytes=%lu auth=%d body=%@", (unsigned long)page,
                              (long)status, (unsigned long)data.length, authHeader.length != 0,
                              data.length < 2000 ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : @"-");
            YTMACELastPlaylistIncomplete = items.count != 0;
            break;
        }
        if (page == 0) {
            NSString *found = YTMACEPlaylistTitleWithoutKind(YTMACEPlaylistTitleInJSON(json));
            if (found.length != 0) YTMACELastFetchedPlaylistTitle = found;
            YTMACEDownloadLog(@"playlist", @"title %@ keys=%@", found ?: @"-",
                              [[json allKeys] componentsJoinedByString:@","]);
        }
        id newVisitor = json[@"responseContext"][@"visitorData"];
        if ([newVisitor isKindOfClass:NSString.class] && [newVisitor length] != 0) visitor = newVisitor;
        NSUInteger before = items.count;
        NSMutableArray<NSString *> *tokens = [NSMutableArray array];
        YTMACECollectPlaylistJSON(json, items, seen, tokens, NO, 0);
        BOOL added = items.count != before;
        if (added) [fallbacks removeAllObjects];
        for (NSString *token in tokens.reverseObjectEnumerator) {
            if (![tried containsObject:token]) [fallbacks insertObject:token atIndex:0];
        }
        continuation = fallbacks.firstObject;
        if (continuation != nil) [fallbacks removeObjectAtIndex:0];
        NSString *alert = nil;
        id alerts = json[@"alerts"];
        if ([alerts isKindOfClass:NSArray.class] && [alerts count] != 0 && [[alerts firstObject] isKindOfClass:NSDictionary.class]) {
            NSDictionary *first = [alerts firstObject];
            NSDictionary *renderer = first[@"alertRenderer"] ?: first[@"alertWithButtonRenderer"];
            if ([renderer isKindOfClass:NSDictionary.class])
                alert = YTMACEPlaylistRunsText(renderer[@"text"]) ?: YTMACEPlaylistRunsText(renderer[@"title"]);
        }
        YTMACEDebugLog(@"playlist", @"page %lu auth=%d status=%ld bytes=%lu added=%lu tokens=%lu alert=%@",
                          (unsigned long)page, authHeader.length != 0, (long)status, (unsigned long)data.length,
                          (unsigned long)(items.count - before), (unsigned long)tokens.count, alert ?: @"-");
        empty = added ? 0 : empty + 1;
        if (continuation.length == 0 || empty >= 2) {
            YTMACEDownloadLog(@"playlist", @"page %lu end items=%lu", (unsigned long)page, (unsigned long)items.count);
            page++;
            break;
        }
        [tried addObject:continuation];
    }
    [session finishTasksAndInvalidate];
    if (pagesOut != NULL) *pagesOut = page;
    return items;
}

static void YTMACEFetchFullPlaylist(NSString *playlistID, void (^completion)(NSArray<NSDictionary *> *items)) {
    YTMACELastPlaylistIncomplete = NO;
    YTMACELastFetchedPlaylistTitle = nil;
    if (playlistID.length == 0) {
        completion(nil);
        return;
    }
    BOOL personal = [playlistID isEqualToString:@"WL"] || [playlistID isEqualToString:@"LL"] ||
        [playlistID isEqualToString:@"LM"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSUInteger pages = 0;
        NSArray<NSDictionary *> *items = personal ? @[] : YTMACEFetchPlaylistPages(playlistID, nil, &pages);
        if (items.count == 0) {
            NSString *header = YTMACEYouTubeAuthHeader();
            YTMACEDebugLog(@"playlist", @"auth personal=%d header=%d player=%d request=%d page=%d", personal,
                              header.length != 0, YTMACELatestPlayerAuthorization != nil,
                              YTMACERequestAuthorization != nil, YTMACEPlayerOnBehalfOfUser().length != 0);
            if (header.length != 0) items = YTMACEFetchPlaylistPages(playlistID, header, &pages);
            else YTMACEDownloadLog(@"playlist", @"no auth header player=%d request=%d",
                                   YTMACELatestPlayerAuthorization != nil, YTMACERequestAuthorization != nil);
        }
        YTMACEDownloadLog(@"playlist", @"fetched %lu items in %lu pages for %@", (unsigned long)items.count,
                          (unsigned long)pages, playlistID);
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(items.count != 0 ? items : nil);
            if (YTMACELastPlaylistIncomplete) {
                YTMACEShowNotice(YTMACELocalized(YTMACEPlaylistIsMusicApp()
                    ? @"Some songs didn't load. Try again to get them all."
                    : @"Some videos didn't load. Try again to get them all."));
            }
        });
    });
}

static void YTMACEShowPlaylistMenu(UIView *source, NSArray<NSDictionary *> *items);

static void YTMACEPresentPlaylistMenu(UIView *source) {
    NSArray<NSDictionary *> *loaded = YTMACECurrentPlaylistItems();
    YTMACEShowNotice(YTMACELocalized(@"Loading playlist…"));
    __weak UIView *weakSource = source;
    YTMACEFetchFullPlaylist(YTMACECurrentPlaylistID, ^(NSArray<NSDictionary *> *full) {
        YTMACEShowPlaylistMenu(weakSource, full.count >= loaded.count ? full : loaded);
    });
}

static void YTMACEShowVideoListMenu(UIView *source, NSArray<NSDictionary *> *items,
                                    NSString *title, NSString *name,
                                    NSString *groupID) {
    NSDictionary *group = groupID.length != 0
        ? @{@"id": groupID, @"title": title ?: @""} : nil;
    YTMACEDownloadCoordinator *coordinator =
        YTMACEDownloadCoordinator.sharedCoordinator;
    NSMutableArray *actions = [NSMutableArray array];
    [actions addObject:[coordinator nativeSheetAction:
        [NSString stringWithFormat:YTMACELocalized(@"Download all of %@ (%lu)"),
            name, (unsigned long)items.count]
        icon:@"play" handler:^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    YTMACEPresentQualityMenu(source, items, nil, group);
                });
        }]];
    [actions addObject:[coordinator nativeSheetAction:
        YTMACELocalized(YTMACEPlaylistIsMusicApp() ? @"Select songs" : @"Select videos") icon:@"doc.on.doc" handler:^{
            YTMACEPlaylistPickerController *picker =
                [[YTMACEPlaylistPickerController alloc]
                    initWithStyle:UITableViewStylePlain];
            picker.items = items;
            picker.selection = [NSMutableSet set];
            for (NSDictionary *item in items) {
                [picker.selection addObject:item[@"videoId"]];
            }
            picker.onDone = ^(NSSet<NSString *> *selection) {
                if (selection.count == 0) {
                    YTMACEShowNotice(YTMACELocalized(YTMACEPlaylistIsMusicApp() ? @"No songs selected" : @"No videos selected"));
                    return;
                }
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                    (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        YTMACEPresentQualityMenu(source, items, selection, group);
                    });
            };
            UINavigationController *navigation = [[UINavigationController alloc]
                initWithRootViewController:picker];
            [YTMACEPlaylistTopController() presentViewController:navigation
                                                        animated:YES
                                                      completion:nil];
        }]];
    [coordinator presentPlaylistSheetWithTitle:title
        subtitle:YTMACEPlaylistIsMusicApp() && items.count == 1 ? YTMACELocalized(@"1 song")
            : [NSString stringWithFormat:YTMACELocalized(YTMACEPlaylistIsMusicApp() ? @"%lu songs" : @"%lu videos"),
            (unsigned long)items.count]
        sourceView:YTMACESheetAnchorForView(source)
        actions:actions];
}

static void YTMACEShowPlaylistMenu(UIView *source, NSArray<NSDictionary *> *items) {
    if (items.count == 0) {
        YTMACEShowNotice(YTMACELocalized(
            @"Scroll the playlist once so YTMACE can read it, then try again."));
        return;
    }
    const BOOL named = YTMACECurrentPlaylistTitle.length != 0;
    YTMACEShowVideoListMenu(source, items,
        named ? YTMACECurrentPlaylistTitle : YTMACELocalized(@"Playlist"),
        named ? YTMACECurrentPlaylistTitle : YTMACELocalized(@"playlist"),
        YTMACECurrentPlaylistID);
}

// Every item of a playlist (or album), for callers outside this file.
void YTMACEFetchPlaylistItems(NSString *playlistID, void (^completion)(NSArray<NSDictionary *> *items)) {
    YTMACEFetchFullPlaylist(playlistID, completion);
}

NSString *YTMACEFetchedPlaylistTitle(void) {
    return YTMACELastFetchedPlaylistTitle;
}

void YTMACEPresentPlaylistDownloadMenu(NSArray<NSDictionary *> *items, NSString *title,
                                       NSString *playlistID, UIView *source) {
    NSString *name = title.length != 0 ? title : YTMACELocalized(@"Playlist");
    YTMACEShowVideoListMenu(source, items, name, name, playlistID);
}

void YTMACEPresentVideoListDownloadMenu(NSArray<NSDictionary *> *items,
                                        NSString *title, UIView *source) {
    NSMutableArray<NSDictionary *> *list = [NSMutableArray array];
    for (NSDictionary *item in items) {
        NSString *videoID = item[@"videoId"];
        if (videoID.length == 0) continue;
        if ([item[@"thumbnail"] length] != 0) {
            [list addObject:item];
            continue;
        }
        NSMutableDictionary *copy = [item mutableCopy];
        copy[@"thumbnail"] = [NSString stringWithFormat:
            @"https://i.ytimg.com/vi/%@/mqdefault.jpg", videoID];
        [list addObject:copy];
    }
    if (list.count == 0) {
        YTMACEShowNotice(YTMACELocalized(YTMACEPlaylistIsMusicApp() ? @"No songs selected" : @"No videos selected"));
        return;
    }
    YTMACEShowVideoListMenu(source, list, title, title,
        title.length != 0 ? [@"list:" stringByAppendingString:title] : nil);
}

@interface YTMACEPlaylistButtonTarget : NSObject
+ (instancetype)shared;
- (void)tapped:(UIButton *)sender;
@end

@implementation YTMACEPlaylistButtonTarget

+ (instancetype)shared {
    static YTMACEPlaylistButtonTarget *shared;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ shared = [self new]; });
    return shared;
}

- (void)tapped:(UIButton *)sender {
    YTMACEPresentPlaylistMenu(sender);
}

@end

static NSData *YTMACEDecodeBlob(NSString *line) {
    NSRange marker = [line rangeOfString:@": \""];
    NSString *escaped = marker.location != NSNotFound
        ? [line substringFromIndex:NSMaxRange(marker)] : line;
    NSUInteger length = escaped.length;
    NSMutableData *bytes = [NSMutableData dataWithCapacity:length];
    NSUInteger index = 0;
    while (index < length) {
        unichar c = [escaped characterAtIndex:index];
        if (c != '\\' || index + 1 >= length) {
            if (c < 128) {
                unsigned char raw = (unsigned char)c;
                [bytes appendBytes:&raw length:1];
            } else {
                NSString *piece = [NSString stringWithCharacters:&c length:1];
                [bytes appendData:[piece dataUsingEncoding:NSUTF8StringEncoding]];
            }
            index++;
            continue;
        }
        unichar next = [escaped characterAtIndex:index + 1];
        unsigned char raw = 0;
        if (next == 'n') { raw = '\n'; index += 2; }
        else if (next == 't') { raw = '\t'; index += 2; }
        else if (next == 'r') { raw = '\r'; index += 2; }
        else if (next == '"') { raw = '"'; index += 2; }
        else if (next == '\\') { raw = '\\'; index += 2; }
        else if (next >= '0' && next <= '7') {
            NSUInteger digits = 0;
            int value = 0;
            while (digits < 3 && index + 1 + digits < length) {
                unichar digit = [escaped characterAtIndex:index + 1 + digits];
                if (digit < '0' || digit > '7') break;
                value = value * 8 + (digit - '0');
                digits++;
            }
            if (digits == 0) { raw = '\\'; index++; }
            else { raw = (unsigned char)(value & 0xFF); index += 1 + digits; }
        } else { raw = '\\'; index++; }
        [bytes appendBytes:&raw length:1];
    }
    return bytes;
}

static BOOL YTMACELooksLikeJunk(NSString *run) {
    static NSArray<NSString *> *phrases;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        phrases = @[@"SharePlay", @"Save to", @"Remove from", @"queue",
                    @"Play on", @"Action menu", @"Learn more", @"http", @"|",
                    @"%3D", @" views", @" ago", @"Delete", @"Download",
                    @"ytimg", @"googlevideo", @".eml"];
    });
    for (NSString *phrase in phrases) {
        if ([run containsString:phrase]) return YES;
    }
    return NO;
}

static NSString *YTMACETitleFromBlob(NSData *blob) {
    const unsigned char *bytes = (const unsigned char *)blob.bytes;
    NSUInteger length = blob.length;
    NSMutableDictionary<NSString *, NSNumber *> *counts =
        [NSMutableDictionary dictionary];
    for (NSUInteger index = 0; index + 1 < length; index++) {
        NSUInteger runLength = bytes[index];
        if (runLength < 6 || runLength > 120) continue;
        if (index + 1 + runLength > length) continue;
        NSString *run = [[NSString alloc]
            initWithBytes:bytes + index + 1
                   length:runLength
                 encoding:NSUTF8StringEncoding];
        if (run == nil) continue;
        if ([run rangeOfString:@" "].location == NSNotFound) continue;
        if ([run rangeOfString:@"_"].location != NSNotFound) continue;
        if (![run isEqualToString:[run stringByTrimmingCharactersInSet:
                NSCharacterSet.whitespaceAndNewlineCharacterSet]]) {
            continue;
        }
        BOOL control = NO;
        for (NSUInteger i = 0; i < run.length; i++) {
            if ([run characterAtIndex:i] < 32) { control = YES; break; }
        }
        if (control || YTMACELooksLikeJunk(run)) continue;
        counts[run] = @(counts[run].integerValue + 1);
    }
    NSString *best = nil;
    for (NSString *run in counts) {
        if (counts[run].integerValue < 2) continue;
        if (run.length > best.length) best = run;
    }
    return best;
}

static NSArray<NSDictionary *> *YTMACEExtractPlaylistItems(id model) {
    if (model == nil) return @[];
    NSString *dump = nil;
    @try {
        dump = [model description];
    } @catch (__unused NSException *exception) {
        return @[];
    }
    if (dump.length == 0) return @[];
    static NSRegularExpression *expression;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        expression = [NSRegularExpression
            regularExpressionWithPattern:@"\\\\n\\\\013([A-Za-z0-9_-]{11})"
                                 options:0
                                   error:NULL];
    });
    NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSString *line in [dump componentsSeparatedByString:@"\n"]) {
        NSArray<NSTextCheckingResult *> *matches = [expression
            matchesInString:line options:0 range:NSMakeRange(0, line.length)];
        if (matches.count == 0) continue;
        NSString *videoID = nil;
        for (NSTextCheckingResult *candidate in matches) {
            NSString *identifier =
                [line substringWithRange:[candidate rangeAtIndex:1]];
            if ([line containsString:[NSString stringWithFormat:
                    @"i.ytimg.com/vi/%@", identifier]]) {
                videoID = identifier;
                break;
            }
        }
        if (videoID == nil || [seen containsObject:videoID]) continue;
        [seen addObject:videoID];
        NSString *title = YTMACETitleFromBlob(YTMACEDecodeBlob(line));
        [items addObject:@{
            @"videoId": videoID,
            @"title": title.length != 0 ? title : videoID,
            @"thumbnail": [NSString stringWithFormat:
                @"https://i.ytimg.com/vi/%@/hqdefault.jpg", videoID]
        }];
    }
    static NSRegularExpression *titleExpression;
    static dispatch_once_t titleToken;
    dispatch_once(&titleToken, ^{
        titleExpression = [NSRegularExpression
            regularExpressionWithPattern:@"page_title:\\s*\"([^\"]{1,120})\""
                                 options:0
                                   error:NULL];
    });
    NSTextCheckingResult *titleMatch = [titleExpression
        firstMatchInString:dump options:0 range:NSMakeRange(0, dump.length)];
    if (titleMatch != nil) {
        YTMACECurrentPlaylistTitle =
            [dump substringWithRange:[titleMatch rangeAtIndex:1]];
    }
    return items;
}

static NSArray<NSDictionary *> *YTMACECurrentPlaylistItems(void) {
    NSString *playlistID = YTMACECurrentPlaylistID;
    UIViewController *browse = YTMACEPlaylistBrowseController;
    NSArray<NSDictionary *> *found = nil;
    for (NSString *name in @[@"response", @"model", @"browseResponse"]) {
        id model = YTMACEPlaylistValue(browse, name);
        NSArray<NSDictionary *> *items = YTMACEExtractPlaylistItems(model);
        if (items.count != 0) { found = items; break; }
    }
    if (playlistID.length == 0) return found ?: @[];
    NSMutableArray<NSDictionary *> *cached = YTMACEPlaylistItems[playlistID];
    if (cached == nil) {
        cached = [NSMutableArray array];
        YTMACEPlaylistItems[playlistID] = cached;
        YTMACEPlaylistSeen[playlistID] = [NSMutableSet set];
    }
    NSMutableSet<NSString *> *seen = YTMACEPlaylistSeen[playlistID];
    for (NSDictionary *item in found) {
        NSString *videoID = item[@"videoId"];
        if ([seen containsObject:videoID]) continue;
        [seen addObject:videoID];
        [cached addObject:item];
    }
    return [cached copy];
}

static IMP OriginalBrowseAppear;

static void YTMACERefreshHeaderBars(UIView *root);

static IMP OriginalBrowseDisappear;

static void YTMACEBrowseDisappear(UIViewController *receiver, SEL selector,
                                  BOOL animated) {
    if (OriginalBrowseDisappear != NULL) {
        ((void (*)(id, SEL, BOOL))OriginalBrowseDisappear)(receiver, selector,
                                                            animated);
    }
    if (YTMACEPlaylistBrowseController != nil &&
        YTMACEPlaylistBrowseController != receiver) {
        return;
    }
    YTMACECurrentPlaylistID = nil;
    YTMACEPlaylistBrowseController = nil;
    YTMACERefreshHeaderBars(receiver.view.window ?: receiver.view);
}

static void YTMACEBrowseAppear(UIViewController *receiver, SEL selector,
                               BOOL animated) {
    if (OriginalBrowseAppear != NULL) {
        ((void (*)(id, SEL, BOOL))OriginalBrowseAppear)(receiver, selector,
                                                        animated);
    }
    id value = YTMACEPlaylistValue(receiver, @"browseIdentifier");
    NSString *browseID = [value isKindOfClass:NSString.class] ? value : nil;
    if (browseID.length == 0) return;
    if ([browseID hasPrefix:@"VL"]) {
        YTMACECurrentPlaylistID = [browseID substringFromIndex:2];
        YTMACEPlaylistBrowseController = receiver;
    } else {
        YTMACECurrentPlaylistID = nil;
        YTMACEPlaylistBrowseController = nil;
    }
    YTMACERefreshHeaderBars(receiver.view.window ?: receiver.view);
}

static IMP OriginalSetRightBarButtonItems;

static UIButton *YTMACEPlaylistButton;
static UIView *YTMACEPlaylistButtonHost;

// With top bar glass on, ours sits flush against YouTube's row and the row's
// glass pill is stretched over it (GlassChrome), styled like YouTube's icons.
static BOOL YTMACEPlaylistButtonGlass(void) {
    return YTMACELiquidGlassAvailable() &&
        YTMACEFeatureEnabled(@"YTMACE.Preference.Glass.TopBar");
}

static void YTMACEStylePlaylistButton(void) {
    UIButton *button = YTMACEPlaylistButton;
    button.configuration = nil;
    // The glass may have hidden it behind its copy; it shows until the
    // glass takes it in again.
    button.alpha = 1.0;
    button.userInteractionEnabled = YES;
    YTMACEPlaylistButtonHost.userInteractionEnabled = YES;
    if (YTMACEPlaylistButtonGlass()) {
        UIImage *icon = YTMACEYouTubeIconImage(147) ?: YTMACEDownloadGlyphImage();
        [button setImage:icon forState:UIControlStateNormal];
        YTMACEPlaylistButtonHost.frame = CGRectMake(0.0, 0.0, 40.0, 40.0);
        button.frame = YTMACEPlaylistButtonHost.bounds;
        return;
    }
    [button setImage:YTMACEDownloadGlyphImage() forState:UIControlStateNormal];
    YTMACEPlaylistButtonHost.frame = CGRectMake(0.0, 0.0, 32.0, 32.0);
    button.frame = YTMACEPlaylistButtonHost.bounds;
}

static UIBarButtonItem *YTMACEPlaylistBarItem(void) {
    static UIBarButtonItem *item;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.tag = YTMACEPlaylistButtonTag;
        button.accessibilityIdentifier = @"YTMACE Playlist Download";
        button.accessibilityLabel = YTMACELocalized(@"Download playlist");
        button.tintColor = UIColor.whiteColor;
        [button addTarget:YTMACEPlaylistButtonTarget.shared
                   action:@selector(tapped:)
         forControlEvents:UIControlEventTouchUpInside];
        UIView *host = [UIView new];
        [host addSubview:button];
        YTMACEPlaylistButton = button;
        YTMACEPlaylistButtonHost = host;
        item = [[UIBarButtonItem alloc] initWithCustomView:host];
    });
    YTMACEStylePlaylistButton();
    return item;
}

static void YTMACESetRightBarButtonItems(UIView *receiver, SEL selector,
                                         NSArray *items) {
    NSArray *result = items;
    if (YTMACEPlaylistDownloadEnabled() && YTMACECurrentPlaylistID.length != 0) {
        UIBarButtonItem *ours = YTMACEPlaylistBarItem();
        if (![items containsObject:ours]) {
            NSMutableArray *merged = items != nil
                ? [items mutableCopy] : [NSMutableArray array];
            [merged insertObject:ours atIndex:0];
            result = merged;
        }
    }
    if (OriginalSetRightBarButtonItems != NULL) {
        ((void (*)(id, SEL, id))OriginalSetRightBarButtonItems)(
            receiver, selector, result);
    }
    if (result != items && YTMACEPlaylistButtonGlass()) {
        // The row's glass was sized before ours arrived; size it again.
        __weak UIView *weakHeader = receiver;
        dispatch_async(dispatch_get_main_queue(), ^{
            UIView *header = weakHeader;
            NSMutableArray<UIView *> *queue = header != nil ? [NSMutableArray arrayWithObject:header] : nil;
            NSUInteger visited = 0;
            while (queue.count != 0 && visited++ < 300) {
                UIView *node = queue.firstObject;
                [queue removeObjectAtIndex:0];
                if ([NSStringFromClass(node.class) isEqualToString:@"YTRightNavigationButtons"]) {
                    YTMACEApplyTopNavigationGlass(node);
                    return;
                }
                [queue addObjectsFromArray:node.subviews];
            }
        });
    }
}

static void YTMACERefreshHeaderBars(UIView *root) {
    if (root == nil) return;
    if ([NSStringFromClass(root.class) isEqualToString:@"YTHeaderView"]) {
        SEL getter = NSSelectorFromString(@"rightBarButtonItems");
        SEL setter = NSSelectorFromString(@"setRightBarButtonItems:");
        if ([root respondsToSelector:getter] &&
            [root respondsToSelector:setter]) {
            id current = ((id (*)(id, SEL))objc_msgSend)(root, getter);
            ((void (*)(id, SEL, id))objc_msgSend)(root, setter, current);
        }
        return;
    }
    for (UIView *child in root.subviews) {
        YTMACERefreshHeaderBars(child);
    }
}

// The signed-in account's token, for private playlists (Liked Music).
void YTMACEInstallPlaylistAuthHooks(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        YTMACEInstallInstanceHook(@"SSOAuthorizationImpl", @"authorizeRequest:completionHandler:",
                                  (IMP)YTMACEAuthorizeCompletion, &OriginalAuthorizeCompletion);
        YTMACEInstallInstanceHook(@"SSOAuthorizationImpl", @"authorizeRequest:callback:",
                                  (IMP)YTMACEAuthorizeCallback, &OriginalAuthorizeCallback);
    });
}

void YTMACEInstallPlaylistDownloaderHooks(void) {
    if (YTMACEPlaylistItems == nil) {
        YTMACEPlaylistItems = [NSMutableDictionary dictionary];
        YTMACEPlaylistSeen = [NSMutableDictionary dictionary];
        YTMACEPlaylistThumbnails = [NSMutableDictionary dictionary];
    }
    BOOL contents = YTMACEInstallInstanceHook(@"YTIPlaylistVideoListRenderer",
                                              @"contentsArray",
                                              (IMP)YTMACEPlaylistContents,
                                              &OriginalPlaylistContents);
    BOOL header = YTMACEInstallInstanceHook(@"YTPageHeaderViewController",
                                            @"loadWithModel:",
                                            (IMP)YTMACEPlaylistHeaderModel,
                                            &OriginalPlaylistHeaderModel);
    BOOL layout = YTMACEInstallInstanceHook(@"YTHeaderView",
                                            @"setRightBarButtonItems:",
                                            (IMP)YTMACESetRightBarButtonItems,
                                            &OriginalSetRightBarButtonItems);
    YTMACEDownloadLog(@"playlist",
        @"hooks contents=%d header=%d layout=%d", contents, header, layout);
    YTMACEInstallPlaylistAuthHooks();
    YTMACEInstallInstanceHook(@"YTBrowseViewController", @"viewDidAppear:",
                              (IMP)YTMACEBrowseAppear, &OriginalBrowseAppear);
    YTMACEInstallInstanceHook(@"YTBrowseViewController", @"viewWillDisappear:",
                              (IMP)YTMACEBrowseDisappear,
                              &OriginalBrowseDisappear);
}
