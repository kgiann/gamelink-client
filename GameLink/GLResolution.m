//
//  GLResolution.m
//  GameLink
//

#import "GLResolution.h"
#include <math.h>

NSString* const kGLResolution = @"GLResolution";

@implementation GLResolutionChoice

- (instancetype)initWithIdentifier:(NSString*)identifier title:(NSString*)title width:(NSInteger)width height:(NSInteger)height {
    self = [super init];
    if (self) {
        _identifier = [identifier copy];
        _title = [title copy];
        _width = width;
        _height = height;
        _isNative = [identifier hasPrefix:@"native"];
    }
    return self;
}

- (NSString*)description {
    return [NSString stringWithFormat:@"%@ %ldx%ld", _identifier, (long)_width, (long)_height];
}

@end

NSInteger GLEvenPixels(double value) {
    NSInteger even = (NSInteger)llround(value / 2.0) * 2;
    return MAX(even, 2);
}

CGSize GLNativeStreamSize(CGSize screenPixels, double sideInsetPixels, NSInteger maxLongSide) {
    double longSide = MAX(screenPixels.width, screenPixels.height);
    double shortSide = MIN(screenPixels.width, screenPixels.height);
    if (shortSide <= 0) {
        return CGSizeZero;
    }
    longSide -= 2 * MAX(sideInsetPixels, 0);
    if (longSide < shortSide) {
        longSide = shortSide; // never taller than wide
    }
    if (maxLongSide > 0 && longSide > maxLongSide) {
        shortSide *= maxLongSide / longSide;
        longSide = maxLongSide;
    }
    return CGSizeMake(GLEvenPixels(longSide), GLEvenPixels(shortSide));
}

CGSize GLScaledStreamSize(CGSize native, double scale) {
    return CGSizeMake(GLEvenPixels(native.width * scale), GLEvenPixels(native.height * scale));
}

static NSString* GLSizeTitle(NSString* name, NSInteger width, NSInteger height) {
    return [NSString stringWithFormat:@"%@ · %ld × %ld", name, (long)width, (long)height];
}

static GLResolutionChoice* GLChoice(NSString* identifier, NSString* name, NSInteger width, NSInteger height) {
    return [[GLResolutionChoice alloc] initWithIdentifier:identifier title:GLSizeTitle(name, width, height) width:width height:height];
}

NSArray<GLResolutionChoice*>* GLResolutionChoices(CGSize native, BOOL allow4K) {
    NSMutableArray<GLResolutionChoice*>* presets = [NSMutableArray arrayWithObjects:
        GLChoice(@"720p", @"720p", 1280, 720), GLChoice(@"1080p", @"1080p", 1920, 1080), nil];
    if (allow4K) {
        [presets addObject:GLChoice(@"4K", @"4K", 3840, 2160)];
    }

    NSMutableArray<GLResolutionChoice*>* choices = [NSMutableArray array];
    if (native.width > 0 && native.height > 0) {
        struct { const char* identifier; const char* name; double scale; } levels[] = {
            { "native", "Native", 1.0 }, { "native-75", "Native ¾", 0.75 }, { "native-50", "Native ½", 0.5 },
        };
        for (size_t i = 0; i < sizeof(levels) / sizeof(*levels); i++) {
            CGSize size = GLScaledStreamSize(native, levels[i].scale);
            NSInteger width = (NSInteger)size.width, height = (NSInteger)size.height;
            if (levels[i].scale < 1.0) {
                if (width < 640 || height < 360) {
                    continue;
                }
                BOOL isPreset = NO;
                for (GLResolutionChoice* preset in presets) {
                    isPreset = isPreset || (preset.width == width && preset.height == height);
                }
                if (isPreset) {
                    continue;
                }
            }
            [choices addObject:GLChoice(@(levels[i].identifier), @(levels[i].name), width, height)];
        }
    }
    [choices addObjectsFromArray:presets];
    return choices;
}

GLResolutionChoice* GLResolutionPick(NSArray<GLResolutionChoice*>* choices, NSString* identifier,
                                     NSInteger savedWidth, NSInteger savedHeight) {
    if (identifier != nil) {
        for (GLResolutionChoice* choice in choices) {
            if ([choice.identifier isEqualToString:identifier]) {
                return choice;
            }
        }
    }
    for (GLResolutionChoice* choice in choices) {
        if (choice.width == savedWidth && choice.height == savedHeight) {
            return choice;
        }
    }
    // As before Native existed: 4K from 2160 lines, 1080p from 1080, else 720p.
    NSString* fallback = savedHeight <= 0 ? @"1080p" : (savedHeight >= 2160 ? @"4K" : (savedHeight >= 1080 ? @"1080p" : @"720p"));
    GLResolutionChoice* best = nil;
    for (GLResolutionChoice* choice in choices) {
        if ([choice.identifier isEqualToString:fallback]) {
            return choice;
        }
        if ([choice.identifier isEqualToString:@"1080p"]) {
            best = choice; // 4K saved but not offered here
        }
    }
    return best ?: choices.firstObject;
}

CGSize GLResolutionStreamSize(NSString* identifier, NSInteger savedWidth, NSInteger savedHeight, CGSize native) {
    if ([identifier hasPrefix:@"native"] && native.width > 0 && native.height > 0) {
        GLResolutionChoice* choice = GLResolutionPick(GLResolutionChoices(native, YES), identifier, 0, 0);
        if (choice.isNative) {
            return CGSizeMake(choice.width, choice.height);
        }
        // A scaled Native size not offered on this device: full Native.
        return CGSizeMake(native.width, native.height);
    }
    if (savedWidth > 0 && savedHeight > 0) {
        return CGSizeMake(GLEvenPixels(savedWidth), GLEvenPixels(savedHeight));
    }
    return CGSizeMake(1920, 1080);
}

