#import "../../YTMACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadLog.h"

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#include <string>
#include <vector>
#include <string.h>
#include <algorithm>

// The row under the song (Like, Lyrics, Comments, Save, Share, Download,
// Radio, Ask Music). Music sends it in the watch response as a list of
// buttons; hiding and reordering edits that list before Music reads it.

namespace {
struct PBField {
    uint64_t number;
    int type;
    uint64_t value;
    std::string bytes;
};

bool ReadVarint(const std::string &data, size_t &index, uint64_t &out) {
    out = 0;
    for (int shift = 0; shift < 64 && index < data.size(); shift += 7) {
        const uint8_t byte = (uint8_t)data[index++];
        out |= (uint64_t)(byte & 0x7f) << shift;
        if ((byte & 0x80) == 0) return true;
    }
    return false;
}

void WriteVarint(std::string &out, uint64_t value) {
    while (value >= 0x80) {
        out.push_back((char)((value & 0x7f) | 0x80));
        value >>= 7;
    }
    out.push_back((char)value);
}

bool PBParse(const std::string &data, std::vector<PBField> &fields) {
    size_t index = 0;
    while (index < data.size()) {
        uint64_t key;
        if (!ReadVarint(data, index, key)) return false;
        PBField field{key >> 3, (int)(key & 7), 0, std::string()};
        if (field.number == 0) return false;
        if (field.type == 0) {
            if (!ReadVarint(data, index, field.value)) return false;
        } else if (field.type == 2) {
            uint64_t length;
            if (!ReadVarint(data, index, length) || length > data.size() - index) return false;
            field.bytes = data.substr(index, (size_t)length);
            index += (size_t)length;
        } else if (field.type == 1 || field.type == 5) {
            const size_t size = field.type == 1 ? 8 : 4;
            if (size > data.size() - index) return false;
            field.bytes = data.substr(index, size);
            index += size;
        } else {
            return false;
        }
        fields.push_back(field);
    }
    return true;
}

std::string PBSerialize(const std::vector<PBField> &fields) {
    std::string out;
    for (const PBField &field : fields) {
        WriteVarint(out, (field.number << 3) | (uint64_t)field.type);
        if (field.type == 0) {
            WriteVarint(out, field.value);
        } else if (field.type == 2) {
            WriteVarint(out, field.bytes.size());
            out += field.bytes;
        } else {
            out += field.bytes;
        }
    }
    return out;
}
}  // namespace

static const uint64_t YTMACEMusicBarButtonsField = 389155117;  // holds the repeated buttons (field 4)
static const uint64_t YTMACEMusicAskField = 72;                 // "Ask Music", beside the bar
static const char YTMACEMusicBarGuide[] = "youtube_outline_experimental/";

static bool YTMACEHas(const std::string &data, const char *needle) {
    return memmem(data.data(), data.size(), needle, strlen(needle)) != NULL;
}

static bool YTMACEHasDislikeIcon(const std::string &data) {
    return YTMACEHas(data, "/thumb_down") || YTMACEHas(data, "yt_outline_thumb_down_");
}

static NSString *YTMACEMusicButtonName(const std::string &button) {
    // 9.x icons are "youtube_outline_experimental/<name>_", 8.x are "yt_outline_<name>_".
    if (YTMACEHas(button, "/thumb_up_") || YTMACEHas(button, "yt_outline_thumb_up_")) return @"Like";
    if (YTMACEHas(button, "/quote_")) return @"Lyrics";
    if (YTMACEHas(button, "/text_bubble_") || YTMACEHas(button, "yt_outline_message_bubble_")) return @"Comments";
    if (YTMACEHas(button, "/playlist_add_") || YTMACEHas(button, "yt_outline_list_add_")) return @"Save";
    if (YTMACEHas(button, "/share_") || YTMACEHas(button, "yt_outline_share_")) return @"Share";
    if (YTMACEHas(button, "/mix_") || YTMACEHas(button, "yt_outline_youtube_mix_")) return @"Radio";
    if (YTMACEHas(button, "Download")) return @"Download";
    return nil;
}

