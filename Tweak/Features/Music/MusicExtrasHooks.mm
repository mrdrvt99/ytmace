#import "../../YTMACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../../Runtime/Localization.h"
#import "../Downloads/DownloadLog.h"
#import "../Playback/YouTubeVolume.h"
#import "../../UI/Notice.h"

#import <AVFoundation/AVFoundation.h>

#import <MediaPlayer/MediaPlayer.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

// Start mode, OLED black, volume bar and selectable lyrics for YouTube Music.

static NSString * const YTMACEStartModeKey = @"YTMACE.Preference.Music.StartMode";
static NSString * const YTMACEMusicOLEDKey = @"YTMACE.Preference.Music.OLED";
static NSString * const YTMACEVolumeBarKey = @"YTMACE.Preference.Music.VolumeBar";
static NSString * const YTMACESelectableLyricsKey = @"YTMACE.Preference.Music.SelectableLyrics";
static NSString * const YTMACETranslateLyricsKey = @"YTMACE.Preference.Music.TranslateLyrics";

#pragma mark - Start songs in audio or video

// 0 = Music's choice, 1 = audio, 2 = video.
static NSInteger YTMACEStartMode(void) {
    NSInteger mode = [YTMACEPreferenceObject(YTMACEStartModeKey) integerValue];
    return mode == 1 || mode == 2 ? mode : 0;
}

static IMP OriginalNoVideoMusic, OriginalNoVideoPodcasts, OriginalNoVideoQueue;
static BOOL YTMACENoVideoMusic(id self, SEL _cmd) {
    if (YTMACEStartMode() != 0) return YTMACEStartMode() == 1;
    return OriginalNoVideoMusic ? ((BOOL (*)(id, SEL))OriginalNoVideoMusic)(self, _cmd) : NO;
}
static BOOL YTMACENoVideoPodcasts(id self, SEL _cmd) {
    if (YTMACEStartMode() != 0) return YTMACEStartMode() == 1;
    return OriginalNoVideoPodcasts ? ((BOOL (*)(id, SEL))OriginalNoVideoPodcasts)(self, _cmd) : NO;
}
static BOOL YTMACENoVideoQueue(id self, SEL _cmd, id item) {
    if (YTMACEStartMode() != 0) {
        YTMACEDebugLog(@"music", @"start mode %@", YTMACEStartMode() == 1 ? @"audio" : @"video");
        return YTMACEStartMode() == 1;
    }
    return OriginalNoVideoQueue ? ((BOOL (*)(id, SEL, id))OriginalNoVideoQueue)(self, _cmd, item) : NO;
}

#pragma mark - OLED black

static BOOL YTMACEMusicOLED(void) {
    // OLED is a dark-theme option; the light theme takes priority.
    return YTMACEFeatureEnabled(YTMACEMusicOLEDKey) && !YTMACEMusicLightThemeOn();
}

// The tab bar's pivot color lives on UIColor's ytm_ category.
static void YTMACEHookPivotColor(NSString *name) {
    IMP *original = (IMP *)calloc(1, sizeof(IMP));
    SEL selector = NSSelectorFromString(name);
    IMP imp = imp_implementationWithBlock(^id(id self) {
        if (YTMACEMusicOLED()) return UIColor.blackColor;
        return *original != NULL ? ((id (*)(id, SEL))*original)(self, selector) : nil;
    });
    YTMACEInstallClassHook(@"UIColor", name, imp, original);
}

// Music's near-black shades (black0 is the #030303 page background).
static void YTMACEHookBlackShade(NSString *name) {
    IMP *original = (IMP *)calloc(1, sizeof(IMP));
    SEL selector = NSSelectorFromString(name);
    IMP imp = imp_implementationWithBlock(^id(id self) {
        if (YTMACEMusicLightThemeOn()) {
            id color = *original != NULL ? ((id (*)(id, SEL))*original)(self, selector) : nil;
            return [color isKindOfClass:UIColor.class] ? YTMACELightSurface(color) : color;
        }
        if (YTMACEMusicOLED()) return UIColor.blackColor;
        return *original != NULL ? ((id (*)(id, SEL))*original)(self, selector) : nil;
    });
    YTMACEInstallClassHook(@"YTColor", name, imp, original);
}

// The player page's colors, which otherwise follow the artwork.
static void YTMACEHookSchemeColor(NSString *name) {
    IMP *original = (IMP *)calloc(1, sizeof(IMP));
    SEL selector = NSSelectorFromString(name);
    IMP imp = imp_implementationWithBlock(^id(id self) {
        if (YTMACEMusicOLED()) return UIColor.blackColor;
        return *original != NULL ? ((id (*)(id, SEL))*original)(self, selector) : nil;
    });
    YTMACEInstallInstanceHook(@"YTMPlayerPageColorScheme", name, imp, original);
}

static IMP OriginalSchemeGradient;
static BOOL YTMACESchemeGradient(id self, SEL _cmd) {
    if (YTMACEMusicOLED()) return NO;
    return OriginalSchemeGradient ? ((BOOL (*)(id, SEL))OriginalSchemeGradient)(self, _cmd) : NO;
}

// The colored glow at the top of Home and other pages.
static IMP OriginalBrowseBackgroundLayout;
static void YTMACEBrowseBackgroundLayout(UIView *self, SEL _cmd) {
    if (OriginalBrowseBackgroundLayout != NULL) ((void (*)(id, SEL))OriginalBrowseBackgroundLayout)(self, _cmd);
    Ivar ivar = class_getInstanceVariable(self.class, "_imageView");
    UIView *image = ivar ? object_getIvar(self, ivar) : nil;
    if (![image isKindOfClass:UIView.class]) return;
    image.hidden = YTMACEMusicOLED() || YTMACEMusicLightThemeOn();
    if (YTMACEMusicLightThemeOn()) self.backgroundColor = UIColor.whiteColor;
    else if (YTMACEMusicOLED()) self.backgroundColor = UIColor.blackColor;
}

#pragma mark - Volume bar

static const void *YTMACEVolumeBarAssociation = &YTMACEVolumeBarAssociation;

// Volume Boost: one slider from 0 to the boost max. Up to 100% it is the
// phone's volume (through the hidden system slider), past 100% Music's boost.
static UISlider *YTMACESystemVolumeSlider(UIView *bar) {
    for (UIView *sub in [bar viewWithTag:3].subviews) {
        if ([sub isKindOfClass:UISlider.class]) return (UISlider *)sub;
    }
    return nil;
}

