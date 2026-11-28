//
//  GLTopShelfProvider.m
//  GameLink TV Top Shelf
//
//  The GameLink row on the Apple TV home screen: the host's installed Steam
//  games as posters, the running game first, its poster marked
//  "NOW PLAYING" / "Continue".
//
//  Sectioned style with poster (2:3) tiles: Steam covers are 2:3 (300x450 on
//  g1), and a library is a list to pick from rather than a few featured
//  items. The carousel style wants 16:9
//  1920x1080 hero art with a summary per item, which Steam's cache does not
//  have (its hero images are 1920x620), and shows one item at a time.
//
//  The host is only asked when tvOS calls loadTopShelfContent, which it does
//  when it wants the row's content (the app is focused in the top row and its
//  content is old, and after the app calls topShelfContentDidChange once a
//  stream ends). There is no timer: each call is one look at the host,
//  bounded so the row never waits long.
//

#import <TVServices/TVServices.h>
#import <UIKit/UIKit.h>
#import <Accelerate/Accelerate.h>
#import <mach/mach.h>

#import "GLTopShelfModel.h"
#import "GLTopShelfLoader.h"
#import "GLSteamLibrary.h"

@interface GLTopShelfProvider : TVTopShelfContentProvider
@end

static const NSTimeInterval kLoadBudget = 5.0;
static const NSUInteger kMaxItems = 24;
static const CGSize kPosterSize = { 600, 900 }; // pixels, 2:3

#pragma mark - Run log

// The last run's steps, in the shared container (TopShelf/last-run.log), so a
// run on a real Apple TV can be read back with devicectl: the extension's own
// logs need root on the Mac.
static NSURL* gRunLog;
static CFAbsoluteTime gRunStart;

static void GLRunLogStart(GLSharedContainer* container) {
    gRunLog = [[[container placeholderURLForKey:@"x"] URLByDeletingLastPathComponent].URLByDeletingLastPathComponent
               URLByAppendingPathComponent:@"last-run.log"];
    gRunStart = CFAbsoluteTimeGetCurrent();
    // Keep the run before (it may be one tvOS killed) as previous-run.log.
    NSURL* previous = [gRunLog.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"previous-run.log"];
    [[NSFileManager defaultManager] removeItemAtURL:previous error:nil];
    [[NSFileManager defaultManager] moveItemAtURL:gRunLog toURL:previous error:nil];
    [[NSData data] writeToURL:gRunLog atomically:YES];
}

static void GLRunLog(NSString* format, ...) NS_FORMAT_FUNCTION(1, 2);
static void GLRunLog(NSString* format, ...) {
    if (gRunLog == nil) {
        return;
    }
    va_list args;
    va_start(args, format);
    NSString* message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    double megabytes = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) == KERN_SUCCESS
                     ? info.phys_footprint / 1048576.0 : -1;
    NSString* line = [NSString stringWithFormat:@"%@ +%.2fs %.0fMB %@\n", [NSDate date], CFAbsoluteTimeGetCurrent() - gRunStart,
                      megabytes, message];
    NSFileHandle* handle = [NSFileHandle fileHandleForWritingAtPath:gRunLog.path];
    [handle seekToEndOfFile];
    [handle writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
    [handle closeFile];
}

#pragma mark - Artwork

// Posters the extension draws itself: games without a cover, the running game
// with a "Continue" band, and the "Open GameLink" tile.
static UIImage* GLLoadImage(NSURL* url) {
    NSData* data = url != nil ? [NSData dataWithContentsOfURL:url] : nil;
    return data != nil ? [UIImage imageWithData:data] : nil;
}

// Standard-range 8-bit canvases at scale 1: the default on an HDR Apple TV is
// a 16-bit wide-colour canvas, twice the memory, for no visible gain here.
static UIGraphicsImageRendererFormat* GLRendererFormat(void) {
    UIGraphicsImageRendererFormat* format = [UIGraphicsImageRendererFormat preferredFormat];
    format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    return format;
}

