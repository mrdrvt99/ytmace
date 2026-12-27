#import "../../YTMACE.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../../Runtime/Localization.h"
#import "../Downloads/DownloadLog.h"
#import "../Downloads/DownloadProgressView.h"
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
    [YTMACEDownloadProgressView.sharedView playerDidLayout:self];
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
// YouTube's server won't send translated lyrics to them. Music's lyrics view
// already knows how to show them: the button asks the watch block for a
// translation (and, for other scripts, a pronunciation) with tokens from the
// lyrics response, then draws what comes back under each line. With Translate
// Lyrics on, the response gets our own tokens and a button without the
// upsell, and the watch block answers them: translations from Google
// Translate, pronunciations made on the device.
static NSString * const YTMACETranslationToken = @"ytmace-lyrics-translation";
static NSString * const YTMACEPronunciationToken = @"ytmace-lyrics-pronunciation";
static NSMutableDictionary<NSString *, NSString *> *YTMACELyricsTranslations;
static NSString *YTMACELyricsTranslationLanguage;
static __weak id YTMACELyricsWatchBlock;

static BOOL YTMACELyricsLineNeedsTranslation(NSString *line) {
    NSString *trimmed = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0) return NO;
    NSCharacterSet *letters = NSCharacterSet.letterCharacterSet;
    return [trimmed rangeOfCharacterFromSet:letters].location != NSNotFound;
}

// Letters outside the Latin alphabet: those lines get a pronunciation too.
static BOOL YTMACELyricsLineHasOtherScript(NSString *line) {
    NSCharacterSet *letters = NSCharacterSet.letterCharacterSet;
    for (NSUInteger i = 0; i < line.length; i++) {
        unichar c = [line characterAtIndex:i];
        if (c > 0x024F && !(c >= 0x1E00 && c <= 0x1EFF) && [letters characterIsMember:c]) return YES;
    }
    return NO;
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

// Turns the HTML escapes Chrome's translate service sends (&#39;, &amp;...) back into text.
static NSString *YTMACEUnescapeHTML(NSString *text) {
    if ([text rangeOfString:@"&"].location == NSNotFound) return text;
    NSMutableString *out = [text mutableCopy];
    for (NSArray<NSString *> *pair in @[@[@"&quot;", @"\""], @[@"&#39;", @"'"], @[@"&apos;", @"'"], @[@"&lt;", @"<"], @[@"&gt;", @">"]]) {
        [out replaceOccurrencesOfString:pair[0] withString:pair[1] options:0 range:NSMakeRange(0, out.length)];
    }
    NSRegularExpression *numeric = [NSRegularExpression regularExpressionWithPattern:@"&#(x?)([0-9A-Fa-f]+);" options:0 error:nil];
    for (NSTextCheckingResult *match in [[numeric matchesInString:out options:0 range:NSMakeRange(0, out.length)] reverseObjectEnumerator]) {
        BOOL hex = [match rangeAtIndex:1].length > 0;
        unsigned int value = 0;
        NSString *digits = [out substringWithRange:[match rangeAtIndex:2]];
        if (hex) [[NSScanner scannerWithString:digits] scanHexInt:&value];
        else value = (unsigned int)digits.integerValue;
        NSString *character = value > 0 ? [[NSString alloc] initWithBytes:&value length:4 encoding:NSUTF32LittleEndianStringEncoding] : nil;
        if (character != nil) [out replaceCharactersInRange:match.range withString:character];
    }
    [out replaceOccurrencesOfString:@"&amp;" withString:@"&" options:0 range:NSMakeRange(0, out.length)];
    return out;
}

typedef void (^YTMACETranslationDone)(NSDictionary<NSString *, NSString *> * _Nullable results);

// The older address, in pieces short enough for a GET, one after another.
static void YTMACETranslateChunks(NSArray<NSArray<NSString *> *> *chunks, NSUInteger index, NSString *language,
                                  NSMutableDictionary<NSString *, NSString *> *results, YTMACETranslationDone done) {
    if (index >= chunks.count) { done(results); return; }
    NSArray<NSString *> *chunk = chunks[index];
    NSString *query = [[chunk componentsJoinedByString:@"\n"] stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:
        @"https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=%@&dt=t&q=%@", language, query ?: @""]];
    [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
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
        if (parts.count != chunk.count) { done(nil); return; }
        [chunk enumerateObjectsUsingBlock:^(NSString *line, NSUInteger i, __unused BOOL *stop) {
            results[line] = [parts[i] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] ?: @"";
        }];
        YTMACETranslateChunks(chunks, index + 1, language, results, done);
    }] resume];
}