@interface YTMACEBoostSlider : UISlider
@property (nonatomic, weak) UIView *bar;
@end

@implementation YTMACEBoostSlider

- (void)refreshFromSystem {
    if (self.isTracking) return;
    double boost = YTMACEYouTubeVolume();
    float system = AVAudioSession.sharedInstance.outputVolume;
    self.maximumValue = (float)YTMACEYouTubeVolumeMax();
    self.value = boost > 1.001 ? (float)boost : system;
    [self refreshLook];
}

- (void)refreshLook {
    BOOL boosted = self.value > 1.001f;
    self.minimumTrackTintColor = boosted ? UIColor.systemRedColor : UIColor.whiteColor;
    UILabel *percent = (UILabel *)[self.bar viewWithTag:5];
    UIView *high = [self.bar viewWithTag:2];
    percent.text = [NSString stringWithFormat:@"%.0f%%", self.value * 100.0f];
    percent.hidden = !boosted;
    high.hidden = boosted;
}

- (void)changed {
    UISlider *system = YTMACESystemVolumeSlider(self.bar);
    float value = self.value;
    // Snap to 100% around the boundary so it's easy to land on.
    if (fabsf(value - 1.0f) < 0.03f) value = 1.0f;
    float systemValue = MIN(1.0f, value);
    if (system != nil && fabsf(system.value - systemValue) > 0.001f) {
        system.value = systemValue;
        [system sendActionsForControlEvents:UIControlEventValueChanged];
    }
    YTMACESetYouTubeVolume(MAX(1.0, (double)value));
    [self refreshLook];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change
                       context:(void *)context {
    dispatch_async(dispatch_get_main_queue(), ^{ [self refreshFromSystem]; });
}

- (void)dealloc {
    @try { [AVAudioSession.sharedInstance removeObserver:self forKeyPath:@"outputVolume"]; }
    @catch (__unused NSException *e) {}
}

@end

static void YTMACEUpdateBoostSlider(UIView *bar) {
    YTMACEBoostSlider *boost = (YTMACEBoostSlider *)[bar viewWithTag:4];
    UIView *volume = [bar viewWithTag:3];
    BOOL on = YTMACEVolumeBoostOn();
    if (on && boost == nil) {
        boost = [YTMACEBoostSlider new];
        boost.tag = 4;
        boost.bar = bar;
        boost.minimumValue = 0.0f;
        boost.maximumTrackTintColor = [UIColor colorWithWhite:1.0 alpha:0.25];
        UIImageSymbolConfiguration *thumbConfig = [UIImageSymbolConfiguration configurationWithPointSize:10.0];
        UIImage *thumb = [[UIImage systemImageNamed:@"circle.fill" withConfiguration:thumbConfig]
            imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        [boost setThumbImage:thumb forState:UIControlStateNormal];
        [boost addTarget:boost action:@selector(changed) forControlEvents:UIControlEventValueChanged];
        [bar addSubview:boost];
        UILabel *percent = [UILabel new];
        percent.tag = 5;
        percent.font = [UIFont monospacedDigitSystemFontOfSize:11.0 weight:UIFontWeightSemibold];
        percent.textColor = UIColor.systemRedColor;
        percent.textAlignment = NSTextAlignmentRight;
        [bar addSubview:percent];
        // The phone's volume buttons move the bar too.
        [AVAudioSession.sharedInstance addObserver:boost forKeyPath:@"outputVolume" options:0 context:NULL];
        [boost refreshFromSystem];
    }
    boost.hidden = !on;
    [bar viewWithTag:5].hidden = !on || boost.value <= 1.001f;
    [bar viewWithTag:2].hidden = on && boost.value > 1.001f;
    // The system slider stays (it's what sets the phone's volume) but out of sight.
    volume.alpha = on ? 0.02 : 1.0;
    volume.userInteractionEnabled = !on;
}

static UIView *YTMACEMakeVolumeBar(void) {
    UIView *bar = [UIView new];
    bar.userInteractionEnabled = YES;
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:12.0
                                                                                         weight:UIImageSymbolWeightMedium];
    UIImageView *low = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"speaker.fill" withConfiguration:config]];
    UIImageView *high = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"speaker.wave.3.fill" withConfiguration:config]];
    low.tintColor = high.tintColor = [UIColor colorWithWhite:1.0 alpha:0.7];
    low.contentMode = high.contentMode = UIViewContentModeCenter;
    low.tag = 1;
    high.tag = 2;
    MPVolumeView *volume = [[MPVolumeView alloc] initWithFrame:CGRectZero];
    volume.tag = 3;
    // The system route button sits in its own place in the player already.
    SEL routeSelector = NSSelectorFromString(@"setShowsRouteButton:");
    if ([volume respondsToSelector:routeSelector]) ((void (*)(id, SEL, BOOL))objc_msgSend)(volume, routeSelector, NO);
    for (UIView *sub in volume.subviews) {
        if ([sub isKindOfClass:UISlider.class]) {
            UISlider *slider = (UISlider *)sub;
            slider.minimumTrackTintColor = UIColor.whiteColor;
            slider.maximumTrackTintColor = [UIColor colorWithWhite:1.0 alpha:0.25];
            UIImageSymbolConfiguration *thumbConfig = [UIImageSymbolConfiguration configurationWithPointSize:10.0];
            UIImage *thumb = [[UIImage systemImageNamed:@"circle.fill" withConfiguration:thumbConfig]
                imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
            [slider setThumbImage:thumb forState:UIControlStateNormal];
        }
    }
    [bar addSubview:low];
    [bar addSubview:volume];
    [bar addSubview:high];
    return bar;
}

static void YTMACEAttachLyricsPress(UIView *root);

static UIView *YTMACEFindViewOfClass(UIView *root, NSString *name) {
    Class cls = NSClassFromString(name);
    if (cls == Nil) return nil;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    while (stack.count) {
        UIView *v = stack.firstObject;
        [stack removeObjectAtIndex:0];
        if ([v isKindOfClass:cls]) return v;
        [stack addObjectsFromArray:v.subviews];
    }
    return nil;
}