static void GLDrawTextAligned(NSString* text, CGRect rect, CGFloat size, UIFontWeight weight, UIColor* color,
                              NSTextAlignment alignment) {
    NSMutableParagraphStyle* style = [[NSMutableParagraphStyle alloc] init];
    style.alignment = alignment;
    style.lineBreakMode = NSLineBreakByWordWrapping;
    NSDictionary* attributes = @{
        NSFontAttributeName: [UIFont systemFontOfSize:size weight:weight],
        NSForegroundColorAttributeName: color,
        NSParagraphStyleAttributeName: style,
    };
    CGRect bounds = [text boundingRectWithSize:rect.size options:NSStringDrawingUsesLineFragmentOrigin attributes:attributes context:nil];
    CGRect centered = CGRectMake(rect.origin.x, rect.origin.y + MAX(0, (rect.size.height - bounds.size.height) / 2),
                                 rect.size.width, MIN(rect.size.height, ceil(bounds.size.height)));
    [text drawWithRect:centered options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine
            attributes:attributes context:nil];
}

static void GLDrawText(NSString* text, CGRect rect, CGFloat size, UIFontWeight weight, UIColor* color) {
    GLDrawTextAligned(text, rect, size, weight, color, NSTextAlignmentCenter);
}

// The largest size (two lines at most) at which `text` fits `box`.
static CGFloat GLFittingSize(NSString* text, CGSize box, CGFloat largest, UIFontWeight weight) {
    CGFloat size = largest;
    for (; size > 40; size -= 6) {
        NSDictionary* attributes = @{ NSFontAttributeName: [UIFont systemFontOfSize:size weight:weight] };
        CGRect bounds = [text boundingRectWithSize:CGSizeMake(box.width, CGFLOAT_MAX)
                                           options:NSStringDrawingUsesLineFragmentOrigin attributes:attributes context:nil];
        if (bounds.size.height <= box.height) {
            break;
        }
    }
    return size;
}

// Draws `image` as large as fits `box`, centred in it.
static void GLDrawFitted(UIImage* image, CGRect box) {
    CGFloat scale = MIN(box.size.width / image.size.width, box.size.height / image.size.height);
    CGSize drawn = CGSizeMake(image.size.width * scale, image.size.height * scale);
    [image drawInRect:CGRectMake(CGRectGetMidX(box) - drawn.width / 2, CGRectGetMidY(box) - drawn.height / 2, drawn.width, drawn.height)];
}

// cover: a 2:3 image filling the poster. banner: a wide image (Steam header)
// letterboxed in the middle. running: the game being played, marked with a
// green "NOW PLAYING" tag at the top and a "Continue" band at the bottom.
static NSURL* GLRenderPoster(NSURL* file, UIImage* cover, UIImage* banner, NSString* title, NSString* subtitle, BOOL running) {
    if ([[NSFileManager defaultManager] fileExistsAtPath:file.path]) {
        return file;
    }
    UIGraphicsImageRendererFormat* format = GLRendererFormat();
    format.scale = 1;
    format.opaque = YES;
    UIGraphicsImageRenderer* renderer = [[UIGraphicsImageRenderer alloc] initWithSize:kPosterSize format:format];
    NSData* png = [renderer PNGDataWithActions:^(UIGraphicsImageRendererContext* ctx) {
        CGRect full = CGRectMake(0, 0, kPosterSize.width, kPosterSize.height);
        CGFloat w = kPosterSize.width, h = kPosterSize.height;
        if (cover != nil) {
            [cover drawInRect:full];
        } else {
            CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
            NSArray* colors = @[ (id)[UIColor colorWithRed:0.16 green:0.19 blue:0.26 alpha:1].CGColor,
                                 (id)[UIColor colorWithRed:0.05 green:0.06 blue:0.09 alpha:1].CGColor ];
            CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
            CGContextDrawLinearGradient(ctx.CGContext, gradient, CGPointZero, CGPointMake(0, h), 0);
            CGGradientRelease(gradient);
            CGColorSpaceRelease(space);

            CGFloat titleTop = h * 0.30;
            if (banner != nil && banner.size.width > 0) {
                CGFloat bh = w * banner.size.height / banner.size.width;
                [banner drawInRect:CGRectMake(0, (h - bh) / 2, w, bh)];
                titleTop = h * 0.18 + bh + 30;
            }
            if (banner == nil) { // a header shows the game's name already
                GLDrawText(title, CGRectMake(40, titleTop, w - 80, h * 0.36), 54, UIFontWeightBold, UIColor.whiteColor);
            }
            if (subtitle.length > 0) {
                GLDrawText(subtitle, CGRectMake(50, titleTop + h * 0.36, w - 100, h * 0.22), 32, UIFontWeightRegular,
                           [UIColor colorWithWhite:0.75 alpha:1]);
            }
        }
        if (running) {
            UIColor* green = [UIColor colorWithRed:0.10 green:0.62 blue:0.32 alpha:0.94];
            CGFloat bandHeight = h * 0.11, tagHeight = h * 0.075;
            [green setFill];
            UIRectFill(CGRectMake(0, h - bandHeight, w, bandHeight));
            GLDrawText(@"▶ Continue", CGRectMake(20, h - bandHeight, w - 40, bandHeight), 44, UIFontWeightHeavy, UIColor.whiteColor);
            UIBezierPath* tag = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(24, 24, w * 0.56, tagHeight)
                                                           cornerRadius:tagHeight / 2];
            [green setFill]; // drawing the band's text left the fill colour white
            [tag fill];
            GLDrawText(@"NOW PLAYING", tag.bounds, 30, UIFontWeightHeavy, UIColor.whiteColor);
        }
    }];
    return [png writeToURL:file atomically:YES] ? file : nil;
}