static bool YTMACEHidden(NSString *name) {
    return name != nil &&
        YTMACEFeatureEnabled([NSString stringWithFormat:@"YTMACE.Preference.ActionBar.%@Hidden", name]);
}

// Return YouTube Dislike: the dislike button has the like button's layout
// (icon in field 2, text in field 3) but no text, so the count goes in field 3
// and Music draws it.
void YTMACEMusicDislikeSetState(NSSet<NSString *> *labels, NSString *countText);
static NSMutableDictionary<NSString *, NSNumber *> *YTMACEMusicDislikes;
static NSMutableDictionary<NSString *, dispatch_group_t> *YTMACEMusicDislikePending;

static BOOL YTMACEMusicDislikeEnabled(void) {
    return YTMACEFeatureEnabled(@"YTMACE.Preference.ActionBar.ReturnDislike");
}

void YTMACEMusicDislikePrefetch(NSString *videoID) {
    if (videoID.length != 11 || !YTMACEMusicDislikeEnabled()) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        YTMACEMusicDislikes = [NSMutableDictionary dictionary];
        YTMACEMusicDislikePending = [NSMutableDictionary dictionary];
    });
    dispatch_group_t group;
    @synchronized (YTMACEMusicDislikes) {
        if (YTMACEMusicDislikes[videoID] != nil || YTMACEMusicDislikePending[videoID] != nil) return;
        group = dispatch_group_create();
        dispatch_group_enter(group);
        YTMACEMusicDislikePending[videoID] = group;
        if (YTMACEMusicDislikes.count > 300) [YTMACEMusicDislikes removeAllObjects];
    }
    NSURL *url = [NSURL URLWithString:[@"https://returnyoutubedislikeapi.com/votes?videoId=" stringByAppendingString:videoID]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 6.0;
    [[NSURLSession.sharedSession dataTaskWithRequest:request
                                   completionHandler:^(NSData *data, __unused NSURLResponse *response, __unused NSError *error) {
        NSDictionary *json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        id dislikes = [json isKindOfClass:NSDictionary.class] ? json[@"dislikes"] : nil;
        @synchronized (YTMACEMusicDislikes) {
            if ([dislikes respondsToSelector:@selector(longLongValue)]) YTMACEMusicDislikes[videoID] = @([dislikes longLongValue]);
            [YTMACEMusicDislikePending removeObjectForKey:videoID];
        }
        dispatch_group_leave(group);
    }] resume];
}

static NSNumber *YTMACEMusicDislikeCount(NSString *videoID) {
    YTMACEMusicDislikePrefetch(videoID);
    dispatch_group_t group;
    @synchronized (YTMACEMusicDislikes) {
        NSNumber *cached = YTMACEMusicDislikes[videoID];
        if (cached != nil) return cached;
        group = YTMACEMusicDislikePending[videoID];
    }
    if (group == nil || NSThread.isMainThread) return nil;
    dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)));
    @synchronized (YTMACEMusicDislikes) { return YTMACEMusicDislikes[videoID]; }
}

// Same rounding as YouTube's counts: 1,565 -> 1.5K, 12,345 -> 12K.
static NSString *YTMACEMusicCountText(long long count) {
    if (count < 1000) return [NSString stringWithFormat:@"%lld", count];
    NSArray *units = @[@"K", @"M", @"B"];
    double value = (double)count;
    NSUInteger unit = 0;
    value /= 1000.0;
    while (value >= 1000.0 && unit + 1 < units.count) { value /= 1000.0; unit++; }
    double rounded = value < 10.0 ? floor(value * 10.0) / 10.0 : floor(value);
    NSString *number = rounded == floor(rounded) ? [NSString stringWithFormat:@"%.0f", rounded]
                                                 : [NSString stringWithFormat:@"%.1f", rounded];
    return [number stringByAppendingString:units[unit]];
}