// The Up next / Lyrics panel slides up without the player laying out again,
// so the tabs' own layout (it runs as the panel grows) hides the bar.
static IMP OriginalTabsLayout;
static void YTMACETabsLayout(UIView *self, SEL _cmd) {
    if (OriginalTabsLayout != NULL) ((void (*)(id, SEL))OriginalTabsLayout)(self, _cmd);
    for (UIView *watch = self.superview; watch != nil; watch = watch.superview) {
        UIView *bar = objc_getAssociatedObject(watch, YTMACEVolumeBarAssociation);
        if (bar == nil) continue;
        CGRect tabFrame = [self convertRect:self.bounds toView:watch];
        if (CGRectGetMinY(tabFrame) < CGRectGetHeight(watch.bounds) * 0.75) bar.hidden = YES;
        else [watch setNeedsLayout];
        return;
    }
}

static IMP OriginalWatchLayout;
static void YTMACEWatchLayout(UIView *self, SEL _cmd) {
    if (OriginalWatchLayout != NULL) ((void (*)(id, SEL))OriginalWatchLayout)(self, _cmd);
    UIView *bar = objc_getAssociatedObject(self, YTMACEVolumeBarAssociation);
    if (!YTMACEFeatureEnabled(YTMACEVolumeBarKey)) {
        bar.hidden = YES;
        return;
    }
    SEL tabGetter = NSSelectorFromString(@"tabView");
    UIView *tabs = [self respondsToSelector:tabGetter] ? ((id (*)(id, SEL))objc_msgSend)(self, tabGetter) : nil;
    BOOL expanded = [self respondsToSelector:@selector(isExpanded)] &&
        ((BOOL (*)(id, SEL))objc_msgSend)(self, @selector(isExpanded));
    if ([tabs isKindOfClass:UIView.class] && OriginalTabsLayout == NULL) {
        BOOL hooked = YTMACEInstallInstanceHook(NSStringFromClass(object_getClass(tabs)), @"layoutSubviews",
                                                (IMP)YTMACETabsLayout, &OriginalTabsLayout);
        YTMACEDownloadLog(@"music", @"volume bar tabs %@ hook=%d", NSStringFromClass(object_getClass(tabs)), hooked);
    }
    if (bar == nil) {
        bar = YTMACEMakeVolumeBar();
        objc_setAssociatedObject(self, YTMACEVolumeBarAssociation, bar, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self addSubview:bar];
    }
    // Only on the open player, above the Up next / Lyrics / Related tabs.
    BOOL show = expanded && [tabs isKindOfClass:UIView.class] && !tabs.hidden && tabs.alpha > 0.01 && tabs.window != nil;
    CGRect tabFrame = show ? [tabs convertRect:tabs.bounds toView:self] : CGRectZero;
    // Sit just under the play controls when there's room (iPad), otherwise
    // just above the tabs.
    UIView *controls = YTMACEFindViewOfClass(self, @"YTMPlayerControlsView");
    CGRect controlsFrame = controls.window != nil ? [controls convertRect:controls.bounds toView:self] : CGRectNull;
    // The tabs slide up into a full panel (Up next, Lyrics); hide the bar
    // as soon as they leave the bottom of the player.
    if (show && CGRectGetMinY(tabFrame) < CGRectGetHeight(self.bounds) * 0.75) show = NO;
    // With a full panel open the tabs sit off the bottom of the player.
    if (show && CGRectGetMinY(tabFrame) >= CGRectGetHeight(self.bounds) - 1.0) show = NO;
    bar.hidden = !show;
    if (!show) return;
    CGFloat height = 34.0;
    CGFloat side = 32.0;
    CGFloat y = CGRectGetMinY(tabFrame) - height - 6.0;
    if (!CGRectIsNull(controlsFrame)) {
        side = MAX(side, CGRectGetMinX(controlsFrame) + 16.0);
        // Never over the controls: in the gap between them and the tabs,
        // thinner if it's tight, and hidden if there's no gap at all.
        CGFloat gap = CGRectGetMinY(tabFrame) - CGRectGetMaxY(controlsFrame);
        // Tight layouts (iPad) get a thinner bar right under the controls,
        // over the tabs' empty top edge.
        height = MAX(24.0, MIN(height, gap));
        y = gap >= height ? CGRectGetMaxY(controlsFrame) + (gap - height) / 2.0 : CGRectGetMaxY(controlsFrame) + 2.0;
    }
    CGFloat width = CGRectIsNull(controlsFrame) ? CGRectGetWidth(self.bounds) - side * 2.0
        : MIN(CGRectGetWidth(controlsFrame) - 32.0, 520.0);
    CGFloat x = CGRectIsNull(controlsFrame) ? side : CGRectGetMidX(controlsFrame) - width / 2.0;
    bar.frame = CGRectMake(x, y, width, height);
    UIView *low = [bar viewWithTag:1], *volume = [bar viewWithTag:3], *high = [bar viewWithTag:2];
    low.frame = CGRectMake(0, 0, 20.0, height);
    high.frame = CGRectMake(CGRectGetWidth(bar.bounds) - 24.0, 0, 24.0, height);
    const CGFloat sliderHeight = MIN(30.0, height);
    volume.frame = CGRectMake(28.0, (height - sliderHeight) / 2.0, CGRectGetWidth(bar.bounds) - 28.0 - 32.0, sliderHeight);
    YTMACEUpdateBoostSlider(bar);
    [bar viewWithTag:4].frame = volume.frame;
    [bar viewWithTag:5].frame = CGRectMake(CGRectGetWidth(bar.bounds) - 40.0, 0, 40.0, height);
    // Above the tabs; it's hidden as soon as their panel starts sliding up.
    [self bringSubviewToFront:bar];
}

#pragma mark - Selectable lyrics

static const void *YTMACELyricsTextAssociation = &YTMACELyricsTextAssociation;

static UILabel *YTMACELyricsLabel(UIView *cell) {
    Ivar ivar = class_getInstanceVariable(cell.class, "_descriptionLabel");
    id label = ivar ? object_getIvar(cell, ivar) : nil;
    return [label isKindOfClass:UILabel.class] ? label : nil;
}

