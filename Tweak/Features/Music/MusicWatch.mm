#import "../../YTMACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Localization.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadLog.h"
#import "../Downloads/DownloadPlaylists.h"
#import "../Downloads/MediaArtwork.h"
#import "../Downloads/YTMACEDownloadPlayerController.h"

#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

// The Apple Watch app gets everything from the phone: it asks for lists, images
// and playback in messages the phone app answers. Without Premium the server
// sends the phone no lists for it, so they're made here from normal browsing
// and from the user's own downloads.

extern NSString *YTMACEYouTubeAuthHeader(void);
extern NSString *YTMACEPlayerOnBehalfOfUser(void);

static NSString *const YTMACEWatchAppKey = @"YTMACE.Preference.Music.WatchApp";
static NSString *const YTMACEWatchRootHome = @"ytmace.home";
static NSString *const YTMACEWatchRootLibrary = @"ytmace.library";
static NSString *const YTMACEWatchRootDownloads = @"ytmace.downloads";
static NSString *const YTMACEWatchGroupPrefix = @"ytmace.group.";
static NSString *const YTMACEWatchFilePrefix = @"ytmace.file.";
static NSString *const YTMACEWatchPlayPrefix = @"ytmace.play.";
static NSString *const YTMACEWatchIconPrefix = @"ytmace.icon.";
static const NSUInteger YTMACEWatchMaxItems = 40;

typedef void (^YTMACEWatchReply)(id response);
typedef void (^YTMACEWatchItems)(NSArray *items);

static BOOL YTMACEWatchOn(void) { return YTMACEFeatureEnabled(YTMACEWatchAppKey); }

@interface NSObject (YTMACEWatchRouter)
- (void)processGetPlayerInfoRequest:(id)request completion:(id)completion;
@end

#pragma mark - Messages

static id YTMACEWatchMessage(NSString *name) { return [NSClassFromString([@"YTMX" stringByAppendingString:name]) new]; }

static void YTMACEWatchSet(id message, NSString *key, id value) {
    if (message != nil && value != nil) [message setValue:value forKey:key];
}

// Identifier types: 1 the app's own, 2 a playlist, 3 a song.
static id YTMACEWatchIdentifier(NSInteger type, NSString *raw) {
    id identifier = YTMACEWatchMessage(@"SDKIdentifier");
    YTMACEWatchSet(identifier, @"type", @(type));
    YTMACEWatchSet(identifier, @"rawId", raw);
    return identifier;
}

static id YTMACEWatchItem(NSInteger type, NSString *raw, NSString *title, NSString *subtitle,
                          NSString *image, BOOL playable, BOOL browsable) {
    id item = YTMACEWatchMessage(@"MediaItem");
    YTMACEWatchSet(item, @"mediaItemIdentifier", YTMACEWatchIdentifier(type, raw));
    YTMACEWatchSet(item, @"title", title.length != 0 ? title : raw);
    YTMACEWatchSet(item, @"subtitle", subtitle ?: @"");
    YTMACEWatchSet(item, @"imageIdentifier", image ?: @"");
    YTMACEWatchSet(item, @"isPlayable", @(playable));
    YTMACEWatchSet(item, @"isBrowsable", @(browsable));
    return item;
}

// The watch walks a tree: every folder lists its children's identifiers, then
// it asks for those items by identifier. So each item made is kept here.
static NSMutableDictionary<NSString *, id> *YTMACEWatchCache(void) {
    static NSMutableDictionary *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    return cache;
}

static NSString *YTMACEWatchRawID(id identifier) {
    id raw = [identifier valueForKey:@"rawId"];
    return [raw isKindOfClass:NSString.class] ? raw : @"";
}

// Requests reach the router either bare or inside the full request.
static id YTMACEWatchInner(id request, NSString *field) {
    return [request respondsToSelector:NSSelectorFromString(field)] ? [request valueForKey:field] : request;
}

static NSArray *YTMACEWatchCapped(NSArray *items) {
    return items.count > YTMACEWatchMaxItems ? [items subarrayWithRange:NSMakeRange(0, YTMACEWatchMaxItems)] : items;
}

static void YTMACEWatchKeep(NSArray *items) {
    for (id item in items) YTMACEWatchCache()[YTMACEWatchRawID([item valueForKey:@"mediaItemIdentifier"])] = item;
}

static void YTMACEWatchSetChildren(id item, NSArray *children) {
    NSArray *kept = YTMACEWatchCapped(children);
    YTMACEWatchKeep(kept);
    YTMACEWatchSet(item, @"childMediaItemIdentifiersArray", [[kept valueForKey:@"mediaItemIdentifier"] mutableCopy]);
}

static void YTMACEWatchReplyItems(NSString *requestField, id request, NSArray *items, YTMACEWatchReply reply) {
    id list = YTMACEWatchMessage(@"GetMediaItemsResponse");
    YTMACEWatchSet(list, requestField, request);
    // Items it asked for by identifier all have to be there.
    NSArray *shown = [requestField isEqualToString:@"mediaItemsRequest"] ? items : YTMACEWatchCapped(items);
    YTMACEWatchKeep(shown);
    YTMACEWatchSet(list, @"mediaItemsArray", [shown mutableCopy]);
    id response = YTMACEWatchMessage(@"MusicSDKResponse");
    YTMACEWatchSet(response, @"getMediaItemsResponse", list);
    YTMACEDebugLog(@"watch", @"%@ answered items=%lu", requestField, (unsigned long)shown.count);
    if (reply != nil) reply(response);
}

#pragma mark - Lists from YouTube Music