NSInteger GLDefaultBitrateKbps(NSInteger width, NSInteger height, NSInteger fps) {
    double megabits = MAX(10.0 * (double)(width * height) / (1920.0 * 1080.0), 5.0);
    double frameRateFactor = (fps <= 60 ? (double)fps : sqrt(fps / 60.0) * 60.0) / 30.0;
    NSInteger kbps = (NSInteger)llround(megabits * frameRateFactor) * 1000;
    return MIN(MAX(kbps, 1000), 100000);
}

CGSize GLMacPanelSize(CGSize native, NSArray<NSValue*>* modes) {
    if (native.width <= 0 || native.height <= 0) {
        // No mode marked native: the largest.
        for (NSValue* value in modes) {
            CGSize size;
            [value getValue:&size];
            if (size.width * size.height > native.width * native.height) {
                native = size;
            }
        }
        return native;
    }
    // A notched MacBook also offers its native width a little shorter (2560 ×
    // 1600 for 2560 × 1664): the area below the notch.
    CGSize best = native;
    for (NSValue* value in modes) {
        CGSize size;
        [value getValue:&size];
        if (size.width == native.width && size.height < native.height && size.height >= native.height * 0.95 &&
            (best.height == native.height || size.height > best.height)) {
            best = size;
        }
    }
    return best;
}

#if TARGET_OS_IPHONE
static __unused CGSize lastNativeSize;

static __unused NSLock* GLNativeLock(void) {
    static NSLock* lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [[NSLock alloc] init]; });
    return lock;
}

#if TARGET_OS_MACCATALYST
// The display showing screenPoints (its current size in points), else the
// main one: its native mode and the other modes it offers, in pixels.
static CGSize GLMacDisplayPixels(CGSize screenPoints) {
    CGDirectDisplayID displays[16];
    uint32_t count = 0;
    CGDirectDisplayID display = CGMainDisplayID();
    if (CGGetActiveDisplayList(16, displays, &count) == kCGErrorSuccess) {
        for (uint32_t i = 0; i < count; i++) {
            CGDisplayModeRef current = CGDisplayCopyDisplayMode(displays[i]);
            BOOL match = current != NULL && CGDisplayModeGetWidth(current) == (size_t)screenPoints.width &&
                         CGDisplayModeGetHeight(current) == (size_t)screenPoints.height;
            CGDisplayModeRelease(current);
            if (match) {
                display = displays[i];
                break;
            }
        }
    }
    CFArrayRef modes = CGDisplayCopyAllDisplayModes(display, NULL);
    if (modes == NULL) {
        return CGSizeZero;
    }
    NSMutableArray<NSValue*>* sizes = [NSMutableArray array];
    CGSize native = CGSizeZero;
    for (CFIndex i = 0; i < CFArrayGetCount(modes); i++) {
        CGDisplayModeRef mode = (CGDisplayModeRef)CFArrayGetValueAtIndex(modes, i);
        CGSize size = CGSizeMake(CGDisplayModeGetPixelWidth(mode), CGDisplayModeGetPixelHeight(mode));
        [sizes addObject:[NSValue valueWithBytes:&size objCType:@encode(CGSize)]];
        if (CGDisplayModeGetIOFlags(mode) & 0x02000000) { // kDisplayModeNativeFlag
            native = size;
        }
    }
    CFRelease(modes);
    return GLMacPanelSize(native, sizes);
}
#endif

CGSize GLNativeStreamSizeForWindow(UIWindow* window) {
#if TARGET_OS_TV
    return CGSizeZero;
#else
    if (window == nil) {
        for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
            if ([scene isKindOfClass:UIWindowScene.class]) {
                for (UIWindow* candidate in ((UIWindowScene*)scene).windows) {
                    if (candidate.isKeyWindow || window == nil) {
                        window = candidate;
                    }
                }
            }
        }
    }
    UIScreen* screen = window.windowScene.screen ?: UIScreen.mainScreen;
    CGSize pixels = screen.nativeBounds.size;
    double sideInset = 0;
    NSInteger maxLongSide = 0;
#if TARGET_OS_MACCATALYST
    // The Mac: the display's own pixels (below the notch on a MacBook), as a
    // full-screen window gets them; at most 3840 wide so a 5K or 6K display
    // doesn't make a huge stream. UIScreen gives the scaled framebuffer
    // (3420 × 2224 for a 2560 × 1664 panel at "More Space"), so ask CoreGraphics.
    CGSize panel = GLMacDisplayPixels(screen.bounds.size);
    if (panel.width > 0) {
        pixels = panel;
    }
    maxLongSide = 3840;
#else
    if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone && window != nil) {
        // Landscape, the island or notch is on a short edge; keep the picture
        // clear of it (and of its mirror, so it stays centred). In portrait
        // it is the top inset.
        UIEdgeInsets insets = window.safeAreaInsets;
        BOOL landscape = window.bounds.size.width > window.bounds.size.height;
        sideInset = (landscape ? MAX(insets.left, insets.right) : insets.top) * screen.nativeScale;
    }
#endif
    CGSize size = GLNativeStreamSize(pixels, sideInset, maxLongSide);
    [GLNativeLock() lock];
    lastNativeSize = size;
    [GLNativeLock() unlock];
    return size;
#endif
}

CGSize GLLastNativeStreamSize(void) {
#if TARGET_OS_TV
    return CGSizeZero;
#else
    [GLNativeLock() lock];
    CGSize size = lastNativeSize;
    [GLNativeLock() unlock];
    return size;
#endif
}
#endif
