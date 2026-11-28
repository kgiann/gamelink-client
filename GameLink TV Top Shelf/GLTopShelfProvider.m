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

#import "GLTopShelfModel.h"
#import "GLTopShelfLoader.h"
#import "GLSteamLibrary.h"

@interface GLTopShelfProvider : TVTopShelfContentProvider
@end

static const NSTimeInterval kLoadBudget = 5.0;
static const NSUInteger kMaxItems = 24;
static const CGSize kPosterSize = { 600, 900 }; // pixels, 2:3

#pragma mark - Artwork

// Posters the extension draws itself: games without a cover, the running game
// with a "Continue" band, and the "Open GameLink" tile.
static UIImage* GLLoadImage(NSURL* url) {
    NSData* data = url != nil ? [NSData dataWithContentsOfURL:url] : nil;
    return data != nil ? [UIImage imageWithData:data] : nil;
}

static void GLDrawText(NSString* text, CGRect rect, CGFloat size, UIFontWeight weight, UIColor* color) {
    NSMutableParagraphStyle* style = [[NSMutableParagraphStyle alloc] init];
    style.alignment = NSTextAlignmentCenter;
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

// cover: a 2:3 image filling the poster. banner: a wide image (Steam header)
// letterboxed in the middle. running: the game being played, marked with a
// green "NOW PLAYING" tag at the top and a "Continue" band at the bottom.
static NSURL* GLRenderPoster(NSURL* file, UIImage* cover, UIImage* banner, NSString* title, NSString* subtitle, BOOL running) {
    if ([[NSFileManager defaultManager] fileExistsAtPath:file.path]) {
        return file;
    }
    UIGraphicsImageRendererFormat* format = [UIGraphicsImageRendererFormat preferredFormat];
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

#pragma mark - Provider

@implementation GLTopShelfProvider

- (void)loadTopShelfContentWithCompletionHandler:(void (^)(id<TVTopShelfContent> _Nullable))completionHandler {
    GLSharedContainer* container = [GLSharedContainer sharedContainer];
    if (container == nil) {
        // No App Group (signing): tvOS shows the static Top Shelf image.
        completionHandler(nil);
        return;
    }
    GLTopShelfLoader* loader = [[GLTopShelfLoader alloc] initWithContainer:container];
    [loader loadWithBudget:kLoadBudget completion:^(GLTopShelfSnapshot* snapshot) {
        completionHandler([self contentForSnapshot:snapshot container:container]);
    }];
}

- (id<TVTopShelfContent>)contentForSnapshot:(GLTopShelfSnapshot*)snapshot container:(GLSharedContainer*)container {
    if (snapshot.games.count == 0) {
        return [[TVTopShelfSectionedContent alloc] initWithSections:@[ [self openSection:snapshot.missing container:container] ]];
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