static NSString *YTMACEWatchText(id value) {
    if ([value isKindOfClass:NSString.class]) return value;
    if (![value isKindOfClass:NSDictionary.class]) return nil;
    if ([value[@"simpleText"] isKindOfClass:NSString.class]) return value[@"simpleText"];
    NSMutableString *text = [NSMutableString string];
    for (NSDictionary *run in [value[@"runs"] isKindOfClass:NSArray.class] ? value[@"runs"] : @[]) {
        if ([run isKindOfClass:NSDictionary.class] && [run[@"text"] isKindOfClass:NSString.class]) [text appendString:run[@"text"]];
    }
    return text.length != 0 ? text : nil;
}

static id YTMACEWatchFind(id node, NSString *key, NSUInteger depth) {
    if (depth == 0) return nil;
    if ([node isKindOfClass:NSDictionary.class]) {
        if (node[key] != nil) return node[key];
        for (NSString *child in node) {
            // Menus name other songs and playlists.
            if ([child isEqualToString:@"menu"]) continue;
            id found = YTMACEWatchFind(node[child], key, depth - 1);
            if (found != nil) return found;
        }
    } else if ([node isKindOfClass:NSArray.class]) {
        for (id child in node) {
            id found = YTMACEWatchFind(child, key, depth - 1);
            if (found != nil) return found;
        }
    }
    return nil;
}

static NSString *YTMACEWatchThumbnail(NSDictionary *row) {
    NSArray *sizes = YTMACEWatchFind(row[@"thumbnailRenderer"] ?: row[@"thumbnail"], @"thumbnails", 6);
    if (![sizes isKindOfClass:NSArray.class]) sizes = YTMACEWatchFind(row[@"thumbnail"] ?: row[@"image"], @"sources", 6);
    NSDictionary *first = [sizes isKindOfClass:NSArray.class] ? sizes.firstObject : nil;
    return [first isKindOfClass:NSDictionary.class] && [first[@"url"] isKindOfClass:NSString.class] ? first[@"url"] : nil;
}

static id YTMACEWatchItemFromRow(NSDictionary *row, BOOL tile) {
    NSString *title = YTMACEWatchText(row[@"title"]);
    if (title.length == 0) return nil;
    NSString *subtitle = YTMACEWatchText(row[@"subtitle"]);
    NSDictionary *tap = nil;
    for (NSString *name in @[@"startPlaybackCommand", @"navigationEndpoint", @"onTap", @"tapCommand"]) {
        if ([row[name] isKindOfClass:NSDictionary.class]) { tap = row[name]; break; }
    }
    if ([tap[@"innertubeCommand"] isKindOfClass:NSDictionary.class]) tap = tap[@"innertubeCommand"];
    if (tap == nil) return nil;
    NSString *video = tap[@"watchEndpoint"][@"videoId"];
    NSString *within = tap[@"watchEndpoint"][@"playlistId"];
    // Home's playlist tiles play their first song within the playlist. A song's
    // own tile names its radio (RDAMVM) instead.
    if (tile && [within isKindOfClass:NSString.class] && within.length != 0 && ![within hasPrefix:@"RDAMVM"])
        return YTMACEWatchItem(2, within, title, subtitle, YTMACEWatchThumbnail(row), YES, NO);
    if ([video isKindOfClass:NSString.class] && video.length == 11)
        return YTMACEWatchItem(3, video, title, subtitle, YTMACEWatchThumbnail(row), YES, NO);
    NSString *list = tap[@"watchPlaylistEndpoint"][@"playlistId"];
    if ([list isKindOfClass:NSString.class]) return YTMACEWatchItem(2, list, title, subtitle, YTMACEWatchThumbnail(row), YES, NO);
    NSString *browse = tap[@"browseEndpoint"][@"browseId"];
    if (![browse isKindOfClass:NSString.class]) return nil;
    if ([browse hasPrefix:@"VL"])
        return YTMACEWatchItem(2, [browse substringFromIndex:2], title, subtitle, YTMACEWatchThumbnail(row), YES, NO);
    if ([browse hasPrefix:@"MPREb"]) {
        // An album's own page ID can't be played; its play button has the playlist.
        NSString *album = YTMACEWatchFind(row[@"thumbnailOverlay"] ?: row[@"menu"], @"playlistId", 14);
        if ([album isKindOfClass:NSString.class]) return YTMACEWatchItem(2, album, title, subtitle, YTMACEWatchThumbnail(row), YES, NO);
    }
    return nil;
}

static void YTMACEWatchCollect(id node, NSMutableArray *items, NSMutableSet *seen, NSUInteger depth) {
    if (depth > 40 || items.count >= YTMACEWatchMaxItems) return;
    if ([node isKindOfClass:NSArray.class]) {
        for (id child in node) YTMACEWatchCollect(child, items, seen, depth + 1);
        return;
    }
    if (![node isKindOfClass:NSDictionary.class]) return;
    for (NSString *name in @[@"musicTwoRowItemRenderer", @"musicTwoColumnItemRenderer"]) {
        NSDictionary *row = node[name];
        if (![row isKindOfClass:NSDictionary.class]) continue;
        id item = YTMACEWatchItemFromRow(row, NO);
        NSString *raw = item != nil ? YTMACEWatchRawID([item valueForKey:@"mediaItemIdentifier"]) : nil;
        if (raw.length != 0 && ![seen containsObject:raw]) {
            [seen addObject:raw];
            [items addObject:item];
        }
        return;
    }
    // Home's tiles have no renderer name of their own.
    if ([node[@"title"] isKindOfClass:NSString.class] && (node[@"thumbnail"] != nil || node[@"image"] != nil)) {
        id item = YTMACEWatchItemFromRow(node, YES);
        NSString *raw = item != nil ? YTMACEWatchRawID([item valueForKey:@"mediaItemIdentifier"]) : nil;
        if (raw.length != 0) {
            if (![seen containsObject:raw]) {
                [seen addObject:raw];
                [items addObject:item];
            }
            return;
        }
    }
    for (NSString *key in node) {
        if ([key isEqualToString:@"menu"] || [key isEqualToString:@"onLongPress"]) continue;
        YTMACEWatchCollect(node[key], items, seen, depth + 1);
    }
}