#pragma mark - Carousel artwork

static const CGSize kCarouselSize = { 1920, 1080 };

// A blurred picture of whatever `draw` paints on a canvas a quarter of
// `fullSize` (drawn scaled up, the blur hides the difference), on the CPU with
// a three-pass vImage box blur: Core Image stalled the extension on a real
// Apple TV. `draw` gets a top-left-origin context and the canvas size.
static UIImage* GLBlurDrawing(CGSize fullSize, void (^draw)(CGContextRef ctx, CGSize size)) {
    size_t width = MAX((size_t)8, (size_t)(fullSize.width / 4)), height = MAX((size_t)8, (size_t)(fullSize.height / 4));
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, width * 4, space,
                                                 (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    if (context == NULL) {
        return nil;
    }
    CGContextSetInterpolationQuality(context, kCGInterpolationMedium);
    CGContextTranslateCTM(context, 0, height); // top-left origin, like UIKit
    CGContextScaleCTM(context, 1, -1);
    draw(context, CGSizeMake(width, height));

    vImage_Buffer buffer = { CGBitmapContextGetData(context), height, width, width * 4 };
    void* scratch = malloc(width * height * 4);
    vImage_Buffer temp = { scratch, height, width, width * 4 };
    const uint32_t kernel = 31; // odd
    for (int pass = 0; pass < 3 && scratch != NULL; pass++) {
        vImageBoxConvolve_ARGB8888(&buffer, &temp, NULL, 0, 0, kernel, kernel, NULL, kvImageEdgeExtend);
        vImageBoxConvolve_ARGB8888(&temp, &buffer, NULL, 0, 0, kernel, kernel, NULL, kvImageEdgeExtend);
    }
    free(scratch);
    CGImageRef cg = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    if (cg == NULL) {
        return nil;
    }
    UIImage* result = [UIImage imageWithCGImage:cg];
    CGImageRelease(cg);
    return result;
}

// Draws a CGImage into `rect` of a top-left-origin context, upright or (mirror)
// upside down.
static void GLDrawCGImage(CGContextRef ctx, CGImageRef image, CGRect rect, BOOL mirror) {
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, rect.origin.x, rect.origin.y + (mirror ? 0 : rect.size.height));
    CGContextScaleCTM(ctx, 1, mirror ? 1 : -1); // CGContextDrawImage draws bottom-up
    CGContextDrawImage(ctx, CGRectMake(0, 0, rect.size.width, rect.size.height), image);
    CGContextRestoreGState(ctx);
}