static void YTMACEUpdateLyrics(UIView *cell) {
    UILabel *label = YTMACELyricsLabel(cell);
    UITextView *text = objc_getAssociatedObject(cell, YTMACELyricsTextAssociation);
    if (!YTMACEFeatureEnabled(YTMACESelectableLyricsKey) || label == nil) {
        text.hidden = YES;
        label.hidden = NO;
        return;
    }
    if (text == nil) {
        text = [UITextView new];
        text.backgroundColor = UIColor.clearColor;
        text.editable = NO;
        text.selectable = YES;
        text.scrollEnabled = NO;
        text.textContainerInset = UIEdgeInsetsZero;
        text.textContainer.lineFragmentPadding = 0.0;
        text.tintColor = UIColor.whiteColor;
        objc_setAssociatedObject(cell, YTMACELyricsTextAssociation, text, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (text.superview != label.superview) [label.superview addSubview:text];
    if (label.attributedText.length) {
        if (![text.attributedText isEqualToAttributedString:label.attributedText]) text.attributedText = label.attributedText;
    } else {
        text.text = label.text;
        text.font = label.font;
        text.textColor = label.textColor;
    }
    text.frame = label.frame;
    text.hidden = NO;
    label.hidden = YES;
}

static IMP OriginalLyricsSetRenderer, OriginalLyricsLayout;
static void YTMACELyricsSetRenderer(UIView *self, SEL _cmd, id renderer) {
    if (OriginalLyricsSetRenderer != NULL) ((void (*)(id, SEL, id))OriginalLyricsSetRenderer)(self, _cmd, renderer);
    YTMACEUpdateLyrics(self);
}
static void YTMACELyricsLayout(UIView *self, SEL _cmd) {
    if (OriginalLyricsLayout != NULL) ((void (*)(id, SEL))OriginalLyricsLayout)(self, _cmd);
    YTMACEUpdateLyrics(self);
}

#pragma mark - Lyrics from the panel response

// The Lyrics panel's response carries every line: inside field 465160965,
// field 4 holds a repeated field 1 per line whose field 1 is the text, and
// field 2 is the source ("Source: LyricFind").
static NSArray<NSString *> *YTMACECapturedLyrics;
static NSString *YTMACECapturedLyricsSource;

static BOOL YTMACEReadVarint(const uint8_t *b, size_t len, size_t *i, uint64_t *out) {
    uint64_t r = 0; int shift = 0;
    while (*i < len && shift < 64) {
        uint8_t c = b[(*i)++];
        r |= (uint64_t)(c & 0x7f) << shift;
        if (c < 0x80) { *out = r; return YES; }
        shift += 7;
    }
    return NO;
}

typedef void (^YTMACEFieldBlock)(uint32_t field, const uint8_t *data, size_t length);

// Calls `block` for each length-delimited field; NO if the bytes aren't a message.
static BOOL YTMACEEachField(const uint8_t *b, size_t len, YTMACEFieldBlock block) {
    size_t i = 0;
    while (i < len) {
        uint64_t key;
        if (!YTMACEReadVarint(b, len, &i, &key)) return NO;
        uint32_t field = (uint32_t)(key >> 3), type = (uint32_t)(key & 7);
        if (field == 0) return NO;
        if (type == 0) { uint64_t v; if (!YTMACEReadVarint(b, len, &i, &v)) return NO; }
        else if (type == 1) { if (i + 8 > len) return NO; i += 8; }
        else if (type == 5) { if (i + 4 > len) return NO; i += 4; }
        else if (type == 2) {
            uint64_t n;
            if (!YTMACEReadVarint(b, len, &i, &n) || n > len - i) return NO;
            if (block) block(field, b + i, (size_t)n);
            i += (size_t)n;
        } else return NO;
    }
    return YES;
}

static NSString *YTMACEFieldString(const uint8_t *b, size_t len, uint32_t wanted) {
    __block NSString *found = nil;
    YTMACEEachField(b, len, ^(uint32_t field, const uint8_t *data, size_t length) {
        if (found == nil && field == wanted) found = [[NSString alloc] initWithBytes:data length:length encoding:NSUTF8StringEncoding];
    });
    return found;
}

static void YTMACEFindLyrics(const uint8_t *b, size_t len, int depth, NSMutableArray<NSString *> *lines, NSMutableString *source) {
    if (depth > 24 || lines.count) return;
    YTMACEEachField(b, len, ^(uint32_t field, const uint8_t *data, size_t length) {
        if (lines.count) return;
        if (field == 465160965) {
            YTMACEEachField(data, length, ^(uint32_t inner, const uint8_t *body, size_t bodyLength) {
                if (inner != 4 || lines.count) return;
                YTMACEEachField(body, bodyLength, ^(uint32_t part, const uint8_t *item, size_t itemLength) {
                    if (part == 1) {
                        NSString *text = YTMACEFieldString(item, itemLength, 1);
                        if (text != nil) [lines addObject:text];
                    } else if (part == 2 && source.length == 0) {
                        NSString *text = [[NSString alloc] initWithBytes:item length:itemLength encoding:NSUTF8StringEncoding];
                        if (text != nil) [source setString:text];
                    }
                });
            });
            return;
        }
        if (length > 1 && YTMACEEachField(data, length, nil)) YTMACEFindLyrics(data, length, depth + 1, lines, source);
    });
}

static void YTMACEAppendVarint(NSMutableData *out, uint64_t value) {
    do {
        uint8_t byte = value & 0x7f;
        value >>= 7;
        if (value) byte |= 0x80;
        [out appendBytes:&byte length:1];
    } while (value);
}

typedef NSString * _Nullable (^YTMACELineMap)(NSString *line);

// Rewrites a message, sending each length-delimited field to `child`, which
// returns new bytes for it or nil to keep it. Other bytes are copied as is.
// nil when nothing changed or the bytes aren't a message.
static NSData *YTMACERewriteFields(const uint8_t *b, size_t len, NSData * _Nullable (^child)(uint32_t field, const uint8_t *data, size_t length)) {
    NSMutableData *out = [NSMutableData dataWithCapacity:len + 256];
    BOOL changed = NO;
    size_t i = 0;
    while (i < len) {
        size_t start = i;
        uint64_t key;
        if (!YTMACEReadVarint(b, len, &i, &key)) return nil;
        uint32_t field = (uint32_t)(key >> 3), type = (uint32_t)(key & 7);
        if (field == 0) return nil;
        if (type == 0) { uint64_t v; if (!YTMACEReadVarint(b, len, &i, &v)) return nil; }
        else if (type == 1) { if (i + 8 > len) return nil; i += 8; }
        else if (type == 5) { if (i + 4 > len) return nil; i += 4; }
        else if (type == 2) {
            size_t keyEnd = i;
            uint64_t n;
            if (!YTMACEReadVarint(b, len, &i, &n) || n > len - i) return nil;
            NSData *replacement = child(field, b + i, (size_t)n);
            if (replacement != nil) {
                [out appendBytes:b + start length:keyEnd - start];
                YTMACEAppendVarint(out, replacement.length);
                [out appendData:replacement];
                changed = YES;
                i += (size_t)n;
                continue;
            }
            i += (size_t)n;
        } else return nil;
        [out appendBytes:b + start length:i - start];
    }
    return changed ? out : nil;
}

// Lines live at field 465160965 > 4 > 1 > 1, the same spot YTMACEFindLyrics reads.
static NSData *YTMACERewriteLyricLines(const uint8_t *b, size_t len, int depth, YTMACELineMap map) {
    if (depth > 24) return nil;
    return YTMACERewriteFields(b, len, ^NSData *(uint32_t field, const uint8_t *data, size_t length) {
        if (field == 465160965) {
            return YTMACERewriteFields(data, length, ^NSData *(uint32_t inner, const uint8_t *body, size_t bodyLength) {
                if (inner != 4) return nil;
                return YTMACERewriteFields(body, bodyLength, ^NSData *(uint32_t part, const uint8_t *item, size_t itemLength) {
                    if (part != 1) return nil;
                    return YTMACERewriteFields(item, itemLength, ^NSData *(uint32_t textField, const uint8_t *text, size_t textLength) {
                        if (textField != 1) return nil;
                        NSString *line = [[NSString alloc] initWithBytes:text length:textLength encoding:NSUTF8StringEncoding];
                        NSString *replaced = line != nil ? map(line) : nil;
                        return replaced != nil ? [replaced dataUsingEncoding:NSUTF8StringEncoding] : nil;
                    });
                });
            });
        }
        if (length > 1 && YTMACEEachField(data, length, nil)) return YTMACERewriteLyricLines(data, length, depth + 1, map);
        return nil;
    });
}

static void YTMACECaptureLyrics(NSData *data) {
    if (data.length == 0 || (!YTMACEFeatureEnabled(YTMACESelectableLyricsKey) && !YTMACEFeatureEnabled(YTMACETranslateLyricsKey))) return;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSMutableString *source = [NSMutableString string];
    YTMACEFindLyrics((const uint8_t *)data.bytes, data.length, 0, lines, source);
    if (lines.count == 0) return;
    YTMACECapturedLyrics = [lines copy];
    YTMACECapturedLyricsSource = [source copy];
    YTMACEDebugLog(@"lyrics", @"captured %lu lines from panel response", (unsigned long)lines.count);
}

#pragma mark - Lyrics translation

// Music's lyrics Translate button is a Premium upsell on free accounts, and
// YouTube's server won't send translated lyrics to them. With Translate
// Lyrics on, the button switches our own translation instead: the lines go
// to Google Translate and the lyrics are loaded again with each translation
// under its line.
static BOOL YTMACELyricsTranslateOn;
static NSMutableDictionary<NSString *, NSString *> *YTMACELyricsTranslations;
static NSString *YTMACELyricsTranslationLanguage;
static BOOL YTMACELyricsTranslating;

static BOOL YTMACELyricsLineNeedsTranslation(NSString *line) {
    NSString *trimmed = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0) return NO;
    NSCharacterSet *letters = NSCharacterSet.letterCharacterSet;
    return [trimmed rangeOfCharacterFromSet:letters].location != NSNotFound;
}

// Google's code for the language the app shows.
static NSString *YTMACELyricsTargetLanguage(void) {
    NSString *preferred = NSBundle.mainBundle.preferredLocalizations.firstObject ?: NSLocale.preferredLanguages.firstObject ?: @"en";
    NSString *lower = preferred.lowercaseString;
    if ([lower hasPrefix:@"zh-hant"] || [lower hasPrefix:@"zh-tw"] || [lower hasPrefix:@"zh-hk"]) return @"zh-TW";
    if ([lower hasPrefix:@"zh"]) return @"zh-CN";
    NSString *code = [[preferred componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"-_"]] firstObject];
    return code.length ? code.lowercaseString : @"en";
}