static void YTMACEWatchBrowse(NSString *browseID, YTMACEWatchItems done) {
    YTMACEDebugLog(@"watch", @"browse %@ asked", browseID);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *header = YTMACEYouTubeAuthHeader();
        NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"9.39.2";
        NSMutableDictionary *context = [@{@"client": @{@"clientName": @"IOS_MUSIC", @"clientVersion": version,
            @"deviceMake": @"Apple", @"deviceModel": @"iPhone16,2", @"osName": @"iPhone", @"osVersion": @"18.6",
            @"hl": NSLocale.preferredLanguages.firstObject ?: @"en"}} mutableCopy];
        NSString *page = header.length != 0 ? YTMACEPlayerOnBehalfOfUser() : nil;
        if (page.length != 0) context[@"user"] = @{@"onBehalfOfUser": page};
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:
            [NSURL URLWithString:@"https://music.youtube.com/youtubei/v1/browse?prettyPrint=false"]];
        request.HTTPMethod = @"POST";
        request.timeoutInterval = 15.0;
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        [request setValue:[NSString stringWithFormat:@"com.google.ios.youtubemusic/%@ (iPhone16,2; U; CPU iOS 18_6 like Mac OS X; en_US)", version]
            forHTTPHeaderField:@"User-Agent"];
        [request setValue:@"26" forHTTPHeaderField:@"X-Youtube-Client-Name"];
        [request setValue:version forHTTPHeaderField:@"X-Youtube-Client-Version"];
        if (header.length != 0) [request setValue:header forHTTPHeaderField:@"Authorization"];
        if (page.length != 0) [request setValue:page forHTTPHeaderField:@"X-Goog-PageId"];
        request.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"context": context, @"browseId": browseID} options:0 error:nil];
        [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, __unused NSError *error) {
            id json = data != nil ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            NSMutableArray *items = [NSMutableArray array];
            YTMACEWatchCollect(json, items, [NSMutableSet set], 0);
            NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
            YTMACEDebugLog(@"watch", @"browse %@ auth=%d status=%ld bytes=%lu items=%lu", browseID, header.length != 0,
                           (long)status, (unsigned long)data.length, (unsigned long)items.count);
            dispatch_async(dispatch_get_main_queue(), ^{ done(items); });
        }] resume];
    });
}

#pragma mark - Lists from the downloads

static NSString *YTMACEWatchFileTitle(NSURL *URL) { return URL.lastPathComponent.stringByDeletingPathExtension; }

static id YTMACEWatchFileItem(NSURL *URL) {
    YTMACEDownloadPlaylistStore *store = YTMACEDownloadPlaylistStore.sharedStore;
    NSString *raw = [YTMACEWatchFilePrefix stringByAppendingString:[store keyForURL:URL]];
    NSString *channel = YTMACECachedMediaInfo(URL)[@"channel"];
    return YTMACEWatchItem(1, raw, YTMACEWatchFileTitle(URL), channel, raw, YES, NO);
}

static NSArray<NSURL *> *YTMACEWatchFiles(NSString *raw) {
    YTMACEDownloadPlaylistStore *store = YTMACEDownloadPlaylistStore.sharedStore;
    if ([raw hasPrefix:YTMACEWatchGroupPrefix]) {
        YTMACEDownloadPlaylist *playlist = [store playlistWithIdentifier:[raw substringFromIndex:YTMACEWatchGroupPrefix.length]];
        return playlist != nil ? [store resolvedURLsForPlaylist:playlist library:[store libraryFilesByKey]] : @[];
    }
    return YTMACEDownloadedMediaFiles(@[@"Audio"]);
}

static NSArray *YTMACEWatchFileItems(NSArray<NSURL *> *files) {
    NSMutableArray *items = [NSMutableArray array];
    for (NSURL *URL in files) [items addObject:YTMACEWatchFileItem(URL)];
    return items;
}

static NSArray *YTMACEWatchDownloads(void) {
    NSMutableArray *items = [NSMutableArray array];
    for (YTMACEDownloadPlaylist *playlist in YTMACEDownloadPlaylistStore.sharedStore.playlists) {
        NSString *raw = [YTMACEWatchGroupPrefix stringByAppendingString:playlist.identifier];
        NSArray *songs = YTMACEWatchFileItems(YTMACEWatchFiles(raw));
        if (songs.count == 0) continue;
        id group = YTMACEWatchItem(1, raw, playlist.title, @"", @"ytmace.icon.music.note.list", NO, YES);
        YTMACEWatchSetChildren(group, songs);
        [items addObject:group];
    }
    [items addObjectsFromArray:YTMACEWatchFileItems(YTMACEWatchFiles(YTMACEWatchRootDownloads))];
    return items;
}

static void YTMACEWatchBrowse(NSString *browseID, YTMACEWatchItems done);