// The whole frame blurred from an image, aspect filled.
static UIImage* GLBlurredCover(CGImageRef image, CGSize fullSize) {
    size_t imageWidth = image != NULL ? CGImageGetWidth(image) : 0, imageHeight = image != NULL ? CGImageGetHeight(image) : 0;
    if (imageWidth == 0 || imageHeight == 0) {
        return nil;
    }
    return GLBlurDrawing(fullSize, ^(CGContextRef ctx, CGSize size) {
        CGFloat scale = MAX(size.width / imageWidth, size.height / imageHeight);
        CGSize drawn = CGSizeMake(imageWidth * scale, imageHeight * scale);
        GLDrawCGImage(ctx, image, CGRectMake((size.width - drawn.width) / 2, (size.height - drawn.height) / 2, drawn.width, drawn.height), NO);
    });
}

// The frame for a hero: the hero at the top and, below it, its lowest quarter
// mirrored and stretched down, blurred together as one picture, so the area
// under the hero continues the hero's own colours without a seam.
static UIImage* GLBlurredHeroExtension(CGImageRef hero, CGSize fullSize, CGFloat heroHeight) {
    size_t imageWidth = hero != NULL ? CGImageGetWidth(hero) : 0, imageHeight = hero != NULL ? CGImageGetHeight(hero) : 0;
    if (imageWidth == 0 || imageHeight == 0) {
        return nil;
    }
    size_t stripRows = MAX((size_t)4, imageHeight / 4);
    CGImageRef strip = CGImageCreateWithImageInRect(hero, CGRectMake(0, imageHeight - stripRows, imageWidth, stripRows));
    UIImage* result = GLBlurDrawing(fullSize, ^(CGContextRef ctx, CGSize size) {
        CGFloat scale = size.width / fullSize.width;
        CGFloat top = heroHeight * scale;
        GLDrawCGImage(ctx, hero, CGRectMake(0, 0, size.width, top), NO);
        if (strip != NULL) {
            GLDrawCGImage(ctx, strip, CGRectMake(0, top, size.width, size.height - top), YES);
        }
    });
    if (strip != NULL) {
        CGImageRelease(strip);
    }
    return result;
}

// Draws `image` over `rect` with its opacity rising from 0 at `fadeTop` to 1
// at `fadeBottom` (thin strips; no masks needed).
static void GLDrawFadingIn(CGContextRef ctx, UIImage* image, CGRect rect, CGFloat fadeTop, CGFloat fadeBottom) {
    const int strips = 64;
    CGFloat step = (fadeBottom - fadeTop) / strips;
    for (int i = 0; i < strips; i++) {
        CGFloat t = (CGFloat)(i + 1) / strips;
        CGContextSaveGState(ctx);
        CGContextClipToRect(ctx, CGRectMake(rect.origin.x, fadeTop + step * i, rect.size.width, ceil(step) + 1));
        [image drawInRect:rect blendMode:kCGBlendModeNormal alpha:t * t * (3 - 2 * t)]; // smoothstep
        CGContextRestoreGState(ctx);
    }
}