// Chrome's page translation service: the whole song in one request, each
// line translated on its own. Falls back to the older address if it fails.
static void YTMACETranslateWithChrome(NSArray<NSString *> *lines, NSString *language, YTMACETranslationDone done) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:@"https://translate-pa.googleapis.com/v1/translateHtml"]];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = 8.0;
    [request setValue:@"application/json+protobuf" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"AIzaSyATBXajvzQLTDHEQbcpq0Ihe0vWDHmO520" forHTTPHeaderField:@"X-Goog-API-Key"];
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:@[@[lines, @"auto", language], @"wt_lib"] options:0 error:nil];
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSArray *parts = [json isKindOfClass:NSArray.class] && [[json firstObject] isKindOfClass:NSArray.class] ? [json firstObject] : nil;
        YTMACEDebugLog(@"lyrics", @"chrome translate %lu lines to %@ status=%ld got=%lu error=%@", (unsigned long)lines.count, language,
                       (long)status, (unsigned long)parts.count, error.localizedDescription ?: @"none");
        if (parts.count == lines.count) {
            NSMutableDictionary<NSString *, NSString *> *results = [NSMutableDictionary dictionary];
            [lines enumerateObjectsUsingBlock:^(NSString *line, NSUInteger i, __unused BOOL *stop) {
                id part = parts[i];
                results[line] = [part isKindOfClass:NSString.class]
                    ? [YTMACEUnescapeHTML(part) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : @"";
            }];
            done(results);
            return;
        }
        if (status != 200 && data.length) {
            YTMACEDebugLog(@"lyrics", @"chrome translate body %@",
                           [[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(0, MIN((NSUInteger)200, data.length))] encoding:NSUTF8StringEncoding]);
        }
        NSMutableArray<NSArray<NSString *> *> *chunks = [NSMutableArray array];
        NSMutableArray<NSString *> *current = [NSMutableArray array];
        NSUInteger size = 0;
        for (NSString *line in lines) {
            NSUInteger cost = [line stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet].length + 3;
            if (current.count && size + cost > 1800) { [chunks addObject:current]; current = [NSMutableArray array]; size = 0; }
            [current addObject:line];
            size += cost;
        }
        if (current.count) [chunks addObject:current];
        YTMACETranslateChunks(chunks, 0, language, [NSMutableDictionary dictionary], done);
    }] resume];
}

// Each line's translation, from the cache or Google. Calls back on the main queue.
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
    YTMACETranslateWithChrome(missing, language, ^(NSDictionary<NSString *, NSString *> *results) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (results != nil && [language isEqualToString:YTMACELyricsTranslationLanguage]) [YTMACELyricsTranslations addEntriesFromDictionary:results];
            done(results != nil);
        });
    });
}

#pragma mark - Lyrics pronunciation

