//
//  GLHostActionsClient.h
//  GameLink
//
//  Makes the host actions requests (GLHostActions.h) over the paired HTTPS
//  connection with the app's client certificate. Requests run one at a time off
//  the main thread; completions run on the main thread with either a result or
//  a sentence describing the failure.
//

#import <Foundation/Foundation.h>
#import "GLHostActions.h"
#import "GLSteamLibrary.h"

@class StreamConfiguration;

NS_ASSUME_NONNULL_BEGIN

@interface GLHostActionsClient : NSObject

- (instancetype)initWithStreamConfig:(StreamConfiguration*)config;

- (void)fetchCapabilities:(void (^)(GLHostCapabilities* _Nullable caps, NSString* _Nullable error))completion;
- (void)fetchStatus:(void (^)(GLHostStatus* _Nullable status, NSString* _Nullable error))completion;
- (void)runAction:(NSString*)action completion:(void (^)(GLHostActionResult* _Nullable result, NSString* _Nullable error))completion;
// An action that takes a state (pointer: on / off).
- (void)runAction:(NSString*)action state:(nullable NSString*)state completion:(void (^)(GLHostActionResult* _Nullable result, NSString* _Nullable error))completion;

// Starts an installed Steam game; replace quits the running game first. The
// answer is given for 409 too (another game running), with error set.
- (void)launchSteamApp:(NSInteger)appId replace:(BOOL)replace
            completion:(void (^)(GLSteamLaunchAnswer* answer, NSString* _Nullable error))completion;

// Shows an installed game's page in Big Picture (GET /gamelink/steam/open).
// statusCode is the host's (404 when the host does not have the endpoint).
- (void)openSteamPage:(NSInteger)appId completion:(void (^)(NSInteger statusCode, NSString* _Nullable error))completion;

// Tells the host which physical controller each pad is (GET /gamelink/pads,
// GLControllerRegistry padsQueryValueForEntries:). A host without it answers 404.
- (void)sendPads:(NSString*)padsValue completion:(void (^)(NSInteger statusCode, NSString* _Nullable error))completion;

@end

NS_ASSUME_NONNULL_END