// The songs of the Library's playlists, so they can be opened on the watch. It
// reads every folder up front, so only so many are filled.
static void YTMACEWatchFillPlaylists(NSArray *items, dispatch_block_t done) {
    static const NSUInteger lists = 8, songs = 20;
    dispatch_group_t group = dispatch_group_create();
    NSUInteger filled = 0;
    for (id item in items) {
        id identifier = [item valueForKey:@"mediaItemIdentifier"];
        if ([[identifier valueForKey:@"type"] integerValue] != 2 || filled++ >= lists) continue;
        dispatch_group_enter(group);
        YTMACEWatchBrowse([@"VL" stringByAppendingString:YTMACEWatchRawID(identifier)], ^(NSArray *children) {
            if (children.count > songs) children = [children subarrayWithRange:NSMakeRange(0, songs)];
            if (children.count != 0) {
                // A folder that can be played is never opened, so playing it is
                // the first thing inside.
                id all = YTMACEWatchItem(1, [YTMACEWatchPlayPrefix stringByAppendingString:YTMACEWatchRawID(identifier)],
                                         YTMACELocalized(@"Play all"), @"", @"ytmace.icon.play.fill", YES, NO);
                YTMACEWatchSetChildren(item, [@[all] arrayByAddingObjectsFromArray:children]);
                YTMACEWatchSet(item, @"isBrowsable", @YES);
                YTMACEWatchSet(item, @"isPlayable", @NO);
            }
            dispatch_group_leave(group);
        });
    }
    dispatch_group_notify(group, dispatch_get_main_queue(), done);
}

// The watch gives up after a few seconds, so what YouTube sent last is used
// right away and refreshed behind it.
static NSArray *YTMACEWatchHomeItems, *YTMACEWatchLibraryItems;
static CFTimeInterval YTMACEWatchLoadedAt;

static void YTMACEWatchLoad(dispatch_block_t done) {
    __block NSArray *home = @[], *library = @[];
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_enter(group);
    YTMACEWatchBrowse(@"FEmusic_home", ^(NSArray *items) { home = items; dispatch_group_leave(group); });
    dispatch_group_enter(group);
    YTMACEWatchBrowse(@"FEmusic_library_landing", ^(NSArray *items) {
        library = items;
        YTMACEWatchFillPlaylists(items, ^{ dispatch_group_leave(group); });
    });
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        if (home.count != 0) YTMACEWatchHomeItems = home;
        if (library.count != 0) YTMACEWatchLibraryItems = library;
        YTMACEWatchLoadedAt = CACurrentMediaTime();
        if (done != nil) done();
    });
}

static void YTMACEWatchLoadIfOld(dispatch_block_t done) {
    if (YTMACEWatchLoadedAt == 0.0) return YTMACEWatchLoad(done);
    if (CACurrentMediaTime() - YTMACEWatchLoadedAt > 300.0) YTMACEWatchLoad(nil);
    if (done != nil) done();
}

// Folders with nothing in them are left out; the watch fails on those.
static void YTMACEWatchRoot(YTMACEWatchItems done) {
    YTMACEWatchLoadIfOld(^{
        NSMutableArray *root = [NSMutableArray array];
        for (NSArray *folder in @[
            @[YTMACEWatchRootDownloads, @"Downloads", @"arrow.down.circle.fill", YTMACEWatchDownloads()],
            @[YTMACEWatchRootLibrary, @"Library", @"bookmark.fill", YTMACEWatchLibraryItems ?: @[]],
            @[YTMACEWatchRootHome, @"Home", @"house.fill", YTMACEWatchHomeItems ?: @[]]]) {
            if ([folder[3] count] == 0) continue;
            id item = YTMACEWatchItem(1, folder[0], YTMACELocalized(folder[1]), @"",
                                      [YTMACEWatchIconPrefix stringByAppendingString:folder[2]], NO, YES);
            YTMACEWatchSetChildren(item, folder[3]);
            [root addObject:item];
        }
        done(root);
    });
}

static void YTMACEWatchChildren(id identifier, YTMACEWatchItems done) {
    NSString *raw = YTMACEWatchRawID(identifier);
    if ([raw isEqualToString:YTMACEWatchRootDownloads]) return done(YTMACEWatchDownloads());
    if ([raw isEqualToString:YTMACEWatchRootHome]) return YTMACEWatchBrowse(@"FEmusic_home", done);
    if ([raw isEqualToString:YTMACEWatchRootLibrary]) return YTMACEWatchBrowse(@"FEmusic_library_landing", done);
    if ([raw hasPrefix:YTMACEWatchGroupPrefix]) return done(YTMACEWatchFileItems(YTMACEWatchFiles(raw)));
    YTMACEWatchBrowse([@"VL" stringByAppendingString:raw], done);
}

#pragma mark - Playing downloads

static __weak id YTMACEWatchHost, YTMACEWatchRouter;

static NSData *YTMACEWatchJPEG(UIImage *picture, CGFloat side) {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = 1.0;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:format]
        JPEGDataWithCompressionQuality:0.6 actions:^(__unused UIGraphicsImageRendererContext *context) {
        CGFloat scale = MAX(side / picture.size.width, side / picture.size.height);
        CGSize fill = CGSizeMake(picture.size.width * scale, picture.size.height * scale);
        [picture drawInRect:CGRectMake((side - fill.width) * 0.5, (side - fill.height) * 0.5, fill.width, fill.height)];
    }];
}

// Pictures already sent for the lists, so a picked song's cover is ready.
static NSCache<NSString *, UIImage *> *YTMACEWatchPictures(void) {
    static NSCache *pictures;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        pictures = [NSCache new];
        pictures.countLimit = 60;
    });
    return pictures;
}

// The cover of the download playing now, made once per song.
static NSData *YTMACEWatchCover(NSURL *URL) {
    static NSURL *last;
    static NSData *cover;
    if (![last isEqual:URL]) {
        last = URL;
        UIImage *picture = YTMACEMediaArtworkImage(URL);
        cover = picture.size.width >= 1.0 ? YTMACEWatchJPEG(picture, 200.0) : nil;
    }
    return cover;
}

static BOOL YTMACEWatchDownloadActive(void) {
    return YTMACEDownloadPlaybackSession.existingSession.hasControls;
}

static void YTMACEWatchSendPlayerInfo(void);