static std::string YTMACEMusicVideoIDIn(const std::string &data) {
    // A field 1 string of 11 characters: the video id.
    for (size_t i = 0; i + 13 <= data.size(); i++) {
        if (data[i] != '\x0a' || data[i + 1] != '\x0b') continue;
        bool ok = true;
        for (size_t j = i + 2; j < i + 13 && ok; j++) {
            const char c = data[j];
            ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '_';
        }
        if (ok) return data.substr(i + 2, 11);
    }
    return std::string();
}

// The dislike button's accessibility labels (both states), in the app's
// language, so the view can be found without an id.
static NSMutableSet<NSString *> *YTMACEMusicDislikeLabels;
static NSString *YTMACEMusicDislikeVideo;
static NSNumber *YTMACEMusicDislikeValue;

static void YTMACECollectDislikeLabels(const std::string &message, int depth) {
    if (depth > 20 || !YTMACEHasDislikeIcon(message)) return;
    std::vector<PBField> fields;
    if (!PBParse(message, fields)) return;
    bool isButton = false;
    for (PBField &field : fields) {
        if (field.number == 2 && field.type == 2 && field.bytes.size() < 80 && YTMACEHasDislikeIcon(field.bytes)) isButton = true;
    }
    if (isButton) {
        for (PBField &field : fields) {
            if (field.number != 5 || field.type != 2 || field.bytes.empty() || field.bytes.size() > 200) continue;
            NSString *label = [[NSString alloc] initWithBytes:field.bytes.data() length:field.bytes.size()
                                                     encoding:NSUTF8StringEncoding];
            if (label.length) {
                @synchronized (YTMACEMusicDislikeLabels) { [YTMACEMusicDislikeLabels addObject:label]; }
            }
        }
        return;
    }
    for (PBField &field : fields) {
        if (field.type == 2) YTMACECollectDislikeLabels(field.bytes, depth + 1);
    }
}

__attribute__((unused)) static bool YTMACEAddDislikeText(std::string &message, const std::string &text, int depth) {
    if (depth > 20 || !YTMACEHasDislikeIcon(message)) return false;
    std::vector<PBField> fields;
    if (!PBParse(message, fields)) return false;
    size_t iconIndex = SIZE_MAX;
    bool hasText = false;
    for (size_t i = 0; i < fields.size(); i++) {
        if (fields[i].number == 2 && fields[i].type == 2 && YTMACEHasDislikeIcon(fields[i].bytes)) iconIndex = i;
        if (fields[i].number == 3 && fields[i].type == 2) hasText = true;
    }
    if (iconIndex != SIZE_MAX && fields[iconIndex].bytes.size() < 80) {
        if (hasText) return false;
        fields.insert(fields.begin() + iconIndex + 1, PBField{3, 2, 0, text});
        message = PBSerialize(fields);
        return true;
    }
    bool changed = false;
    for (PBField &field : fields) {
        if (field.type == 2 && YTMACEAddDislikeText(field.bytes, text, depth + 1)) changed = true;
    }
    if (changed) message = PBSerialize(fields);
    return changed;
}