// 1920x1080 for a carousel item, with the title baked in: in full screen tvOS
// shows only the Play and More Info buttons (bottom centre), and the compact
// row shows the top of the image. Laid out like Steam's library page: the hero
// art (1920x620) across the top with the game's logo on it, fading at its
// lower edge into a blurred extension of itself, and a context line and
// summary under it. Without hero art, a centred block over the blurred cover.
static NSURL* GLRenderCarouselImage(NSURL* file, UIImage* hero, UIImage* fallback, UIImage* logo,
                                    GLSteamLogoPosition* logoPosition,
                                    NSString* context, NSString* name, NSString* summary, BOOL running) {
    if ([[NSFileManager defaultManager] fileExistsAtPath:file.path]) {
        return file;
    }
    CGFloat w = kCarouselSize.width, h = kCarouselSize.height;
    UIGraphicsImageRendererFormat* format = GLRendererFormat();
    format.scale = 1;
    format.opaque = YES;
    UIImage* image = [[[UIGraphicsImageRenderer alloc] initWithSize:kCarouselSize format:format] imageWithActions:^(UIGraphicsImageRendererContext* ctx) {
        CGRect full = CGRectMake(0, 0, w, h);
        if (hero != nil) {
            // The hero runs into its own colours: the frame is first filled
            // with a blurred picture of the hero continued downwards (see
            // GLBlurredHeroExtension), then the sharp hero is drawn and its
            // lower part cross-fades into that same blurred picture, so no
            // edge shows however bright, dark or busy the hero's bottom is.
            // Then a gradual darkening for the text.
            CGFloat heroHeight = MIN(h, w * hero.size.height / hero.size.width);
            CGRect heroRect = CGRectMake(0, 0, w, heroHeight);
            UIImage* extension = GLBlurredHeroExtension(hero.CGImage, kCarouselSize, heroHeight);
            [[UIColor blackColor] setFill];
            UIRectFill(full);
            [extension drawInRect:full];
            [hero drawInRect:heroRect];
            if (extension != nil) {
                CGContextSaveGState(ctx.CGContext);
                CGContextClipToRect(ctx.CGContext, heroRect);
                GLDrawFadingIn(ctx.CGContext, extension, full, heroHeight * 0.62, heroHeight);
                CGContextRestoreGState(ctx.CGContext);
            }
            CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
            CGFloat locations[] = { 0, 0.35, 1 };
            NSArray* colors = @[ (id)[UIColor colorWithWhite:0 alpha:0].CGColor,
                                 (id)[UIColor colorWithWhite:0 alpha:0.38].CGColor,
                                 (id)[UIColor colorWithWhite:0 alpha:0.7].CGColor ];
            CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, locations);
            CGContextDrawLinearGradient(ctx.CGContext, gradient, CGPointMake(0, heroHeight * 0.7), CGPointMake(0, h), kCGGradientDrawsAfterEndLocation);
            CGGradientRelease(gradient);
            CGColorSpaceRelease(space);
        } else if (fallback != nil) {
            [GLBlurredCover(fallback.CGImage, kCarouselSize) drawInRect:full];
            [[UIColor colorWithWhite:0 alpha:0.55] setFill];
            UIRectFillUsingBlendMode(full, kCGBlendModeNormal);
        } else {
            CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
            NSArray* colors = @[ (id)[UIColor colorWithRed:0.16 green:0.19 blue:0.26 alpha:1].CGColor,
                                 (id)[UIColor colorWithRed:0.05 green:0.06 blue:0.09 alpha:1].CGColor ];
            CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
            CGContextDrawLinearGradient(ctx.CGContext, gradient, CGPointZero, CGPointMake(0, h), 0);
            CGGradientRelease(gradient);
            CGColorSpaceRelease(space);
        }

        UIColor* dimText = [UIColor colorWithWhite:1 alpha:0.75];
        UIColor* steamGreen = [UIColor colorWithRed:0.64 green:0.85 blue:0.18 alpha:1];
        BOOL hasLogo = logo != nil && logo.size.width > 0 && logo.size.height > 0;
        if (hero != nil) {
            // Steam's library page: the logo on the hero where Steam puts it
            // (the host passes on Steam's logo position; without it, left
            // and middle), the details under the hero, left-aligned. Kept left
            // of tvOS's centred "Swipe up" hint (~y=700-760) and above the
            // buttons (~y=780).
            CGFloat heroHeight = MIN(h, w * hero.size.height / hero.size.width);
            CGFloat margin = w * 0.04;
            CGRect heroRect = CGRectMake(0, 0, w, heroHeight);
            CGRect logoBox = CGRectMake(margin, heroHeight * 0.2, w * 0.40, heroHeight * 0.6);
            if (hasLogo) {
                CGRect rect = logoPosition != nil ? [logoPosition rectForLogoSize:logo.size inHero:heroRect]
                                                  : [GLSteamLogoPosition defaultRectForLogoSize:logo.size inHero:heroRect];
                [logo drawInRect:rect];
            } else {
                CGContextSetShadowWithColor(ctx.CGContext, CGSizeMake(0, 4), 16, [UIColor colorWithWhite:0 alpha:0.8].CGColor);
                GLDrawTextAligned(name, logoBox, GLFittingSize(name, logoBox.size, 110, UIFontWeightHeavy), UIFontWeightHeavy,
                                  UIColor.whiteColor, NSTextAlignmentLeft);
                CGContextSetShadowWithColor(ctx.CGContext, CGSizeZero, 0, NULL);
            }
            CGFloat textWidth = w * 0.38;
            // A soft shadow keeps the text readable on bright art.
            CGContextSetShadowWithColor(ctx.CGContext, CGSizeMake(0, 2), 10, [UIColor colorWithWhite:0 alpha:0.7].CGColor);
            GLDrawTextAligned(context.uppercaseString, CGRectMake(margin, heroHeight + 18, textWidth, 46), 32, UIFontWeightHeavy,
                              running ? steamGreen : dimText, NSTextAlignmentLeft);
            if (summary.length > 0) {
                GLDrawTextAligned(summary, CGRectMake(margin, heroHeight + 64, textWidth, 50), 38, UIFontWeightMedium,
                                  [UIColor colorWithWhite:1 alpha:0.9], NSTextAlignmentLeft);
            }
        } else {
            // No hero: a centred block over the blurred cover.
            GLDrawText(context.uppercaseString, CGRectMake(200, 330, w - 400, 50), 34, UIFontWeightHeavy, running ? steamGreen : dimText);
            CGRect titleBox = CGRectMake(360, 390, w - 720, 180);
            if (hasLogo) {
                GLDrawFitted(logo, titleBox);
            } else {
                GLDrawText(name, titleBox, GLFittingSize(name, titleBox.size, 92, UIFontWeightHeavy), UIFontWeightHeavy, UIColor.whiteColor);
            }
            if (summary.length > 0) {
                GLDrawText(summary, CGRectMake(200, 590, w - 400, 50), 34, UIFontWeightMedium, dimText);
            }
        }
    }];
    NSData* jpeg = UIImageJPEGRepresentation(image, 0.85);
    return [jpeg writeToURL:file atomically:YES] ? file : nil;
}