// Loads the open lyrics panel again: its own show command, sent back to the
// panel container, makes Music fetch the lyrics anew.
static void YTMACEReloadLyrics(void) {
    UIWindow *window = nil;
    for (UIWindow *candidate in UIApplication.sharedApplication.windows) if (candidate.isKeyWindow) window = candidate;
    Class panelViewClass = NSClassFromString(@"YTEngagementPanelView");
    NSMutableArray<UIView *> *stack = window != nil ? [NSMutableArray arrayWithObject:window] : [NSMutableArray array];
    while (stack.count) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        [stack addObjectsFromArray:view.subviews];
        if (panelViewClass == Nil || ![view isKindOfClass:panelViewClass]) continue;
        UIResponder *responder = view.nextResponder;
        if (![responder isKindOfClass:UIViewController.class]) continue;
        UIViewController *panel = (UIViewController *)responder;
        Ivar ivar = class_getInstanceVariable(object_getClass(panel), "_globalShowEngagementPanelCommand");
        id command = ivar != NULL ? object_getIvar(panel, ivar) : nil;
        if (![[command description] containsString:@"music_watch_lyrics_panel"]) continue;
        UIViewController *container = panel.navigationController.parentViewController;
        SEL show = NSSelectorFromString(@"handleShowEngagementPanelCommand:");
        YTMACEDebugLog(@"lyrics", @"reload panel via %@", NSStringFromClass(container.class));
        // Closed and opened again like a tap on Lyrics, so the lines keep
        // following the song.
        SEL hide = NSSelectorFromString(@"handleHideEngagementPanelCommand:animated:");
        if (![container respondsToSelector:show]) return;
        if ([container respondsToSelector:hide]) ((void (*)(id, SEL, id, BOOL))objc_msgSend)(container, hide, nil, NO);
        __weak UIViewController *weakContainer = container;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIViewController *strongContainer = weakContainer;
            if (strongContainer != nil) ((void (*)(id, SEL, id))objc_msgSend)(strongContainer, show, command);
        });
        return;
    }
    YTMACEDebugLog(@"lyrics", @"reload panel: lyrics panel not found");
}