static id YTMACEWatchPlayerInfo(void) {
    YTMACEDownloadPlaybackSession *session = YTMACEDownloadPlaybackSession.existingSession;
    NSURL *URL = session.currentURL;
    if (URL == nil) return nil;
    id info = YTMACEWatchMessage(@"PlayerInfo");
    double time = CMTimeGetSeconds(session.player.currentTime);
    double length = CMTimeGetSeconds(session.player.currentItem.duration);
    YTMACEWatchSet(info, @"status", @(session.player.rate != 0.0f ? 1 : 2));
    YTMACEWatchSet(info, @"mediaTimeSeconds", @((int64_t)(isfinite(time) ? time : 0.0)));
    YTMACEWatchSet(info, @"mediaDurationSeconds", @((int64_t)(isfinite(length) ? length : 0.0)));
    YTMACEWatchSet(info, @"track", YTMACEWatchFileTitle(URL));
    // An empty artist leaves the last song's on the watch.
    NSDictionary *details = YTMACECachedMediaInfo(URL);
    NSString *artist = details[@"channel"];
    YTMACEWatchSet(info, @"artist", artist.length != 0 ? artist : @" ");
    if (details == nil) YTMACELoadMediaInfo(URL, ^(NSDictionary *loaded) {
        if ([loaded[@"channel"] length] != 0) YTMACEWatchSendPlayerInfo();
    });
    YTMACEWatchSet(info, @"queueCount", @((int32_t)session.playlist.count));
    YTMACEWatchSet(info, @"queueIndex", @((int32_t)MAX((NSInteger)0, session.currentIndex)));
    NSString *raw = [YTMACEWatchFilePrefix stringByAppendingString:
        [YTMACEDownloadPlaylistStore.sharedStore keyForURL:URL]];
    YTMACEWatchSet(info, @"artworkIdentifier", raw);
    YTMACEWatchSet(info, @"artwork", YTMACEWatchCover(URL));
    YTMACEWatchSet(info, @"mediaItemIdentifier", YTMACEWatchIdentifier(1, raw));
    YTMACEWatchSet(info, @"likeStatus", @1);
    return info;
}

static void YTMACEWatchSend(id info) {
    id host = YTMACEWatchHost;
    SEL send = NSSelectorFromString(@"sendPlayerInfoToWatch:includeArtwork:");
    YTMACEDebugLog(@"watch", @"now playing sent track=%@ status=%@", [info valueForKey:@"track"], [info valueForKey:@"status"]);
    if (info != nil && [host respondsToSelector:send]) ((void (*)(id, SEL, id, BOOL))objc_msgSend)(host, send, info, YES);
}

static void YTMACEWatchSendPlayerInfo(void) {
    if (YTMACEWatchDownloadActive()) YTMACEWatchSend(YTMACEWatchPlayerInfo());
}

static IMP OriginalWatchPlayerInfo;

static void YTMACEWatchAskApp(void (^done)(id info)) {
    id router = YTMACEWatchRouter;
    if (router == nil) return done(nil);
    id request = YTMACEWatchMessage(@"MusicSDKRequest");
    YTMACEWatchSet(request, @"getPlayerInfoClientRequest", YTMACEWatchMessage(@"GetPlayerInfoRequest"));
    ((void (*)(id, SEL, id, id))OriginalWatchPlayerInfo)(router, @selector(processGetPlayerInfoRequest:completion:), request, ^(id response) {
        id info = [[response valueForKey:@"getPlayerInfoResponse"] valueForKey:@"playerInfo"];
        dispatch_async(dispatch_get_main_queue(), ^{ done(info); });
    });
}

static NSString *YTMACEWatchTrack(id info) {
    NSString *track = [info valueForKey:@"track"], *artist = [info valueForKey:@"artist"];
    return track.length != 0 ? [NSString stringWithFormat:@"%@|%@", track, artist] : nil;
}

static NSUInteger YTMACEWatchTurn;

// The app keeps reporting the song before for a moment after a new one is
// asked for. This waits for the new one; nil when there's none after a while.
static void YTMACEWatchWaitForSong(NSString *before, NSUInteger turn, CFTimeInterval until, void (^done)(id info)) {
    YTMACEWatchAskApp(^(id info) {
        if (turn != YTMACEWatchTurn) return done(nil);
        NSString *track = YTMACEWatchTrack(info);
        if (track != nil && ![track isEqualToString:before]) return done(info);
        if (CACurrentMediaTime() > until) return done(nil);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            YTMACEWatchWaitForSong(before, turn, until, done);
        });
    });
}

// What the watch can already show for a song it picked from our lists.
static id YTMACEWatchPickedInfo(NSString *raw) {
    id item = YTMACEWatchCache()[raw];
    if (item == nil || [[[item valueForKey:@"mediaItemIdentifier"] valueForKey:@"type"] integerValue] != 3) return nil;
    id info = YTMACEWatchMessage(@"PlayerInfo");
    NSString *artist = [[item valueForKey:@"subtitle"] componentsSeparatedByString:@" \u2022 "].firstObject;
    YTMACEWatchSet(info, @"status", @1);
    YTMACEWatchSet(info, @"track", [item valueForKey:@"title"]);
    YTMACEWatchSet(info, @"artist", artist.length != 0 ? artist : @" ");
    YTMACEWatchSet(info, @"mediaItemIdentifier", [item valueForKey:@"mediaItemIdentifier"]);
    YTMACEWatchSet(info, @"artworkIdentifier", [item valueForKey:@"imageIdentifier"]);
    YTMACEWatchSet(info, @"likeStatus", @4);
    return info;
}