static void YTMACEApplyDislikes(PBField &likeButton) {
    if (!YTMACEMusicDislikeEnabled()) return;
    const std::string videoID = YTMACEMusicVideoIDIn(likeButton.bytes);
    if (videoID.empty()) return;
    NSNumber *count = YTMACEMusicDislikeCount([NSString stringWithUTF8String:videoID.c_str()]);
    if (count == nil) {
        YTMACEDebugLog(@"ryd", @"music no count yet for %s", videoID.c_str());
        return;
    }
    static dispatch_once_t once;
    dispatch_once(&once, ^{ YTMACEMusicDislikeLabels = [NSMutableSet set]; });
    YTMACECollectDislikeLabels(likeButton.bytes, 0);
    NSString *video = [NSString stringWithUTF8String:videoID.c_str()];
    NSSet *labels;
    @synchronized (YTMACEMusicDislikeLabels) { labels = [YTMACEMusicDislikeLabels copy]; }
    YTMACEMusicDislikeSetState(labels, YTMACEMusicCountText(count.longLongValue));
    dispatch_async(dispatch_get_main_queue(), ^{
        YTMACEMusicDislikeVideo = video;
        YTMACEMusicDislikeValue = count;
    });
    YTMACEDebugLog(@"ryd", @"music dislikes %s = %@ labels=%@", videoID.c_str(),
                   YTMACEMusicCountText(count.longLongValue), YTMACEMusicDislikeLabels);
}

// The Download button is field 1218 of its element; field 9 in it is what a tap
// sends. Some accounts get that empty, so tapping does nothing. They get the
// Premium command other free accounts have, which starts our download instead.
static bool YTMACEFillDownloadCommand(PBField &button) {
    std::vector<PBField> outer, element, download;
    if (!PBParse(button.bytes, outer)) return false;
    for (PBField &wrapper : outer) {
        if (wrapper.number != 10 || wrapper.type != 2) continue;
        element.clear();
        if (!PBParse(wrapper.bytes, element)) return false;
        for (PBField &body : element) {
            if (body.number != 1218 || body.type != 2) continue;
            download.clear();
            if (!PBParse(body.bytes, download)) return false;
            size_t at = download.size();
            for (size_t i = 0; i < download.size(); i++) {
                if (download[i].number == 9 && download[i].type == 2) {
                    if (download[i].bytes.size() > 16) return false;
                    download.erase(download.begin() + i);
                    at = i;
                    break;
                }
                if (download[i].number > 9) { at = i; break; }
            }
            std::string command = PBSerialize({PBField{2, 2, 0, "PApremium_upsell"}, PBField{3, 2, 0, "igkCCA4%3D"}});
            for (uint64_t number : {2, 1, 443434441, 169495254, 1, 170382688, 204158123, 169495254})
                command = PBSerialize({PBField{number, 2, 0, command}});
            download.insert(download.begin() + at, PBField{9, 2, 0, command});
            body.bytes = PBSerialize(download);
            wrapper.bytes = PBSerialize(element);
            button.bytes = PBSerialize(outer);
            return true;
        }
    }
    return false;
}

static bool YTMACERewriteButtons(std::string &holder, NSArray *order, NSMutableArray *seen) {
    std::vector<PBField> fields;
    if (!PBParse(holder, fields)) return false;
    std::vector<PBField> buttons, rest;
    std::vector<NSString *> names;
    size_t firstButton = SIZE_MAX;
    for (size_t i = 0; i < fields.size(); i++) {
        if (fields[i].number == 4 && fields[i].type == 2) {
            if (firstButton == SIZE_MAX) firstButton = rest.size();
            buttons.push_back(fields[i]);
        } else {
            rest.push_back(fields[i]);
        }
    }
    if (buttons.size() < 2) return false;
    std::vector<std::pair<NSInteger, PBField>> kept;
    for (size_t i = 0; i < buttons.size(); i++) {
        NSString *name = YTMACEMusicButtonName(buttons[i].bytes);
        [seen addObject:name ?: @"?"];
        if ([name isEqualToString:@"Download"] && YTMACEDebugLogsEnabled()) {
            // Readable parts of the button, to see which command it carries.
            std::string text;
            for (char c : buttons[i].bytes) {
                if (c >= 32 && c < 127) text.push_back(c);
                else if (!text.empty() && text.back() != '|') text.push_back('|');
            }
            YTMACEDebugLog(@"actionbar", @"download button %s", text.substr(0, 1500).c_str());
        }
        if ([name isEqualToString:@"Download"] && YTMACEDownloadsEnabled() && YTMACEFillDownloadCommand(buttons[i])) {
            YTMACEDebugLog(@"actionbar", @"download button had no command, added one");
        }
        if ([name isEqualToString:@"Like"]) YTMACEApplyDislikes(buttons[i]);
        if (YTMACEHidden(name)) continue;
        NSUInteger index = name != nil ? [order indexOfObject:name] : NSNotFound;
        // Unknown buttons and ones missing from the order keep their place after the known ones.
        kept.push_back({index == NSNotFound ? (NSInteger)(1000 + i) : (NSInteger)index, buttons[i]});
    }
    std::stable_sort(kept.begin(), kept.end(), [](const auto &a, const auto &b) { return a.first < b.first; });
    std::vector<PBField> out(rest.begin(), rest.begin() + (firstButton == SIZE_MAX ? rest.size() : firstButton));
    for (auto &entry : kept) out.push_back(entry.second);
    out.insert(out.end(), rest.begin() + (firstButton == SIZE_MAX ? rest.size() : firstButton), rest.end());
    holder = PBSerialize(out);
    return true;
}

