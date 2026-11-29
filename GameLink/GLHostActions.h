//
//  GLHostActions.h
//  GameLink
//
//  The GameLink host actions API (gamelink-host, gamelink/README.md, "Host
//  actions API"): what the host offers this client, its status report and the
//  answers to actions. Parsing only (Foundation + libxml2), so it is unit
//  tested; GLHostActionsClient makes the requests.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Action ids, which are also the permission names.
extern NSString* const GLHostActionStatus;
extern NSString* const GLHostActionSleep;
extern NSString* const GLHostActionCancelSleep;
extern NSString* const GLHostActionQuitGame;
extern NSString* const GLHostActionFocusSteam;
extern NSString* const GLHostActionCloseWindow;
extern NSString* const GLHostActionSteamLibrary; // permission for /gamelink/steam/library and /art
extern NSString* const GLHostActionSteamLaunch;  // permission for /gamelink/steam/launch
extern NSString* const GLHostActionTakeOver;     // ends every stream, so this device streams alone
extern NSString* const GLHostActionPointer;      // mouse mode: state=on shows the cursor and takes this device's mouse

@class GLHostAnswer;

// What /serverinfo (over HTTPS) says about the actions API.
@interface GLHostCapabilities : NSObject
@property (nonatomic, readonly) BOOL isGameLinkHost;     // has GameLinkVersion
@property (nonatomic, readonly) BOOL actionsEnabled;     // GameLinkFeatures lists "actions"
@property (nonatomic, readonly) BOOL steamEnabled;       // GameLinkFeatures lists "steam" (library, art, launch)
@property (nonatomic, readonly) NSSet<NSString*>* permittedActions; // GameLinkActions for this client

+ (instancetype)capabilitiesFromServerInfo:(NSData*)xml;
+ (instancetype)capabilitiesFromAnswer:(GLHostAnswer*)answer;

// The host serves the action and lets this client run it.
- (BOOL)allows:(NSString*)action;
// The host serves the Steam endpoints and lets this client read the library
// (steam_library) or launch games (steam_launch).
- (BOOL)allowsSteamLibrary;
- (BOOL)allowsSteamLaunch;
@end

// The parts of a GameStream-style answer: <root status_code=".." status_message="..">.
@interface GLHostAnswer : NSObject
@property (nonatomic, readonly) NSInteger statusCode;    // 0 when the body was not such XML
@property (nonatomic, readonly, nullable) NSString* statusMessage;
@property (nonatomic, readonly) NSDictionary<NSString*, NSString*>* fields; // child elements' text
@property (nonatomic, readonly) NSArray<NSString*>* clients;                 // <clients><client>..</client></clients>
@property (nonatomic, readonly) BOOL isOk;

+ (instancetype)answerFromXML:(nullable NSData*)xml;

// A short sentence for the menu when the request failed, or nil when it worked.
// transportCode/transportMessage are what the HTTP layer reported when the host
// did not answer (statusCode 0).
- (nullable NSString*)failureDescriptionWithTransportCode:(NSInteger)transportCode
                                         transportMessage:(nullable NSString*)transportMessage;
@end

// GET /gamelink/status
@interface GLHostStatus : NSObject
@property (nonatomic, readonly) BOOL gameRunning;
@property (nonatomic, readonly) NSInteger steamAppId;
@property (nonatomic, readonly, copy) NSString* gameName;          // "" when unknown
@property (nonatomic, readonly, copy) NSString* foreground;        // title of the window in front
@property (nonatomic, readonly, copy) NSString* foregroundProcess; // its executable
@property (nonatomic, readonly) BOOL sleepPending;
@property (nonatomic, readonly) NSInteger sleepIn;                 // seconds, -1 when not pending
@property (nonatomic, readonly, copy) NSString* quitState;         // idle | closing | killing | launching
@property (nonatomic, readonly, copy) NSString* quitResult;        // closed | killed | no_game | failed | ""
@property (nonatomic, readonly) NSArray<NSString*>* clients;              // other devices' streams
@property (nonatomic, readonly) NSInteger ownStreams;                     // this device's own (a stale one lingers up to 10 s)
@property (nonatomic, readonly) BOOL steamRunning;                 // the console user's Steam client runs
@property (nonatomic, readonly) BOOL bigPicture;                   // Big Picture is the window in front

+ (nullable instancetype)statusFromAnswer:(GLHostAnswer*)answer;

@property (nonatomic, readonly) BOOL quitInProgress;               // quit_state is not idle
@end

// GET /gamelink/action?id=...
@interface GLHostActionResult : NSObject
@property (nonatomic, readonly, copy) NSString* action;
@property (nonatomic, readonly, copy) NSString* result;  // scheduled, cancelled, none, started, no_game, done, closed
@property (nonatomic, readonly) NSInteger sleepIn;       // -1 when not given

+ (nullable instancetype)resultFromAnswer:(GLHostAnswer*)answer;
@end

NS_ASSUME_NONNULL_END
