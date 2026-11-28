//
//  GLStreamMenuOverlay.h
//  GameLink
//
//  The in-stream host actions menu: a ring that fills while Select is held, and
//  the menu itself over the running stream: resume, bring back Big Picture (when
//  something else is in front), quit the game or close the window in front,
//  exit to the Apple TV Home screen, disconnect. Host items appear only when the
//  host advertises the action, lets this client run it, and it would do
//  something now. The host sleeps by itself, so the menu has no sleep items.
//
//  Input: controller (ControllerSupport captures it and forwards presses), touch,
//  keyboard on iOS and Mac, and the focus engine (Siri Remote and controller) on
//  tvOS.
//

#import <UIKit/UIKit.h>
#import "StreamMenuOverlay.h"

NS_ASSUME_NONNULL_BEGIN

// NSUserDefaults: seconds Select must be held to open the menu; 0 turns the hold
// off. Unset means kGLMenuHoldTimeDefault.
extern NSString* const kGLMenuHoldTime;
extern const NSTimeInterval kGLMenuHoldTimeDefault;
// tvOS: BOOL, the Siri Remote acts as a gamepad in the stream. Unset means YES.
extern NSString* const kGLRemoteAsController;

@interface GLStreamMenuOverlay : NSObject <StreamMenuOverlay>

// A Steam game to start once the next stream is up (a Top Shelf pick). The
// launch waits for the stream so the game opens on the streamed display over
// Big Picture; replace quits the running game first. A banner over the stream
// says how it goes.
+ (void)setPendingSteamLaunch:(NSInteger)appId name:(nullable NSString*)name replace:(BOOL)replace;

// A game's Steam page to show in Big Picture once the next stream is up (the
// carousel's More Info). Nothing is shown when the host lacks the endpoint.
+ (void)setPendingSteamPage:(NSInteger)appId;

@end

NS_ASSUME_NONNULL_END