static bool YTMACERewriteMusicBar(std::string &message, int depth, NSArray *order, NSMutableArray *seen) {
    if (depth > 24 || (!YTMACEHas(message, YTMACEMusicBarGuide) && !YTMACEHas(message, "yt_outline_"))) return false;
    std::vector<PBField> fields;
    if (!PBParse(message, fields)) return false;
    bool changed = false, holdsBar = false;
    for (PBField &field : fields) {
        if (field.type != 2 || field.bytes.size() < 16) continue;
        if (field.number == YTMACEMusicBarButtonsField) {
            if (YTMACERewriteButtons(field.bytes, order, seen)) changed = true;
            continue;
        }
        if (YTMACERewriteMusicBar(field.bytes, depth + 1, order, seen)) {
            changed = true;
            if (YTMACEHas(field.bytes, "video_action_bar.eml")) holdsBar = true;
        }
    }
    // Ask Music sits beside the bar, in the message that also holds the bar.
    if (holdsBar && YTMACEHidden(@"Ask")) {
        std::vector<PBField> kept;
        for (PBField &field : fields) {
            if (field.number == YTMACEMusicAskField && field.type == 2 && YTMACEHas(field.bytes, "Ask")) continue;
            kept.push_back(field);
        }
        fields.swap(kept);
    }
    if (changed) message = PBSerialize(fields);
    return changed;
}

static NSData *YTMACEMusicBarResponse(NSData *data) {
    if (data.length == 0 || memmem(data.bytes, data.length, "video_action_bar.eml", 20) == NULL) return data;
    NSArray *order = YTMACEPreferenceObject(@"YTMACE.Preference.ActionBar.Order");
    if (![order isKindOfClass:NSArray.class]) order = @[];
    NSMutableArray *seen = [NSMutableArray array];
    std::string message((const char *)data.bytes, data.length);
    if (!YTMACERewriteMusicBar(message, 0, order, seen)) return data;
    YTMACEDebugLog(@"actionbar", @"music bar %@ order=%@", [seen componentsJoinedByString:@","],
                   [order componentsJoinedByString:@","]);
    return [NSData dataWithBytes:message.data() length:message.size()];
}