// One chunk at a time, then the next; results go in the cache when all are back.
static void YTMACETranslateChunks(NSArray<NSArray<NSString *> *> *chunks, NSUInteger index, NSString *language,
                                  NSMutableDictionary<NSString *, NSString *> *results, void (^done)(BOOL ok)) {
    if (index >= chunks.count) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [YTMACELyricsTranslations addEntriesFromDictionary:results];
            done(YES);
        });
        return;
    }
    NSArray<NSString *> *chunk = chunks[index];
    NSString *query = [[chunk componentsJoinedByString:@"\n"] stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:
        @"https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=%@&dt=t&q=%@", language, query ?: @""]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    YTMACEDebugLog(@"lyrics", @"translate url %lu chars", (unsigned long)url.absoluteString.length);
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if ([response isKindOfClass:NSHTTPURLResponse.class] && ((NSHTTPURLResponse *)response).statusCode != 200) {
            YTMACEDebugLog(@"lyrics", @"translate response headers %@ body %@", ((NSHTTPURLResponse *)response).allHeaderFields,
                           [[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(0, MIN((NSUInteger)300, data.length))] encoding:NSUTF8StringEncoding]);
        }
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSMutableString *translated = [NSMutableString string];
        if ([json isKindOfClass:NSArray.class] && [[json firstObject] isKindOfClass:NSArray.class]) {
            for (id segment in [json firstObject]) {
                if ([segment isKindOfClass:NSArray.class] && [[segment firstObject] isKindOfClass:NSString.class]) [translated appendString:[segment firstObject]];
            }
        }
        NSArray<NSString *> *parts = [translated componentsSeparatedByString:@"\n"];
        YTMACEDebugLog(@"lyrics", @"translate %lu lines to %@ status=%ld got=%lu error=%@", (unsigned long)chunk.count, language,
                       (long)status, (unsigned long)parts.count, error.localizedDescription ?: @"none");
        if (parts.count != chunk.count) {
            dispatch_async(dispatch_get_main_queue(), ^{ done(NO); });
            return;
        }
        [chunk enumerateObjectsUsingBlock:^(NSString *line, NSUInteger i, __unused BOOL *stop) {
            results[line] = [parts[i] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] ?: @"";
        }];
        YTMACETranslateChunks(chunks, index + 1, language, results, done);
    }] resume];
}

static void YTMACETranslateLines(NSArray<NSString *> *lines, void (^done)(BOOL ok)) {
    NSString *language = YTMACELyricsTargetLanguage();
    if (![language isEqualToString:YTMACELyricsTranslationLanguage]) {
        YTMACELyricsTranslations = [NSMutableDictionary dictionary];
        YTMACELyricsTranslationLanguage = language;
    }
    NSMutableArray<NSString *> *missing = [NSMutableArray array];
    for (NSString *line in lines) {
        if (YTMACELyricsLineNeedsTranslation(line) && YTMACELyricsTranslations[line] == nil && ![missing containsObject:line]) [missing addObject:line];
    }
    if (missing.count == 0) { done(YES); return; }
    // GET, split so each address stays under about 2,000 characters.
    NSMutableArray<NSArray<NSString *> *> *chunks = [NSMutableArray array];
    NSMutableArray<NSString *> *current = [NSMutableArray array];
    NSUInteger size = 0;
    for (NSString *line in missing) {
        NSUInteger cost = [line stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet].length + 3;
        if (current.count && size + cost > 1800) { [chunks addObject:current]; current = [NSMutableArray array]; size = 0; }
        [current addObject:line];
        size += cost;
    }
    if (current.count) [chunks addObject:current];
    YTMACETranslateChunks(chunks, 0, language, [NSMutableDictionary dictionary], done);
}

// The panel's bytes with each line's translation under it, while translation is on.
static NSData *YTMACETranslatedPanelData(NSData *data) {
    if (!YTMACELyricsTranslateOn || data.length == 0 || !YTMACEFeatureEnabled(YTMACETranslateLyricsKey)) return data;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSMutableString *source = [NSMutableString string];
    YTMACEFindLyrics((const uint8_t *)data.bytes, data.length, 0, lines, source);
    if (lines.count == 0) return data;
    BOOL ready = [YTMACELyricsTargetLanguage() isEqualToString:YTMACELyricsTranslationLanguage];
    for (NSString *line in lines) {
        if (YTMACELyricsLineNeedsTranslation(line) && YTMACELyricsTranslations[line] == nil) { ready = NO; break; }
    }
    if (!ready && !NSThread.isMainThread && !YTMACELyricsTranslating) {
        // Music reads lyrics off the main thread: translate them here, before
        // they're shown, so no reload is needed. Gives up after a few seconds.
        dispatch_semaphore_t wait = dispatch_semaphore_create(0);
        __block BOOL ok = NO;
        YTMACELyricsTranslating = YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            YTMACETranslateLines(lines, ^(BOOL success) {
                YTMACELyricsTranslating = NO;
                ok = success;
                dispatch_semaphore_signal(wait);
            });
        });
        dispatch_semaphore_wait(wait, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)));
        ready = ok;
    }
    if (!ready) {
        // Still missing: translate it, then load it again.
        if (!YTMACELyricsTranslating) {
            YTMACELyricsTranslating = YES;
            YTMACETranslateLines(lines, ^(BOOL ok) {
                YTMACELyricsTranslating = NO;
                if (ok && YTMACELyricsTranslateOn) YTMACEReloadLyrics();
            });
        }
        return data;
    }
    NSData *rewritten = YTMACERewriteLyricLines((const uint8_t *)data.bytes, data.length, 0, ^NSString *(NSString *line) {
        NSString *translation = YTMACELyricsTranslations[line];
        if (translation.length == 0) return nil;
        // Skip translations that only differ in punctuation or case ("DY" / "D.Y.").
        NSCharacterSet *other = NSCharacterSet.alphanumericCharacterSet.invertedSet;
        NSString *a = [[line.lowercaseString componentsSeparatedByCharactersInSet:other] componentsJoinedByString:@""];
        NSString *b = [[translation.lowercaseString componentsSeparatedByCharactersInSet:other] componentsJoinedByString:@""];
        if ([a isEqualToString:b]) return nil;
        return [NSString stringWithFormat:@"%@\n%@", line, translation];
    });
    YTMACEDebugLog(@"lyrics", @"translated panel %lu -> %lu", (unsigned long)data.length, (unsigned long)rewritten.length);
    return rewritten ?: data;
}