// The picked song's cover goes with the answer, or the last song's would stay.
static void YTMACEWatchAddCover(id info, void (^done)(void)) {
    NSURL *URL = [NSURL URLWithString:[info valueForKey:@"artworkIdentifier"] ?: @""];
    if (![URL.scheme isEqualToString:@"https"]) return done();
    UIImage *ready = [YTMACEWatchPictures() objectForKey:URL.absoluteString];
    if (ready.size.width >= 1.0) {
        YTMACEWatchSet(info, @"artwork", YTMACEWatchJPEG(ready, 200.0));
        return done();
    }
    __block BOOL finished = NO;
    void (^finish)(NSData *) = ^(NSData *cover) {
        if (finished) return;
        finished = YES;
        YTMACEWatchSet(info, @"artwork", cover);
        done();
    };
    [[NSURLSession.sharedSession dataTaskWithURL:URL completionHandler:^(NSData *data, __unused NSURLResponse *response, __unused NSError *error) {
        UIImage *picture = data != nil ? [UIImage imageWithData:data] : nil;
        NSData *cover = picture.size.width >= 1.0 ? YTMACEWatchJPEG(picture, 200.0) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{ finish(cover); });
    }] resume];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ finish(nil); });
}

static void YTMACEWatchReplyState(id request, id info, YTMACEWatchReply reply) {
    id state = YTMACEWatchMessage(@"SetPlaybackStateResponse");
    YTMACEWatchSet(state, @"request", request);
    YTMACEWatchSet(state, @"playerInfo", info);
    id response = YTMACEWatchMessage(@"MusicSDKResponse");
    YTMACEWatchSet(response, @"setPlaybackStateResponse", state);
    YTMACEDebugLog(@"watch", @"playback answered track=%@", [info valueForKey:@"track"]);
    if (reply != nil) reply(response);
}

// Starts another song in the app and answers with that one, never the last.
static void YTMACEWatchChangeSong(id request, NSString *raw, dispatch_block_t start, YTMACEWatchReply reply) {
    const NSUInteger turn = ++YTMACEWatchTurn;
    YTMACEWatchAskApp(^(id before) {
        NSString *last = YTMACEWatchTrack(before);
        start();
        id picked = YTMACEWatchPickedInfo(raw);
        if (picked != nil) YTMACEWatchAddCover(picked, ^{ YTMACEWatchReplyState(request, picked, reply); });
        YTMACEWatchWaitForSong(last, turn, CACurrentMediaTime() + (picked != nil ? 8.0 : 4.0), ^(id info) {
            if (picked == nil) YTMACEWatchReplyState(request, info ?: before, reply);
            else if (info != nil) YTMACEWatchSend(info);
        });
    });
}

static void YTMACEWatchPlayFile(NSString *raw) {
    YTMACEDownloadPlaylistStore *store = YTMACEDownloadPlaylistStore.sharedStore;
    NSURL *URL = [store libraryFilesByKey][[raw substringFromIndex:YTMACEWatchFilePrefix.length]];
    if (URL == nil) return;
    NSArray<NSURL *> *files = YTMACEWatchFiles(YTMACEWatchRootDownloads);
    NSUInteger index = [files indexOfObjectPassingTest:^BOOL(NSURL *file, __unused NSUInteger i, __unused BOOL *stop) {
        return [file.lastPathComponent isEqualToString:URL.lastPathComponent];
    }];
    if (index == NSNotFound) { files = @[URL]; index = 0; }
    YTMACEDebugLog(@"watch", @"play file %@", URL.lastPathComponent);
    [YTMACEDownloadPlaybackSession.sharedSession loadURL:files[index] playlist:files index:(NSInteger)index];
}

#pragma mark - Hooks

#define YTMACE_WATCH_HOOK(Name) \
    static IMP Original##Name; \
    static void Call##Name(id self, SEL _cmd, id request, YTMACEWatchReply reply) { \
        ((void (*)(id, SEL, id, id))Original##Name)(self, _cmd, request, reply); }

YTMACE_WATCH_HOOK(WatchMediaItems)
YTMACE_WATCH_HOOK(WatchChildren)
YTMACE_WATCH_HOOK(WatchRecommended)
YTMACE_WATCH_HOOK(WatchImages)
YTMACE_WATCH_HOOK(WatchPlayback)
static void CallWatchPlayerInfo(id self, SEL _cmd, id request, YTMACEWatchReply reply) {
    ((void (*)(id, SEL, id, id))OriginalWatchPlayerInfo)(self, _cmd, request, reply);
}

static void YTMACEWatchMediaItemsHook(id self, SEL _cmd, id request, YTMACEWatchReply reply) {
    if (!YTMACEWatchOn()) return CallWatchMediaItems(self, _cmd, request, reply);
    id inner = YTMACEWatchInner(request, @"getMediaItemsRequest");
    NSArray *wanted = [inner valueForKey:@"mediaItemIdentifiersArray"];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (wanted.count == 0) {
            YTMACEWatchRoot(^(NSArray *items) { YTMACEWatchReplyItems(@"mediaItemsRequest", inner, items, reply); });
            return;
        }
        NSMutableArray *items = [NSMutableArray array];
        for (id identifier in wanted) {
            id item = YTMACEWatchCache()[YTMACEWatchRawID(identifier)];
            if (item != nil) [items addObject:item];
        }
        YTMACEWatchReplyItems(@"mediaItemsRequest", inner, items, reply);
    });
}

static void YTMACEWatchChildrenHook(id self, SEL _cmd, id request, YTMACEWatchReply reply) {
    if (!YTMACEWatchOn()) return CallWatchChildren(self, _cmd, request, reply);
    id inner = YTMACEWatchInner(request, @"getChildMediaItemsRequest");
    id parent = [inner valueForKey:@"parentMediaItemIdentifier"];
    YTMACEDebugLog(@"watch", @"children of %@", YTMACEWatchRawID(parent));
    dispatch_async(dispatch_get_main_queue(), ^{
        YTMACEWatchChildren(parent, ^(NSArray *items) { YTMACEWatchReplyItems(@"childMediaItemsRequest", inner, items, reply); });
    });
}