static IMP OriginalMusicWatchNextInit, OriginalMusicGetWatchInit;
static IMP OriginalMusicWatchNextMerge, OriginalMusicGetWatchMerge;
static id YTMACEMusicWatchNextInit(id self, SEL _cmd, NSData *data, id registry, NSError **error) {
    return ((id (*)(id, SEL, NSData *, id, NSError **))OriginalMusicWatchNextInit)(
        self, _cmd, YTMACEMusicBarResponse(data), registry, error);
}
// Songs opened from a link or the mini player come in a get_watch response
// (player + watch next together), and later updates are merged in.
static id YTMACEMusicGetWatchInit(id self, SEL _cmd, NSData *data, id registry, NSError **error) {
    return ((id (*)(id, SEL, NSData *, id, NSError **))OriginalMusicGetWatchInit)(
        self, _cmd, YTMACEMusicBarResponse(data), registry, error);
}
static void YTMACEMusicWatchNextMerge(id self, SEL _cmd, NSData *data, id registry) {
    ((void (*)(id, SEL, NSData *, id))OriginalMusicWatchNextMerge)(self, _cmd, YTMACEMusicBarResponse(data), registry);
}
static void YTMACEMusicGetWatchMerge(id self, SEL _cmd, NSData *data, id registry) {
    ((void (*)(id, SEL, NSData *, id))OriginalMusicGetWatchMerge)(self, _cmd, YTMACEMusicBarResponse(data), registry);
}


__attribute__((unused)) static UIView *YTMACEFindLabeled(UIView *root, NSSet<NSString *> *labels, int depth) {
    if (depth > 14) return nil;
    for (UIView *child in root.subviews) {
        if (child.accessibilityLabel != nil && [labels containsObject:child.accessibilityLabel]) return child;
        UIView *found = YTMACEFindLabeled(child, labels, depth + 1);
        if (found != nil) return found;
    }
    return nil;
}

// Dislike count after the thumbs-down. Music's element layout won't take a
// new child, so the count is a label in the pill, the pill is widened and the
// chips after it move over. Everything is worked out from the sizes Music
// gave, so running it on every layout pass never adds up.
static const void *YTMACEBaseFrameKey = &YTMACEBaseFrameKey;
static const void *YTMACESetFrameKey = &YTMACESetFrameKey;
static const NSInteger YTMACEDislikeLabelTag = 0x52594431;