#pragma mark - Provider

@implementation GLTopShelfProvider

- (void)loadTopShelfContentWithCompletionHandler:(void (^)(id<TVTopShelfContent> _Nullable))completionHandler {
    GLSharedContainer* container = [GLSharedContainer sharedContainer];
    if (container == nil) {
        // No App Group (signing): tvOS shows the static Top Shelf image.
        completionHandler(nil);
        return;
    }
    GLRunLogStart(container);
    GLRunLog(@"load requested");
    GLTopShelfLoader* loader = [[GLTopShelfLoader alloc] initWithContainer:container];
    [loader loadWithBudget:kLoadBudget completion:^(GLTopShelfSnapshot* snapshot) {
        GLRunLog(@"snapshot: %lu games, %@, running %ld, missing %@", (unsigned long)snapshot.games.count,
                 snapshot.live ? @"live" : @"cached", (long)snapshot.runningAppId, snapshot.missing ?: @"-");
        id<TVTopShelfContent> content = [self contentForSnapshot:snapshot container:container];
        GLRunLog(@"content handed to tvOS: %@", NSStringFromClass([(NSObject*)content class]));
        completionHandler(content);
    }];
}

- (id<TVTopShelfContent>)contentForSnapshot:(GLTopShelfSnapshot*)snapshot container:(GLSharedContainer*)container {
    if (snapshot.games.count == 0) {
        return [[TVTopShelfSectionedContent alloc] initWithSections:@[ [self openSection:snapshot.missing container:container] ]];
    }
    if (container.topShelfStyle == GLTopShelfStyleCarousel) {
        return [self carouselForSnapshot:snapshot container:container];
    }

    // One section in every state, so an update changes tiles rather than the
    // row's layout (tvOS gives no control over how it swaps content). The
    // running game is first (snapshot order) and its poster is marked.
    NSMutableArray<TVTopShelfSectionedItem*>* items = [NSMutableArray array];
    for (GLSteamGame* game in snapshot.games) {
        if (items.count >= kMaxItems) {
            break;
        }
        [items addObject:[self itemForGame:game running:game.appId == snapshot.runningAppId container:container]];
    }
    TVTopShelfItemCollection* section = [[TVTopShelfItemCollection alloc] initWithItems:items];
    section.title = @"Steam Library"; // the same awake or asleep: nothing about the PC
    return [[TVTopShelfSectionedContent alloc] initWithSections:@[ section ]];
}

