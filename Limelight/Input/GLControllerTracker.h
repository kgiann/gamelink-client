//
//  GLControllerTracker.h
//  GameLink
//
//  Which saved controller record (GLControllerRegistry) each connected
//  GCController is, for the whole app: settings screens, the stream and its
//  menu. Reads what GameController tells about a pad (its traits, including
//  Apple's per-device id where the system has one), keeps the match, sets the
//  pads' player lights while no stream runs, and helps the user find a pad
//  (rumble and blinking lights).
//

#import <Foundation/Foundation.h>
#import "GLControllerRegistry.h"

@import GameController;

NS_ASSUME_NONNULL_BEGIN

// Posted on the main thread when a pad connects or disconnects, a match
// changes, or a record is renamed or reordered.
extern NSNotificationName const GLControllerTrackerDidChangeNotification;
// Posted on the main thread when the user uses a pad (it becomes
// GCController.current); object is the GCController.
extern NSNotificationName const GLControllerTrackerPadUsedNotification;

@interface GLControllerTracker : NSObject

+ (instancetype)sharedTracker;

// Starts watching pads (idempotent). Called at launch.
- (void)start;

// The record for a connected pad; matches it now if it was not seen yet.
// nil for pads that are not gamepads (no extended profile).
- (nullable GLControllerRecord*)recordForController:(GCController*)controller;
- (GLControllerMatchKind)matchKindForController:(GCController*)controller;
// The connected pad matched to a record, or nil.
- (nullable GCController*)controllerForRecord:(NSString*)identifier;
// Connected gamepads in player order.
@property (nonatomic, readonly) NSArray<GCController*>* connectedControllersInPlayerOrder;
// 1-based player number a connected record would have (its place among the
// connected pads in player order), or 0 when it is not connected.
- (NSUInteger)playerNumberForRecord:(NSString*)identifier;

// The user says this pad is `identifier` (a record of the same model). If
// another connected pad held that record, the two swap.
- (void)setController:(GCController*)controller isRecord:(NSString*)identifier;

// Short rumble and blinking player lights / light bar on the pad.
- (void)identifyController:(GCController*)controller;

// While a stream runs, ControllerSupport owns the pads' playerIndex (it is
// its lookup key), so the tracker leaves the player lights alone.
@property (nonatomic) BOOL streamActive;

// What GameController said about the pad, for the controller screen.
- (GLControllerTraits*)traitsForController:(GCController*)controller;
// The pad's device id for people: "Bluetooth address: E4:17:…" (diagnostics).
- (NSString*)deviceIDDiagnosticsForController:(GCController*)controller;
+ (NSString*)describeDeviceID:(NSString*)deviceID;

@end

NS_ASSUME_NONNULL_END