static void YTMACEWatchRecommendedHook(id self, SEL _cmd, id request, YTMACEWatchReply reply) {
    if (!YTMACEWatchOn()) return CallWatchRecommended(self, _cmd, request, reply);
    id inner = YTMACEWatchInner(request, @"getRecommendedMediaItemsRequest");
    dispatch_async(dispatch_get_main_queue(), ^{ YTMACEWatchLoadIfOld(^{
        NSArray *items = YTMACEWatchHomeItems ?: @[];
        NSArray *some = items.count > 10 ? [items subarrayWithRange:NSMakeRange(0, 10)] : items;
        YTMACEWatchReplyItems(@"recommendedMediaItemsRequest", inner, some, reply);
    }); });
}

static UIImage *YTMACEWatchIcon(NSString *symbol) {
    UIImage *image = [[UIImage systemImageNamed:symbol withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:90.0 weight:UIImageSymbolWeightMedium]]
        imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(200.0, 200.0)] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIColor colorWithWhite:0.2 alpha:1.0] setFill];
        [context fillRect:CGRectMake(0.0, 0.0, 200.0, 200.0)];
        [image drawAtPoint:CGPointMake((200.0 - image.size.width) * 0.5, (200.0 - image.size.height) * 0.5)];
    }];
}

static void YTMACEWatchImagesHook(id self, SEL _cmd, id request, YTMACEWatchReply reply) {
    if (!YTMACEWatchOn()) return CallWatchImages(self, _cmd, request, reply);
    id inner = YTMACEWatchInner(request, @"getImagesRequest");
    NSArray *names = [inner valueForKey:@"imageIdentifierArray"];
    id size = [inner valueForKey:@"preferredSize"];
    CGFloat side = MIN(200.0, MAX(60.0, [[size valueForKey:@"width"] doubleValue]));
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray *images = [NSMutableArray array];
        for (NSString *name in names) {
            UIImage *picture = nil;
            if ([name hasPrefix:YTMACEWatchFilePrefix]) {
                NSURL *URL = [YTMACEDownloadPlaylistStore.sharedStore libraryFilesByKey][[name substringFromIndex:YTMACEWatchFilePrefix.length]];
                picture = URL != nil ? YTMACEMediaArtworkImage(URL) : nil;
            } else if ([name hasPrefix:YTMACEWatchIconPrefix]) {
                picture = YTMACEWatchIcon([name substringFromIndex:YTMACEWatchIconPrefix.length]);
            } else if ([name hasPrefix:@"https://"]) {
                picture = [YTMACEWatchPictures() objectForKey:name];
                if (picture == nil) {
                    NSData *data = [NSData dataWithContentsOfURL:[NSURL URLWithString:name]];
                    picture = data != nil ? [UIImage imageWithData:data] : nil;
                    if (picture != nil) [YTMACEWatchPictures() setObject:picture forKey:name];
                }
            }
            if (picture == nil || picture.size.width < 1.0 || picture.size.height < 1.0) continue;
            NSData *small = YTMACEWatchJPEG(picture, side);
            id image = YTMACEWatchMessage(@"Image");
            YTMACEWatchSet(image, @"imageIdentifier", name);
            YTMACEWatchSet(image, @"imageData", small);
            YTMACEWatchSet(image, @"size", size);
            YTMACEWatchSet(image, @"encoding", @1);
            [images addObject:image];
        }
        if (images.count == 0) YTMACEDebugLog(@"watch", @"no images for %@", names);
        id list = YTMACEWatchMessage(@"GetImagesResponse");
        YTMACEWatchSet(list, @"request", inner);
        YTMACEWatchSet(list, @"imagesArray", images);
        id response = YTMACEWatchMessage(@"MusicSDKResponse");
        YTMACEWatchSet(response, @"getImagesResponse", list);
        YTMACEDebugLog(@"watch", @"images asked=%lu sent=%lu", (unsigned long)names.count, (unsigned long)images.count);
        dispatch_async(dispatch_get_main_queue(), ^{ if (reply != nil) reply(response); });
    });
}

static void YTMACEWatchPlaybackHook(id self, SEL _cmd, id request, YTMACEWatchReply reply) {
    id inner = YTMACEWatchInner(request, @"setPlaybackStateClientRequest");
    NSInteger command = [[inner valueForKey:@"command"] integerValue];
    id metadata = [inner valueForKey:@"metadata"];
    NSString *raw = YTMACEWatchRawID([metadata valueForKey:@"mediaItemIdentifier"]);
    YTMACEDebugLog(@"watch", @"playback command=%ld item=%@ download=%d", (long)command, raw, YTMACEWatchDownloadActive());
    BOOL file = [raw hasPrefix:YTMACEWatchFilePrefix];
    if ([raw hasPrefix:YTMACEWatchPlayPrefix])
        YTMACEWatchSet(metadata, @"mediaItemIdentifier", YTMACEWatchIdentifier(2, [raw substringFromIndex:YTMACEWatchPlayPrefix.length]));
    if (!YTMACEWatchOn()) return CallWatchPlayback(self, _cmd, request, reply);
    YTMACEWatchRouter = self;
    if (!file && (raw.length != 0 || !YTMACEWatchDownloadActive())) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (raw.length != 0) [YTMACEDownloadPlaybackSession.existingSession handOverControls];
            // Play with a song, next and previous change what's playing.
            if (raw.length == 0 && command != 4 && command != 5) return CallWatchPlayback(self, _cmd, request, reply);
            YTMACEWatchChangeSong(inner, raw, ^{ CallWatchPlayback(self, _cmd, request, ^(__unused id response) {}); }, reply);
        });
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        YTMACEDownloadPlaybackSession *session = YTMACEDownloadPlaybackSession.sharedSession;
        if (file) YTMACEWatchPlayFile(raw);
        else if (command == 1) [session play];
        else if (command == 2 || command == 3) [session pause];
        else if (command == 4) [session playNext];
        else if (command == 5) [session playPrevious];
        else if (command == 6) [session seekToTime:[[metadata valueForKey:@"scrubToMediaTime"] doubleValue]];
        else if (command == 7 || command == 8) [session seekBy:command == 7 ? -10.0 : 10.0];
        YTMACEWatchReplyState(inner, YTMACEWatchPlayerInfo(), reply);
    });
}