// The frame Music last set, from before our change.
__attribute__((unused)) static CGRect YTMACEBaseFrame(UIView *view) {
    NSValue *base = objc_getAssociatedObject(view, YTMACEBaseFrameKey);
    NSValue *mine = objc_getAssociatedObject(view, YTMACESetFrameKey);
    if (base == nil || mine == nil || !CGRectEqualToRect(view.frame, mine.CGRectValue)) {
        objc_setAssociatedObject(view, YTMACEBaseFrameKey, [NSValue valueWithCGRect:view.frame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return view.frame;
    }
    return base.CGRectValue;
}

__attribute__((unused)) static void YTMACESetFrame(UIView *view, CGRect frame) {
    if (!CGRectEqualToRect(view.frame, frame)) view.frame = frame;
    objc_setAssociatedObject(view, YTMACESetFrameKey, [NSValue valueWithCGRect:frame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Keep the pill's rounded ends from stretching when it gets wider.
__attribute__((unused)) static void YTMACEStretchMiddle(UIView *view) {
    if (view.layer.contents != nil) view.layer.contentsCenter = CGRectMake(0.45, 0.0, 0.1, 1.0);
    for (CALayer *sub in view.layer.sublayers) {
        if (sub.contents != nil && CGRectGetWidth(sub.frame) >= CGRectGetWidth(view.bounds) - 2.0) {
            sub.contentsCenter = CGRectMake(0.45, 0.0, 0.1, 1.0);
        }
    }
}

__attribute__((unused)) static UIView *YTMACELikeTextView(UIView *dislike) {
    for (UIView *sibling in dislike.superview.subviews) {
        if (sibling == dislike) continue;
        NSMutableArray *queue = [NSMutableArray arrayWithObject:sibling];
        while (queue.count) {
            UIView *v = queue.firstObject;
            [queue removeObjectAtIndex:0];
            id node = [v respondsToSelector:NSSelectorFromString(@"keepalive_node")] ? [v valueForKey:@"keepalive_node"] : nil;
            if ([NSStringFromClass([node class]) containsString:@"TextNode"]) return v;
            [queue addObjectsFromArray:v.subviews];
        }
    }
    return nil;
}

static const NSInteger YTMACEDislikeExtensionTag = 0x52594432;

__attribute__((unused)) static void YTMACEApplyDislikeLabel(UIView *bar, UIView *dislike, NSString *text) {
    UIView *cell = nil, *pillBackground = nil;
    for (UIView *v = dislike.superview; v != nil && v != bar; v = v.superview) {
        if (pillBackground == nil && v.layer.cornerRadius > 4.0) pillBackground = v;
        if ([NSStringFromClass(v.class) containsString:@"CollectionViewCell"]) { cell = v; break; }
    }
    UIView *content = cell.subviews.firstObject;
    if (cell == nil || pillBackground == nil || content == nil) return;
    UIView *extension = [content viewWithTag:YTMACEDislikeExtensionTag];
    UILabel *label = [content viewWithTag:YTMACEDislikeLabelTag];
    if (extension == nil) {
        extension = [UIView new];
        extension.tag = YTMACEDislikeExtensionTag;
        extension.userInteractionEnabled = NO;
        [content insertSubview:extension atIndex:0];
        label = [UILabel new];
        label.tag = YTMACEDislikeLabelTag;
        label.userInteractionEnabled = NO;
        [content addSubview:label];
    }
    // Match Music's "32M": same font and color as the like count.
    UIView *likeText = YTMACELikeTextView(dislike);
    id likeNode = likeText ? [likeText valueForKey:@"keepalive_node"] : nil;
    NSAttributedString *likeString = [likeNode respondsToSelector:@selector(attributedText)] ? [likeNode attributedText] : nil;
    UIFont *font = likeString.length ? [likeString attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] : nil;
    UIColor *color = likeString.length ? [likeString attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL] : nil;
    label.font = [font isKindOfClass:UIFont.class] ? font : [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
    label.textColor = [color isKindOfClass:UIColor.class] ? color : UIColor.whiteColor;
    label.text = text;
    [label sizeToFit];
    const CGFloat delta = ceil(CGRectGetWidth(label.bounds)) + 10.0;

    // A piece of pill in the same color, joined to its right end.
    CGRect pill = [pillBackground convertRect:pillBackground.bounds toView:content];
    const CGFloat radius = pillBackground.layer.cornerRadius;
    // The pill's fill is a material only the screen draws, so copy its real
    // pixels: a thin empty slice just before the divider, stretched across.
    static const NSInteger sliceTag = 0x52594433;
    UIView *slice = [extension viewWithTag:sliceTag];
    if (slice == nil) {
        CGRect dislikeInPill = [dislike convertRect:dislike.bounds toView:pillBackground];
        CGRect sliceRect = CGRectMake(CGRectGetMinX(dislikeInPill) - 6.0, 0.0, 2.0, CGRectGetHeight(pillBackground.bounds));
        slice = [pillBackground resizableSnapshotViewFromRect:sliceRect afterScreenUpdates:NO withCapInsets:UIEdgeInsetsZero];
        if (slice != nil) {
            slice.tag = sliceTag;
            slice.userInteractionEnabled = NO;
            [extension addSubview:slice];
        }
    }
    extension.backgroundColor = slice != nil ? UIColor.clearColor : [UIColor colorWithWhite:1.0 alpha:0.1];
    extension.layer.cornerRadius = radius;
    extension.layer.cornerCurve = pillBackground.layer.cornerCurve;
    extension.frame = CGRectMake(CGRectGetMaxX(pill) - radius * 2.0, CGRectGetMinY(pill), radius * 2.0 + delta, CGRectGetHeight(pill));
    slice.frame = extension.bounds;
    // The pill's color is see-through, so cut its round end out of the
    // extension instead of drawing over it twice.
    CAShapeLayer *mask = [CAShapeLayer layer];
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:extension.bounds cornerRadius:radius];
    // The pill's end: square on the left, round on the right.
    [path appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.0, 0.0, radius * 2.0, CGRectGetHeight(pill))
                                           byRoundingCorners:UIRectCornerTopRight | UIRectCornerBottomRight
                                                 cornerRadii:CGSizeMake(radius, radius)]];
    mask.path = path.CGPath;
    mask.fillRule = kCAFillRuleEvenOdd;
    extension.layer.mask = mask;
    extension.layer.cornerRadius = 0.0;
    CGRect icon = [dislike convertRect:dislike.bounds toView:content];
    label.frame = CGRectMake(CGRectGetMaxX(icon) - 8.0, CGRectGetMidY(icon) - CGRectGetHeight(label.bounds) / 2.0,
                             CGRectGetWidth(label.bounds), CGRectGetHeight(label.bounds));

    // Make room: move the chips after this one over.
    if (![bar isKindOfClass:UIScrollView.class]) return;
    CGRect cellBase = YTMACEBaseFrame(cell);
    for (UIView *other in bar.subviews) {
        if (other == cell || ![NSStringFromClass(other.class) containsString:@"CollectionViewCell"]) continue;
        CGRect base = YTMACEBaseFrame(other);
        if (CGRectGetMinX(base) <= CGRectGetMinX(cellBase)) continue;
        base.origin.x += delta;
        YTMACESetFrame(other, base);
    }
    UIScrollView *scroll = (UIScrollView *)bar;
    static const void *contentKey = &contentKey;
    NSValue *seen = objc_getAssociatedObject(scroll, contentKey);
    CGSize size = scroll.contentSize;
    if (seen == nil || size.width != seen.CGSizeValue.width + delta) {
        objc_setAssociatedObject(scroll, contentKey, [NSValue valueWithCGSize:size], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        size.width += delta;
        scroll.contentSize = size;
    }
}

__attribute__((unused)) static IMP OriginalActionBarLayout;
__attribute__((unused)) static void YTMACEActionBarLayout(UIView *self, SEL _cmd) {
    if (OriginalActionBarLayout != NULL) ((void (*)(id, SEL))OriginalActionBarLayout)(self, _cmd);
    if (YTMACEMusicDislikeVideo == nil || YTMACEMusicDislikeValue == nil || !YTMACEMusicDislikeEnabled() ||
        ![self.accessibilityIdentifier isEqualToString:@"id.video.scrollable_action_bar"]) return;
    NSSet *labels;
    @synchronized (YTMACEMusicDislikeLabels) { labels = [YTMACEMusicDislikeLabels copy]; }
    UIView *dislike = labels.count ? YTMACEFindLabeled(self, labels, 0) : nil;
    if (dislike == nil) return;
    YTMACEApplyDislikeLabel(self, dislike, YTMACEMusicCountText(YTMACEMusicDislikeValue.longLongValue));
}

void YTMACEInstallMusicActionBarHooks(void) {
    BOOL ok = YTMACEInstallInstanceHook(@"YTIWatchNextResponse", @"initWithData:extensionRegistry:error:",
                                        (IMP)YTMACEMusicWatchNextInit, &OriginalMusicWatchNextInit);
    BOOL get = YTMACEInstallInstanceHook(@"YTIGetWatchResponse", @"initWithData:extensionRegistry:error:",
                                         (IMP)YTMACEMusicGetWatchInit, &OriginalMusicGetWatchInit);
    YTMACEInstallInstanceHook(@"YTIWatchNextResponse", @"mergeFromData:extensionRegistry:",
                              (IMP)YTMACEMusicWatchNextMerge, &OriginalMusicWatchNextMerge);
    YTMACEInstallInstanceHook(@"YTIGetWatchResponse", @"mergeFromData:extensionRegistry:",
                              (IMP)YTMACEMusicGetWatchMerge, &OriginalMusicGetWatchMerge);
    YTMACEDownloadLog(@"music", @"get watch hook=%d", get);
    YTMACEDownloadLog(@"music", @"action bar hook=%d", ok);
}