// Korean in the Revised Romanization, with the sound changes between
// syllables that change how a word is said (낮에는 → najeneun, 있는 → inneun).
static NSString *YTMACERomanizeKorean(NSString *text) {
    static NSString *const initials[] = {@"g", @"kk", @"n", @"d", @"tt", @"r", @"m", @"b", @"pp", @"s", @"ss", @"", @"j", @"jj", @"ch", @"k", @"t", @"p", @"h"};
    static NSString *const medials[] = {@"a", @"ae", @"ya", @"yae", @"eo", @"e", @"yeo", @"ye", @"o", @"wa", @"wae", @"oe", @"yo", @"u", @"wo", @"we", @"wi", @"yu", @"eu", @"ui", @"i"};
    // Each final as said before a consonant or at the end of a word.
    static NSString *const finals[] = {@"", @"k", @"k", @"k", @"n", @"n", @"n", @"t", @"l", @"k", @"m", @"p", @"l", @"l", @"p", @"l",
                                       @"m", @"p", @"p", @"t", @"t", @"ng", @"t", @"t", @"k", @"t", @"p", @"t"};
    // Before a silent ㅇ the final moves on to the next syllable: what stays, and the initial it becomes (-1: none).
    static NSString *const stays[] = {@"", @"", @"", @"k", @"", @"n", @"", @"", @"", @"l", @"l", @"l", @"l", @"l", @"l", @"",
                                      @"", @"", @"p", @"", @"", @"ng", @"", @"", @"", @"", @"", @""};
    static const int moves[] = {-1, 0, 1, 9, 2, 12, 2, 3, 5, 0, 6, 7, 9, 16, 17, 5, 6, 7, 9, 9, 10, -1, 12, 14, 15, 16, 17, -1};
    enum { KClass = 1, TClass = 2, PClass = 3 };
    static const int classes[] = {0, KClass, KClass, KClass, 0, 0, 0, TClass, 0, KClass, 0, PClass, 0, 0, PClass, 0,
                                  0, PClass, PClass, TClass, TClass, 0, TClass, TClass, KClass, TClass, PClass, TClass};

    NSMutableString *out = [NSMutableString string];
    NSString *nextInitial = nil;
    NSUInteger length = text.length;
    for (NSUInteger i = 0; i < length; i++) {
        unichar c = [text characterAtIndex:i];
        if (c < 0xAC00 || c > 0xD7A3) { [out appendFormat:@"%C", c]; nextInitial = nil; continue; }
        int index = c - 0xAC00, initial = index / 588, medial = (index % 588) / 28, final = index % 28;
        [out appendString:nextInitial ?: initials[initial]];
        nextInitial = nil;
        [out appendString:medials[medial]];
        if (final == 0) continue;
        unichar n = i + 1 < length ? [text characterAtIndex:i + 1] : 0;
        int next = (n >= 0xAC00 && n <= 0xD7A3) ? (n - 0xAC00) / 588 : -1;
        int kind = classes[final];
        if (next == 11 && moves[final] >= 0) {
            [out appendString:stays[final]];
            nextInitial = initials[moves[final]];
        } else if (next == 2 || next == 6) {
            // Nasalized before ㄴ and ㅁ.
            if (kind == KClass) [out appendString:@"ng"];
            else if (kind == TClass) [out appendString:@"n"];
            else if (kind == PClass) [out appendString:@"m"];
            else if (final == 8 && next == 2) { [out appendString:@"l"]; nextInitial = @"l"; }
            else [out appendString:finals[final]];
        } else if (next == 5) {
            // Before ㄹ: ㄹㄹ and ㄴㄹ are "ll", the others turn it into n.
            if (final == 8 || final == 4) { [out appendString:@"l"]; nextInitial = @"l"; }
            else if (kind == KClass) { [out appendString:@"ng"]; nextInitial = @"n"; }
            else if (kind == PClass) { [out appendString:@"m"]; nextInitial = @"n"; }
            else { [out appendString:finals[final]]; nextInitial = @"n"; }
        } else if (next == 18 && kind != 0 && final != 27) {
            // A final before ㅎ merges with it.
            [out appendString:@""];
            nextInitial = kind == KClass ? @"k" : kind == PClass ? @"p" : final == 22 ? @"ch" : @"t";
        } else if ((final == 27 || final == 6 || final == 15) && (next == 0 || next == 3 || next == 12)) {
            [out appendString:final == 6 ? @"n" : final == 15 ? @"l" : @""];
            nextInitial = next == 0 ? @"k" : next == 3 ? @"t" : @"ch";
        } else {
            [out appendString:finals[final]];
        }
    }
    return out;
}