// From the command router: the lyrics' Translate button. YES when handled.
extern "C" BOOL YTMACELyricsTranslateTapped(void) {
    if (!YTMACEFeatureEnabled(YTMACETranslateLyricsKey)) return NO;
    if (YTMACELyricsTranslateOn) {
        YTMACELyricsTranslateOn = NO;
        YTMACEDebugLog(@"lyrics", @"translation off");
        YTMACEReloadLyrics();
        return YES;
    }
    NSArray<NSString *> *lines = YTMACECapturedLyrics;
    if (lines.count == 0) {
        YTMACEShowNotice(YTMACELocalized(@"Couldn't translate the lyrics"));
        return YES;
    }
    YTMACELyricsTranslateOn = YES;
    YTMACEShowNotice(YTMACELocalized(@"Translating lyrics"));
    YTMACELyricsTranslating = YES;
    YTMACETranslateLines(lines, ^(BOOL ok) {
        YTMACELyricsTranslating = NO;
        if (!ok) {
            YTMACELyricsTranslateOn = NO;
            YTMACEShowNotice(YTMACELocalized(@"Couldn't translate the lyrics"));
            return;
        }
        YTMACEReloadLyrics();
    });
    return YES;
}

static IMP OriginalPanelResponseInit, OriginalPanelResponseMerge;
static id YTMACEPanelResponseInit(id self, SEL _cmd, NSData *data, id registry, NSError **error) {
    YTMACECaptureLyrics(data);
    data = YTMACETranslatedPanelData(data);
    return ((id (*)(id, SEL, NSData *, id, NSError **))OriginalPanelResponseInit)(self, _cmd, data, registry, error);
}
static void YTMACEPanelResponseMerge(id self, SEL _cmd, NSData *data, id registry) {
    YTMACECaptureLyrics(data);
    data = YTMACETranslatedPanelData(data);
    ((void (*)(id, SEL, NSData *, id))OriginalPanelResponseMerge)(self, _cmd, data, registry);
}

#pragma mark - Selectable lyrics (element lyrics panel)

// Music's Lyrics panel draws each line as an element text node in its own
// collection cell, which can't be selected. Holding a line opens the whole
// lyrics in a sheet where any part can be selected and copied.

static NSArray *YTMACENodeChildren(id node) {
    SEL subnodes = NSSelectorFromString(@"subnodes");
    id children = [node respondsToSelector:subnodes] ? ((id (*)(id, SEL))objc_msgSend)(node, subnodes) : nil;
    return [children isKindOfClass:NSArray.class] ? children : @[];
}

// Text of the element text nodes under `node`, and whether it holds images.
static void YTMACECollectNodeText(id node, NSMutableArray<NSString *> *texts, BOOL *hasImage, int depth) {
    if (node == nil || depth > 12) return;
    NSString *name = NSStringFromClass([node class]);
    if ([name containsString:@"Image"]) *hasImage = YES;
    if ([name isEqualToString:@"ELMTextNode"] && [node respondsToSelector:@selector(attributedText)]) {
        NSAttributedString *text = ((id (*)(id, SEL))objc_msgSend)(node, @selector(attributedText));
        NSString *plain = [text isKindOfClass:NSAttributedString.class] ? text.string : nil;
        plain = [plain stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (plain.length) [texts addObject:plain];
    }
    for (id child in YTMACENodeChildren(node)) YTMACECollectNodeText(child, texts, hasImage, depth + 1);
}

static id YTMACECellNodeForView(UIView *view) {
    for (UIView *v = view; v != nil; v = v.superview) {
        SEL nodeGetter = NSSelectorFromString(@"asyncdisplaykit_node");
        id node = [v respondsToSelector:nodeGetter] ? ((id (*)(id, SEL))objc_msgSend)(v, nodeGetter) : nil;
        if ([NSStringFromClass([node class]) isEqualToString:@"ELMCellNode"]) return node;
    }
    return nil;
}

@interface YTMACELyricsSheet : UIViewController
@property(nonatomic, copy) NSString *lyrics;
@end

@implementation YTMACELyricsSheet
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0.08 alpha:1.0];
    self.title = YTMACELocalized(@"Lyrics");
    UITextView *text = [UITextView new];
    text.translatesAutoresizingMaskIntoConstraints = NO;
    text.editable = NO;
    text.selectable = YES;
    text.backgroundColor = UIColor.clearColor;
    text.textColor = UIColor.whiteColor;
    text.tintColor = UIColor.whiteColor;
    text.font = [UIFont systemFontOfSize:20.0 weight:UIFontWeightSemibold];
    text.textContainerInset = UIEdgeInsetsMake(12.0, 16.0, 24.0, 16.0);
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.paragraphSpacing = 10.0;
    text.attributedText = [[NSAttributedString alloc] initWithString:self.lyrics ?: @"" attributes:@{
        NSFontAttributeName: text.font, NSForegroundColorAttributeName: UIColor.whiteColor, NSParagraphStyleAttributeName: style}];
    [self.view addSubview:text];
    [NSLayoutConstraint activateConstraints:@[
        [text.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [text.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [text.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [text.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor]]];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:YTMACELocalized(@"Copy All")
        style:UIBarButtonItemStylePlain target:self action:@selector(copyAll)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
        target:self action:@selector(done)];
}
- (void)copyAll {
    UIPasteboard.generalPasteboard.string = self.lyrics;
    [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)done {
    [self dismissViewControllerAnimated:YES completion:nil];
}
@end

@interface YTMACELyricsPress : NSObject <UIGestureRecognizerDelegate>
+ (instancetype)shared;
@end

@implementation YTMACELyricsPress
+ (instancetype)shared {
    static YTMACELyricsPress *press;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ press = [self new]; });
    return press;
}
// Only on a text-only line (a lyric); anywhere else the gesture fails at
// once and Music's own holds work as usual.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    if (!YTMACEFeatureEnabled(YTMACESelectableLyricsKey)) return NO;
    UIView *hit = [gesture.view hitTest:[gesture locationInView:gesture.view] withEvent:nil];
    id cell = YTMACECellNodeForView(hit);
    if (cell == nil) return NO;
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    BOOL hasImage = NO;
    YTMACECollectNodeText(cell, texts, &hasImage, 0);
    return !hasImage && texts.count > 0;
}
// Music's own hold (its share-a-lyric mode) waits for this one to fail.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
    return [other isKindOfClass:UILongPressGestureRecognizer.class];
}
- (void)held:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan || !YTMACEFeatureEnabled(YTMACESelectableLyricsKey)) return;
    YTMACEDebugLog(@"lyrics", @"hold began");
    UICollectionView *collection = (UICollectionView *)gesture.view;
    UIView *hit = [collection hitTest:[gesture locationInView:collection] withEvent:nil];
    id cell = YTMACECellNodeForView(hit);
    if (cell == nil) return;
    NSMutableArray<NSString *> *line = [NSMutableArray array];
    BOOL hasImage = NO;
    YTMACECollectNodeText(cell, line, &hasImage, 0);
    // Lyrics lines are text only; queue rows and shelves have artwork.
    if (hasImage || line.count == 0) return;
    // Every line, from the panel response Music loaded; the lines on screen
    // must belong to it, or it's a different song's.
    NSArray<NSString *> *lines = YTMACECapturedLyrics;
    if (lines.count && ![lines containsObject:line.firstObject]) lines = nil;
    if (lines.count == 0) lines = line;
    if (YTMACECapturedLyricsSource.length && lines == YTMACECapturedLyrics)
        lines = [lines arrayByAddingObjectsFromArray:@[@"", YTMACECapturedLyricsSource]];
    if (lines.count == 0) return;
    YTMACEDebugLog(@"lyrics", @"sheet with %lu lines", (unsigned long)lines.count);
    YTMACELyricsSheet *sheet = [YTMACELyricsSheet new];
    sheet.lyrics = [lines componentsJoinedByString:@"\n"];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:sheet];
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    nav.sheetPresentationController.prefersGrabberVisible = YES;
    UIViewController *top = collection.window.rootViewController;
    while (top.presentedViewController != nil) top = top.presentedViewController;
    [top presentViewController:nav animated:YES completion:nil];
}
@end