// Prototype: the Apple TV app's style. The running game first as "Continue
// Playing", then the most recently played, one at a time with Play and More
// Info buttons; both open the same gamelink:// link as the poster row.
- (id<TVTopShelfContent>)carouselForSnapshot:(GLTopShelfSnapshot*)snapshot container:(GLSharedContainer*)container {
    NSRelativeDateTimeFormatter* relative = [[NSRelativeDateTimeFormatter alloc] init];
    relative.unitsStyle = NSRelativeDateTimeFormatterUnitsStyleFull;
    NSMutableArray<TVTopShelfCarouselItem*>* items = [NSMutableArray array];
    NSMutableSet<NSString*>* used = [NSMutableSet set];

    NSURL* dir = [[container placeholderURLForKey:@"x"] URLByDeletingLastPathComponent];
    for (GLSteamGame* game in snapshot.games) {
        if (items.count >= GLTopShelfCarouselCount) {
            break;
        }
        @autoreleasepool { // one render in memory at a time
        BOOL running = game.appId == snapshot.runningAppId;
        TVTopShelfCarouselItem* item = [[TVTopShelfCarouselItem alloc] initWithIdentifier:
                                        [NSString stringWithFormat:@"game-%ld", (long)game.appId]];
        item.title = game.name;
        item.contextTitle = running ? @"Continue Playing" : (game.lastPlayed > 0 ? @"Recently Played" : @"In Your Library");
        if (running) {
            item.summary = @"Pick up where you left off.";
        } else if (game.needsUpdate) {
            item.summary = @"Steam updates it before it starts.";
        } else if (game.lastPlayed > 0) {
            NSDate* date = [NSDate dateWithTimeIntervalSince1970:game.lastPlayed];
            item.summary = [NSString stringWithFormat:@"Last played %@.", [relative localizedStringForDate:date relativeToDate:[NSDate date]]];
        } else {
            item.summary = @"Not played yet.";
        }

        BOOL hasHero = [container hasArtForAppId:game.appId kind:GLSteamArtHero];
        BOOL hasLogo = [container hasArtForAppId:game.appId kind:GLSteamArtLogo];
        NSString* fallbackKind = game.posterArtKind;
        BOOL hasFallback = fallbackKind != nil && [container hasArtForAppId:game.appId kind:fallbackKind];
        NSString* text = [NSString stringWithFormat:@"%@|%@|%@|%@", item.contextTitle, game.name, item.summary,
                          game.logoPosition.description ?: @"-"];
        NSString* key = [NSString stringWithFormat:@"c9-%ld-%d%d%d-%lx", (long)game.appId, hasHero, hasLogo, hasFallback,
                         (unsigned long)text.hash];
        NSURL* file = [[[container placeholderURLForKey:key] URLByDeletingPathExtension] URLByAppendingPathExtension:@"jpg"];
        [used addObject:file.lastPathComponent];
        GLRunLog(@"hero layout %ld: rendering", (long)game.appId);
        NSURL* image = GLRenderCarouselImage(file,
                                             hasHero ? GLLoadImage([container artURLForAppId:game.appId kind:GLSteamArtHero]) : nil,
                                             hasFallback ? GLLoadImage([container artURLForAppId:game.appId kind:fallbackKind]) : nil,
                                             hasLogo ? GLLoadImage([container artURLForAppId:game.appId kind:GLSteamArtLogo]) : nil,
                                             game.logoPosition,
                                             item.contextTitle, game.name, item.summary, running);
        GLRunLog(@"carousel image %ld: %@", (long)game.appId, image != nil ? image.lastPathComponent : @"FAILED");
        if (image != nil) {
            [item setImageURL:image forTraits:TVTopShelfItemImageTraitScreenScale1x | TVTopShelfItemImageTraitScreenScale2x];
        }
        // Play continues or starts the game; More Info (and selecting the
        // item) shows its Steam page in Big Picture.
        item.playAction = [[TVTopShelfAction alloc] initWithURL:[GLTopShelfLink urlForGame:game.appId]];
        item.displayAction = [[TVTopShelfAction alloc] initWithURL:[GLTopShelfLink urlForDetails:game.appId]];
        [items addObject:item];
        }
    }
    // Hero-layout images change with the summary ("Last played 2 days ago"):
    // drop the ones no longer shown (and the screenshot images an earlier
    // build drew, sc…).
    for (NSURL* old in [[NSFileManager defaultManager] contentsOfDirectoryAtURL:dir includingPropertiesForKeys:nil options:0 error:nil]) {
        NSString* fileName = old.lastPathComponent;
        if (([fileName hasPrefix:@"c"] && ![used containsObject:fileName]) || [fileName hasPrefix:@"sc"]) {
            [[NSFileManager defaultManager] removeItemAtURL:old error:nil];
        }
    }
    return [[TVTopShelfCarouselContent alloc] initWithStyle:TVTopShelfCarouselContentStyleActions items:items];
}