static void YTMACEWatchPlayerInfoHook(id self, SEL _cmd, id request, YTMACEWatchReply reply) {
    if (!YTMACEWatchOn() || !YTMACEWatchDownloadActive()) return CallWatchPlayerInfo(self, _cmd, request, reply);
    dispatch_async(dispatch_get_main_queue(), ^{
        id state = YTMACEWatchMessage(@"GetPlayerInfoResponse");
        YTMACEWatchSet(state, @"request", YTMACEWatchInner(request, @"getPlayerInfoClientRequest"));
        YTMACEWatchSet(state, @"playerInfo", YTMACEWatchPlayerInfo());
        id response = YTMACEWatchMessage(@"MusicSDKResponse");
        YTMACEWatchSet(response, @"getPlayerInfoResponse", state);
        if (reply != nil) reply(response);
    });
}

static IMP OriginalWatchConfig;
static id YTMACEWatchConfig(id self, SEL _cmd) {
    YTMACEWatchHost = self;
    id config = ((id (*)(id, SEL))OriginalWatchConfig)(self, _cmd);
    if (YTMACEWatchOn()) YTMACEWatchSet(config, @"isCurrentUserPremium", @YES);
    YTMACEDebugLog(@"watch", @"config sent on=%d", YTMACEWatchOn());
    return config;
}

static IMP OriginalWatchEntitled;
static BOOL YTMACEWatchEntitled(id self, SEL _cmd) {
    return YTMACEWatchOn() || ((BOOL (*)(id, SEL))OriginalWatchEntitled)(self, _cmd);
}

static IMP OriginalWatchEntitledUpdate;
static void YTMACEWatchEntitledUpdate(id self, SEL _cmd, id metadata) {
    ((void (*)(id, SEL, id))OriginalWatchEntitledUpdate)(self, _cmd, metadata);
    Ivar ivar = class_getInstanceVariable(object_getClass(self), "_hasProperEntitlements");
    if (YTMACEWatchOn() && ivar != NULL) *(BOOL *)((char *)(__bridge void *)self + ivar_getOffset(ivar)) = YES;
}

static IMP OriginalWatchRequest;
static void YTMACEWatchRequestHook(id self, SEL _cmd, id request, id reply) {
    YTMACEDebugLog(@"watch", @"request %@", [[request description] stringByReplacingOccurrencesOfString:@"\n" withString:@" "]);
    ((void (*)(id, SEL, id, id))OriginalWatchRequest)(self, _cmd, request, reply);
}

void YTMACEInstallMusicWatchHooks(void) {
    NSString *router = @"YTMXSDKRouter";
    YTMACEInstallInstanceHook(router, @"processClientRequest:completion:", (IMP)YTMACEWatchRequestHook, &OriginalWatchRequest);
    YTMACEInstallInstanceHook(@"YTMWatchAppHostImpl", @"constructCurrentWatchAppConfig", (IMP)YTMACEWatchConfig, &OriginalWatchConfig);
    YTMACEInstallInstanceHook(router, @"hasProperEntitlements", (IMP)YTMACEWatchEntitled, &OriginalWatchEntitled);
    YTMACEInstallInstanceHook(router, @"updateHasProperEntitlementsWithMetadata:", (IMP)YTMACEWatchEntitledUpdate, &OriginalWatchEntitledUpdate);
    BOOL lists = YTMACEInstallInstanceHook(router, @"processGetMediaItemsRequest:completion:", (IMP)YTMACEWatchMediaItemsHook, &OriginalWatchMediaItems) &&
        YTMACEInstallInstanceHook(router, @"processGetChildMediaItemsRequest:completion:", (IMP)YTMACEWatchChildrenHook, &OriginalWatchChildren) &&
        YTMACEInstallInstanceHook(router, @"processGetRecommendedMediaItemsRequest:completion:", (IMP)YTMACEWatchRecommendedHook, &OriginalWatchRecommended) &&
        YTMACEInstallInstanceHook(router, @"processGetImagesRequest:completion:", (IMP)YTMACEWatchImagesHook, &OriginalWatchImages);
    BOOL play = YTMACEInstallInstanceHook(router, @"processSetPlaybackStateClientRequest:completion:", (IMP)YTMACEWatchPlaybackHook, &OriginalWatchPlayback) &&
        YTMACEInstallInstanceHook(router, @"processGetPlayerInfoRequest:completion:", (IMP)YTMACEWatchPlayerInfoHook, &OriginalWatchPlayerInfo);
    [NSNotificationCenter.defaultCenter addObserverForName:YTMACEDownloadPlaybackDidChangeNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) { if (YTMACEWatchOn()) YTMACEWatchSendPlayerInfo(); }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (YTMACEWatchOn()) YTMACEWatchLoadIfOld(nil);
    });
    YTMACEDebugLog(@"watch", @"hooks lists=%d play=%d", lists, play);
}