static const void *YTMACELyricsPressAttached = &YTMACELyricsPressAttached;

// Collections inside the player's tab panel get the hold gesture.
static void YTMACEAttachLyricsPress(UIView *root) {
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    while (stack.count) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        if ([v isKindOfClass:UICollectionView.class]) {
            if (!objc_getAssociatedObject(v, YTMACELyricsPressAttached)) {
                UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc]
                    initWithTarget:YTMACELyricsPress.shared action:@selector(held:)];
                press.minimumPressDuration = 0.4;
                press.cancelsTouchesInView = YES;
                press.delegate = YTMACELyricsPress.shared;
                [v addGestureRecognizer:press];
                objc_setAssociatedObject(v, YTMACELyricsPressAttached, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                YTMACEDebugLog(@"lyrics", @"hold attached to %@ %@", NSStringFromClass(v.class), NSStringFromCGRect(v.frame));
            }
            continue;
        }
        [stack addObjectsFromArray:v.subviews];
    }
}

// The Lyrics panel is an engagement panel over the player.
static IMP OriginalPanelLayout;
static void YTMACEPanelLayout(UIView *self, SEL _cmd) {
    if (OriginalPanelLayout != NULL) ((void (*)(id, SEL))OriginalPanelLayout)(self, _cmd);
    if (YTMACEFeatureEnabled(YTMACESelectableLyricsKey)) YTMACEAttachLyricsPress(self);
}

void YTMACEInstallMusicExtrasHooks(void) {
    YTMACEInstallInstanceHook(@"YTIPanelResponse", @"initWithData:extensionRegistry:error:",
                              (IMP)YTMACEPanelResponseInit, &OriginalPanelResponseInit);
    YTMACEInstallInstanceHook(@"YTIPanelResponse", @"mergeFromData:extensionRegistry:",
                              (IMP)YTMACEPanelResponseMerge, &OriginalPanelResponseMerge);
    YTMACEInstallInstanceHook(@"YTEngagementPanelView", @"layoutSubviews", (IMP)YTMACEPanelLayout, &OriginalPanelLayout);
    YTMACEInstallInstanceHook(@"YTMQueueConfigImpl", @"noVideoModeEnabledForMusic",
                              (IMP)YTMACENoVideoMusic, &OriginalNoVideoMusic);
    YTMACEInstallInstanceHook(@"YTMQueueConfigImpl", @"noVideoModeEnabledForPodcasts",
                              (IMP)YTMACENoVideoPodcasts, &OriginalNoVideoPodcasts);
    YTMACEInstallInstanceHook(@"YTQueueController", @"noVideoModeEnabled:",
                              (IMP)YTMACENoVideoQueue, &OriginalNoVideoQueue);

    for (NSString *name in @[@"black0", @"black1", @"black2", @"black3", @"black4"]) YTMACEHookBlackShade(name);
    YTMACEHookPivotColor(@"ytm_pivotBarBackgroundColor");
    YTMACEHookPivotColor(@"ytm_pivotBarSeparatorColor");
    for (NSString *name in @[@"backgroundColor", @"expandedTabsBackgroundColor", @"halfExpandedTabsBackgroundColor",
                             @"miniPlayerColor", @"tabViewColor", @"expandedTabViewColor",
                             @"queueBackgroundColor", @"halfExpandedQueueBackgroundColor"]) {
        YTMACEHookSchemeColor(name);
    }
    YTMACEInstallInstanceHook(@"YTMPlayerPageColorScheme", @"gradientBackgroundEnabled",
                              (IMP)YTMACESchemeGradient, &OriginalSchemeGradient);
    YTMACEInstallInstanceHook(@"YTLightweightBrowseBackgroundView", @"layoutSubviews",
                              (IMP)YTMACEBrowseBackgroundLayout, &OriginalBrowseBackgroundLayout);

    YTMACEInstallInstanceHook(@"YTMWatchView", @"layoutSubviews", (IMP)YTMACEWatchLayout, &OriginalWatchLayout);

    YTMACEInstallInstanceHook(@"YTMLightweightMusicDescriptionShelfCell", @"setRenderer:",
                              (IMP)YTMACELyricsSetRenderer, &OriginalLyricsSetRenderer);
    YTMACEInstallInstanceHook(@"YTMLightweightMusicDescriptionShelfCell", @"layoutSubviews",
                              (IMP)YTMACELyricsLayout, &OriginalLyricsLayout);
}