// Japanese as romaji, word by word.
static NSString *YTMACERomanizeJapanese(NSString *text) {
    CFStringRef string = (__bridge CFStringRef)text;
    CFLocaleRef locale = CFLocaleCreate(NULL, CFSTR("ja"));
    CFStringTokenizerRef tokenizer = CFStringTokenizerCreate(NULL, string, CFRangeMake(0, CFStringGetLength(string)), kCFStringTokenizerUnitWordBoundary, locale);
    CFRelease(locale);
    NSMutableString *out = [NSMutableString string];
    CFIndex end = 0;
    while (CFStringTokenizerAdvanceToNextToken(tokenizer) != kCFStringTokenizerTokenNone) {
        CFRange range = CFStringTokenizerGetCurrentTokenRange(tokenizer);
        // Whatever sits between tokens (spaces, punctuation) stays as it is.
        if (range.location > end) [out appendString:[text substringWithRange:NSMakeRange(end, range.location - end)]];
        NSString *token = [text substringWithRange:NSMakeRange(range.location, range.length)];
        NSString *latin = CFBridgingRelease(CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription));
        BOOL word = [token rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location != NSNotFound;
        if (word && out.length && ![[NSCharacterSet whitespaceCharacterSet] characterIsMember:[out characterAtIndex:out.length - 1]]) [out appendString:@" "];
        [out appendString:word && latin.length ? [latin stringByReplacingOccurrencesOfString:@"'" withString:@""] : token];
        end = range.location + range.length;
    }
    if (end < (CFIndex)text.length) [out appendString:[text substringFromIndex:end]];
    CFRelease(tokenizer);
    return out;
}

static NSString *YTMACERomanize(NSString *line) {
    if (!YTMACELyricsLineHasOtherScript(line)) return line;
    NSMutableString *out = nil;
    NSRange kana = [line rangeOfString:@"[\\p{Hiragana}\\p{Katakana}]" options:NSRegularExpressionSearch];
    NSRange hangul = [line rangeOfString:@"\\p{Hangul}" options:NSRegularExpressionSearch];
    if (kana.location != NSNotFound) out = [YTMACERomanizeJapanese(line) mutableCopy];
    else if (hangul.location != NSNotFound) out = [YTMACERomanizeKorean(line) mutableCopy];
    else out = [line mutableCopy];
    // Anything left (Chinese, Cyrillic, Greek, Thai...) in Latin letters.
    CFStringTransform((__bridge CFMutableStringRef)out, NULL, kCFStringTransformToLatin, false);
    CFStringTransform((__bridge CFMutableStringRef)out, NULL, kCFStringTransformFullwidthHalfwidth, false);
    [out replaceOccurrencesOfString:@"､" withString:@"," options:0 range:NSMakeRange(0, out.length)];
    [out replaceOccurrencesOfString:@"｡" withString:@"." options:0 range:NSMakeRange(0, out.length)];
    return out;
}

#pragma mark - Lyrics translation results

// Sends lines (nil: failed) to the lyrics view through one of the watch
// block's signals, the way YouTube's answer would arrive.
static void YTMACESendLyricsResult(id signal, NSArray<NSString *> *texts) {
    Class resultClass = NSClassFromString(@"YTBAMusicLyricsTranslationSignalResult");
    Class lineClass = NSClassFromString(@"YTBAMusicLyricsTranslationSignalResult_TranslatedLyricLineData");
    SEL update = NSSelectorFromString(@"updateWithValue:");
    if (resultClass == Nil || lineClass == Nil || ![signal respondsToSelector:update]) return;
    id result = [resultClass new];
    NSMutableArray *array = ((id (*)(id, SEL))objc_msgSend)(result, NSSelectorFromString(@"translatedLyricsArray"));
    for (NSString *text in texts) {
        id line = [lineClass new];
        ((void (*)(id, SEL, id))objc_msgSend)(line, NSSelectorFromString(@"setTranslatedLyricText:"), text);
        [array addObject:line];
    }
    // 1 is success, 2 failure.
    ((void (*)(id, SEL, int))objc_msgSend)(result, NSSelectorFromString(@"setRequestStatus:"), texts != nil ? 1 : 2);
    ((void (*)(id, SEL, id))objc_msgSend)(signal, update, result);
}

static id YTMACEWatchBlockSignal(id block, const char *name) {
    Ivar ivar = block != nil ? class_getInstanceVariable(object_getClass(block), name) : NULL;
    return ivar != NULL ? object_getIvar(block, ivar) : nil;
}

