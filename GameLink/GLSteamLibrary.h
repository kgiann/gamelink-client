//
//  GLSteamLibrary.h
//  GameLink
//
//  The host's Steam endpoints (gamelink-host, gamelink/README.md, "Steam
//  library"): installed games, their artwork kinds and launch answers.
//  Parsing and ordering only (Foundation + libxml2), so it is unit tested and
//  shared by the app and the Top Shelf extension.
//

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

@class GLHostAnswer;

NS_ASSUME_NONNULL_BEGIN

// Artwork kinds served by /gamelink/steam/art.
extern NSString* const GLSteamArtPortrait; // 2:3 cover, 300x450 on g1
extern NSString* const GLSteamArtHeader;   // 460x215 store header
extern NSString* const GLSteamArtHero;     // 1920x620 wide background
extern NSString* const GLSteamArtLogo;     // transparent title logo (PNG)

// Where Steam's library page puts a game's logo on its hero art (appinfo
// library_assets logo_position): an anchor and the logo box as percentages of
// the hero. Library elements <logo_pinned>, <logo_width_pct>, <logo_height_pct>.
@interface GLSteamLogoPosition : NSObject <NSCopying>
@property (nonatomic, readonly, copy) NSString* pinned;   // BottomLeft, UpperLeft, CenterCenter, UpperCenter, BottomCenter
@property (nonatomic, readonly) double widthPct;          // 0 < pct <= 100
@property (nonatomic, readonly) double heightPct;

// nil unless pinned is one of Steam's anchors and both sizes are in range.
+ (nullable instancetype)positionWithPinned:(nullable NSString*)pinned widthPct:(double)widthPct heightPct:(double)heightPct;

// Where to draw a logo of logoSize on a hero drawn in heroRect: fitted into
// the box (aspect kept) and pushed towards the anchor, a small inset from the
// hero's edges. +defaultRect... is for games without a position: left, middle,
// up to 40% of the width and 60% of the height.
- (CGRect)rectForLogoSize:(CGSize)logoSize inHero:(CGRect)heroRect;
+ (CGRect)defaultRectForLogoSize:(CGSize)logoSize inHero:(CGRect)heroRect;
@end

// One <app> of GET /gamelink/steam/library.
@interface GLSteamGame : NSObject
@property (nonatomic, readonly) NSInteger appId;
@property (nonatomic, readonly, copy) NSString* name;
@property (nonatomic, readonly) int64_t lastPlayed;        // Unix seconds, 0 = never played
@property (nonatomic, readonly) BOOL needsUpdate;          // state=update: Steam updates it before it starts
@property (nonatomic, readonly) BOOL running;              // Steam reports it as running
@property (nonatomic, readonly, copy) NSArray<NSString*>* artKinds;
@property (nonatomic, copy, nullable) GLSteamLogoPosition* logoPosition; // nil when the host does not say

- (instancetype)initWithAppId:(NSInteger)appId name:(NSString*)name lastPlayed:(int64_t)lastPlayed
                  needsUpdate:(BOOL)needsUpdate running:(BOOL)running artKinds:(NSArray<NSString*>*)artKinds;

// The art kind to show on a poster-shaped tile: portrait, else header, else nil.
@property (nonatomic, readonly, nullable) NSString* posterArtKind;

// A copy with running set as given (a cached library is shown without it).
- (GLSteamGame*)gameWithRunning:(BOOL)running;

// Property-list form for the shared cache.
- (NSDictionary<NSString*, id>*)plist;
+ (nullable instancetype)gameFromPlist:(id)plist;
@end

@interface GLSteamLibrary : NSObject

// The games of a library answer, in the host's order; nil when the answer is
// not a status 200 <root>. Apps with an invalid id or no name are skipped.
+ (nullable NSArray<GLSteamGame*>*)gamesFromXML:(nullable NSData*)xml;

// Top Shelf order: the running game first (runningAppId, or a game flagged
// running when runningAppId is 0), then most recently played, then by name.
+ (NSArray<GLSteamGame*>*)orderedGames:(NSArray<GLSteamGame*>*)games runningAppId:(NSInteger)runningAppId;

@end

// GET /gamelink/steam/launch?appid=..[&replace=1]
@interface GLSteamLaunchAnswer : NSObject
@property (nonatomic, readonly) NSInteger statusCode;
@property (nonatomic, readonly, copy) NSString* result;      // started | already_running | switching, "" on errors
@property (nonatomic, readonly) NSInteger appId;             // the game asked for (200), or the running one (409)
@property (nonatomic, readonly, copy) NSString* gameName;    // its name, "" when not given

+ (instancetype)answerFromHostAnswer:(GLHostAnswer*)answer;

// 409 naming the game that runs instead.
@property (nonatomic, readonly) BOOL anotherGameRunning;
@end

NS_ASSUME_NONNULL_END
