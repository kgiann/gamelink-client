//
//  GLTopShelfModel.h
//  GameLink
//
//  What the GameLink TV app and its Top Shelf extension share:
//  - GLTopShelfLink: the gamelink:// URLs Top Shelf items open the app with.
//  - GLTopShelfSnapshot: what the row shows (live library, cached library, or
//    a plain "Open GameLink" item with the reason the games are missing).
//  - GLSharedContainer: the App Group storage both read: the host's address
//    and pinned certificate, the client identity (keychain, shared through the
//    App Group's access group), the library cache and the artwork files.
//  Foundation + Security only, so the model is unit tested on the Mac.
//

#import <Foundation/Foundation.h>

@class GLSteamGame, GLHostCapabilities, GLHostStatus;

NS_ASSUME_NONNULL_BEGIN

// The App Group (and keychain access group) the app and the extension share.
extern NSString* const GLAppGroupIdentifier;

// Top Shelf styles (a setting in GameLink TV, kept in the App Group): the
// carousel (one game at a time with its Steam art, like the Apple TV app;
// the first GLTopShelfCarouselCount games) or the row of posters.
typedef NS_ENUM(NSInteger, GLTopShelfStyle) {
    GLTopShelfStyleCarousel = 0, // default
    GLTopShelfStylePosters = 1,
};
extern const NSUInteger GLTopShelfCarouselCount;

// Why Top Shelf shows "Open GameLink" instead of the games.
extern NSString* const GLTopShelfMissingSetup;      // no paired host saved yet
extern NSString* const GLTopShelfMissingSteam;      // host lacks the "steam" feature
extern NSString* const GLTopShelfMissingPermission; // this device lacks steam_library

#pragma mark - Link

typedef NS_ENUM(NSInteger, GLTopShelfLinkKind) {
    GLTopShelfLinkOpen,  // gamelink://open[?missing=<reason>]
    GLTopShelfLinkGame,     // gamelink://game?appid=<id>: continue or start the game
    GLTopShelfLinkDetails,  // gamelink://details?appid=<id>: the game's page in Big Picture
};

@interface GLTopShelfLink : NSObject
@property (nonatomic, readonly) GLTopShelfLinkKind kind;
@property (nonatomic, readonly) NSInteger appId;                 // 0 for open
@property (nonatomic, readonly, copy, nullable) NSString* missing; // open only

+ (NSURL*)urlForGame:(NSInteger)appId;
+ (NSURL*)urlForDetails:(NSInteger)appId;
+ (NSURL*)urlForOpenWithMissing:(nullable NSString*)missing;

// nil for any other scheme, host, or an invalid app id.
+ (nullable instancetype)linkFromURL:(NSURL*)url;

// A sentence for the app saying what is missing and how to fix it.
+ (nullable NSString*)explanationForMissing:(nullable NSString*)missing;
@end

#pragma mark - Snapshot

@interface GLTopShelfSnapshot : NSObject
@property (nonatomic, readonly) NSArray<GLSteamGame*>* games;    // ordered, running game first
@property (nonatomic, readonly) NSInteger runningAppId;          // 0 when none or not known
@property (nonatomic, readonly) BOOL live;                       // read from the host just now
@property (nonatomic, readonly, copy, nullable) NSString* missing;

// The host answered: games ordered with the running game first. Without the
// steam feature or the steam_library permission it is an "Open" snapshot
// carrying the reason.
+ (instancetype)liveWithCapabilities:(GLHostCapabilities*)caps
                              status:(nullable GLHostStatus*)status
                               games:(NSArray<GLSteamGame*>*)games;
// The host is asleep or unreachable: the last library, with the game that
// was running when the host last answered still first (a sleeping PC keeps
// it; if it is gone, picking it simply starts it again).
+ (instancetype)cachedWithGames:(NSArray<GLSteamGame*>*)games runningAppId:(NSInteger)runningAppId;
+ (instancetype)openWithMissing:(nullable NSString*)missing;

// The running game, if it is in the library.
@property (nonatomic, readonly, nullable) GLSteamGame* runningGame;
@end

#pragma mark - Shared container

@interface GLSharedContainer : NSObject

// The App Group container, or nil when the entitlement is missing (the iOS
// and Mac targets, or a build signed without the App Group).
+ (nullable instancetype)sharedContainer;

// For tests: any defaults and directory, and no keychain.
- (instancetype)initWithDefaults:(NSUserDefaults*)defaults
                  cacheDirectory:(NSURL*)cacheDirectory
             keychainAccessGroup:(nullable NSString*)accessGroup;

// Host: plain address (no port), HTTPS port and pinned server certificate (DER).
@property (nonatomic, readonly, nullable) NSString* hostAddress;
@property (nonatomic, readonly) unsigned short httpsPort;
@property (nonatomic, readonly, nullable) NSData* serverCert;
- (void)saveHostAddress:(NSString*)address httpsPort:(unsigned short)httpsPort serverCert:(NSData*)serverCert;
@property (nonatomic, readonly) BOOL hasHost;

// Client identity (PKCS#12, password "limelight", as CryptoManager makes it),
// kept in the keychain under the App Group access group. Returns NO on a
// keychain error. Without an access group these do nothing.
@property (nonatomic, readonly, nullable) NSData* clientIdentityP12;
- (BOOL)saveClientIdentityP12:(NSData*)p12;

// Library cache, in Top Shelf order as last shown live, and the game that
// was running then (0 for none).
@property (nonatomic, readonly) NSArray<GLSteamGame*>* cachedLibrary;
@property (nonatomic, readonly) NSInteger cachedRunningAppId;
@property (nonatomic, readonly, nullable) NSDate* cachedLibraryDate;
- (void)saveLibrary:(NSArray<GLSteamGame*>*)games runningAppId:(NSInteger)runningAppId date:(NSDate*)date;

// The Top Shelf style the user chose.
@property (nonatomic) GLTopShelfStyle topShelfStyle;

// The last reason the host gave no library (nil when it did).
@property (nonatomic, readonly, nullable) NSString* lastMissing;
- (void)saveLastMissing:(nullable NSString*)missing;

// Artwork files, as file URLs Top Shelf can load.
- (NSURL*)artURLForAppId:(NSInteger)appId kind:(NSString*)kind;
- (BOOL)hasArtForAppId:(NSInteger)appId kind:(NSString*)kind;
// Saves JPEG or PNG bytes (anything else, such as an XML error, is refused).
- (BOOL)saveArt:(NSData*)data appId:(NSInteger)appId kind:(NSString*)kind;
// Deletes artwork for games no longer in the library.
- (void)pruneArtKeepingAppIds:(NSSet<NSNumber*>*)appIds;
// Generated posters (games without artwork, the "Open GameLink" item).
- (NSURL*)placeholderURLForKey:(NSString*)key;

@end

NS_ASSUME_NONNULL_END