// Clears both signals for a new song, so its view doesn't start from the
// last song's lines.
static void YTMACEResetLyricsSignals(void) {
    id block = YTMACELyricsWatchBlock;
    if (block == nil) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        for (NSString *name in @[@"_lyricsSignal", @"_pronunciationSignal"]) {
            id signal = YTMACEWatchBlockSignal(block, name.UTF8String);
            Class resultClass = NSClassFromString(@"YTBAMusicLyricsTranslationSignalResult");
            SEL update = NSSelectorFromString(@"updateWithValue:");
            if (resultClass != Nil && [signal respondsToSelector:update]) ((void (*)(id, SEL, id))objc_msgSend)(signal, update, [resultClass new]);
        }
    });
}

static IMP OriginalRequestLyricsTranslation;
static id YTMACERequestLyricsTranslation(id self, SEL _cmd, id params, NSError **error) {
    SEL tokenGetter = NSSelectorFromString(@"translationContinuationToken");
    NSString *token = [params respondsToSelector:tokenGetter] ? ((id (*)(id, SEL))objc_msgSend)(params, tokenGetter) : nil;
    BOOL translation = [token isEqualToString:YTMACETranslationToken];
    BOOL pronunciation = [token isEqualToString:YTMACEPronunciationToken];
    if (!translation && !pronunciation)
        return ((id (*)(id, SEL, id, NSError **))OriginalRequestLyricsTranslation)(self, _cmd, params, error);
    if (error) *error = nil;
    YTMACELyricsWatchBlock = self;
    id signal = YTMACEWatchBlockSignal(self, translation ? "_lyricsSignal" : "_pronunciationSignal");
    // The view matches results to its lines in order, skipping ♪ lines.
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *line in YTMACECapturedLyrics) if (![line containsString:@"\u266a"]) [lines addObject:line];
    YTMACEDebugLog(@"lyrics", @"%@ requested for %lu lines", translation ? @"translation" : @"pronunciation", (unsigned long)lines.count);
    if (pronunciation) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSMutableArray<NSString *> *texts = [NSMutableArray array];
            for (NSString *line in lines) [texts addObject:YTMACERomanize(line)];
            dispatch_async(dispatch_get_main_queue(), ^{ YTMACESendLyricsResult(signal, texts); });
        });
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            YTMACETranslateLines(lines, ^(BOOL ok) {
                if (!ok) { YTMACESendLyricsResult(signal, nil); return; }
                NSMutableArray<NSString *> *texts = [NSMutableArray array];
                for (NSString *line in lines) [texts addObject:YTMACELyricsTranslations[line] ?: line];
                YTMACESendLyricsResult(signal, texts);
            });
        });
    }
    Class empty = NSClassFromString(@"GPBEmpty");
    return empty != Nil ? [empty new] : nil;
}

#pragma mark - Lyrics response

// A copy of a message without one field.
static NSData *YTMACEDropField(const uint8_t *b, size_t len, uint32_t dropped) {
    NSMutableData *out = [NSMutableData dataWithCapacity:len];
    size_t i = 0;
    while (i < len) {
        size_t start = i;
        uint64_t key;
        if (!YTMACEReadVarint(b, len, &i, &key)) return nil;
        uint32_t field = (uint32_t)(key >> 3), type = (uint32_t)(key & 7);
        if (type == 0) { uint64_t v; if (!YTMACEReadVarint(b, len, &i, &v)) return nil; }
        else if (type == 1) { if (i + 8 > len) return nil; i += 8; }
        else if (type == 5) { if (i + 4 > len) return nil; i += 4; }
        else if (type == 2) { uint64_t n; if (!YTMACEReadVarint(b, len, &i, &n) || n > len - i) return nil; i += (size_t)n; }
        else return nil;
        if (field != dropped) [out appendBytes:b + start length:i - start];
    }
    return out;
}

static void YTMACEAppendStringField(NSMutableData *out, uint32_t field, NSString *value) {
    NSData *bytes = [value dataUsingEncoding:NSUTF8StringEncoding];
    YTMACEAppendVarint(out, ((uint64_t)field << 3) | 2);
    YTMACEAppendVarint(out, bytes.length);
    [out appendData:bytes];
}

static BOOL YTMACEMessageHasField(const uint8_t *b, size_t len, uint32_t wanted) {
    __block BOOL found = NO;
    YTMACEEachField(b, len, ^(uint32_t field, __unused const uint8_t *data, __unused size_t length) { if (field == wanted) found = YES; });
    return found;
}