- (TVTopShelfSectionedItem*)itemForGame:(GLSteamGame*)game running:(BOOL)running container:(GLSharedContainer*)container {
    TVTopShelfSectionedItem* item = [[TVTopShelfSectionedItem alloc] initWithIdentifier:
                                     [NSString stringWithFormat:@"game-%ld", (long)game.appId]];
    item.title = running ? [NSString stringWithFormat:@"Continue %@", game.name]
               : game.needsUpdate ? [NSString stringWithFormat:@"%@ (update pending)", game.name]
               : game.name;
    item.imageShape = TVTopShelfSectionedItemImageShapePoster;

    NSString* kind = game.posterArtKind;
    BOOL hasArt = kind != nil && [container hasArtForAppId:game.appId kind:kind];
    NSURL* art = hasArt ? [container artURLForAppId:game.appId kind:kind] : nil;
    NSURL* image = nil;
    if (hasArt && [kind isEqualToString:GLSteamArtPortrait] && !running) {
        image = art; // Steam's cover as it is
    } else {
        BOOL isCover = hasArt && [kind isEqualToString:GLSteamArtPortrait];
        NSString* key = [NSString stringWithFormat:@"v5-%ld-%@-%@-%@", (long)game.appId,
                         isCover ? @"cover" : (hasArt ? @"banner" : @"none"), running ? @"run" : @"idle", game.name];
        image = GLRenderPoster([container placeholderURLForKey:key],
                               isCover ? GLLoadImage(art) : nil,
                               (hasArt && !isCover) ? GLLoadImage(art) : nil,
                               game.name, nil, running);
    }
    if (image != nil) {
        [item setImageURL:image forTraits:TVTopShelfItemImageTraitScreenScale1x | TVTopShelfItemImageTraitScreenScale2x];
    }

    TVTopShelfAction* action = [[TVTopShelfAction alloc] initWithURL:[GLTopShelfLink urlForGame:game.appId]];
    item.displayAction = action;
    item.playAction = action;
    return item;
}

- (TVTopShelfItemCollection*)openSection:(NSString*)missing container:(GLSharedContainer*)container {
    NSString* subtitle = [missing isEqualToString:GLTopShelfMissingSetup] ? @"Connect once to see your games here"
                       : missing.length > 0 ? @"Your Steam games are not available. Open GameLink to see why."
                       : @"Play your Steam games";
    TVTopShelfSectionedItem* item = [[TVTopShelfSectionedItem alloc] initWithIdentifier:@"open"];
    item.title = @"Open GameLink";
    item.imageShape = TVTopShelfSectionedItemImageShapePoster;
    NSURL* image = GLRenderPoster([container placeholderURLForKey:[@"v3-open-" stringByAppendingString:missing ?: @"none"]],
                                  nil, nil, @"GameLink", subtitle, NO);
    if (image != nil) {
        [item setImageURL:image forTraits:TVTopShelfItemImageTraitScreenScale1x | TVTopShelfItemImageTraitScreenScale2x];
    }
    TVTopShelfAction* action = [[TVTopShelfAction alloc] initWithURL:[GLTopShelfLink urlForOpenWithMissing:missing]];
    item.displayAction = action;
    item.playAction = action;
    TVTopShelfItemCollection* section = [[TVTopShelfItemCollection alloc] initWithItems:@[ item ]];
    section.title = @"GameLink";
    return section;
}

@end