// The lyrics data (field 465160965 > 4): field 24 is the Translate toggle,
// whose two states (1, 2) each hold a button (461054335) with the upsell as
// its command (4). Without it a tap goes to the lyrics view's own handler.
// Fields 25 and 28 are the translation and pronunciation tokens.
static NSData *YTMACEPatchLyricsData(const uint8_t *b, size_t len, BOOL pronunciation) {
    if (YTMACEMessageHasField(b, len, 25)) return nil; // Premium: already works.
    NSData *patched = YTMACERewriteFields(b, len, ^NSData *(uint32_t field, const uint8_t *data, size_t length) {
        if (field != 24) return nil;
        return YTMACERewriteFields(data, length, ^NSData *(uint32_t toggle, const uint8_t *toggleData, size_t toggleLength) {
            if (toggle != 479644279) return nil;
            return YTMACERewriteFields(toggleData, toggleLength, ^NSData *(uint32_t state, const uint8_t *stateData, size_t stateLength) {
                if (state != 1 && state != 2) return nil;
                return YTMACERewriteFields(stateData, stateLength, ^NSData *(uint32_t button, const uint8_t *buttonData, size_t buttonLength) {
                    return button == 461054335 ? YTMACEDropField(buttonData, buttonLength, 4) : nil;
                });
            });
        });
    });
    if (patched == nil) return nil;
    NSMutableData *out = [patched mutableCopy];
    YTMACEAppendStringField(out, 25, YTMACETranslationToken);
    if (pronunciation) YTMACEAppendStringField(out, 28, YTMACEPronunciationToken);
    return out;
}

static NSData *YTMACERewriteTimedLyrics(const uint8_t *b, size_t len, int depth, BOOL pronunciation) {
    if (depth > 24) return nil;
    return YTMACERewriteFields(b, len, ^NSData *(uint32_t field, const uint8_t *data, size_t length) {
        if (field == 465160965) {
            return YTMACERewriteFields(data, length, ^NSData *(uint32_t inner, const uint8_t *body, size_t bodyLength) {
                return inner == 4 ? YTMACEPatchLyricsData(body, bodyLength, pronunciation) : nil;
            });
        }
        if (length > 1 && YTMACEEachField(data, length, nil)) return YTMACERewriteTimedLyrics(data, length, depth + 1, pronunciation);
        return nil;
    });
}

static NSData *YTMACETranslatableLyricsData(NSData *data) {
    if (data.length == 0 || !YTMACEFeatureEnabled(YTMACETranslateLyricsKey)) return data;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSMutableString *source = [NSMutableString string];
    YTMACEFindLyrics((const uint8_t *)data.bytes, data.length, 0, lines, source);
    if (lines.count == 0) return data;
    BOOL pronunciation = NO;
    for (NSString *line in lines) if (YTMACELyricsLineHasOtherScript(line)) { pronunciation = YES; break; }
    NSData *rewritten = YTMACERewriteTimedLyrics((const uint8_t *)data.bytes, data.length, 0, pronunciation);
    YTMACEDebugLog(@"lyrics", @"translate button %@ pronunciation=%d", rewritten != nil ? @"set up" : @"left as is", pronunciation);
    if (rewritten != nil) YTMACEResetLyricsSignals();
    return rewritten ?: data;
}

static IMP OriginalPanelResponseInit, OriginalPanelResponseMerge;
static id YTMACEPanelResponseInit(id self, SEL _cmd, NSData *data, id registry, NSError **error) {
    YTMACECaptureLyrics(data);
    data = YTMACETranslatableLyricsData(data);
    return ((id (*)(id, SEL, NSData *, id, NSError **))OriginalPanelResponseInit)(self, _cmd, data, registry, error);
}
static void YTMACEPanelResponseMerge(id self, SEL _cmd, NSData *data, id registry) {
    YTMACECaptureLyrics(data);
    data = YTMACETranslatableLyricsData(data);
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
    YTMACEInstallInstanceHook(@"YTMMusicWatchBlockImpl", @"requestLyricsTranslation:error:",
                              (IMP)YTMACERequestLyricsTranslation, &OriginalRequestLyricsTranslation);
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
