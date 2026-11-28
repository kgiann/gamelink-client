//
//  GLStreamMenuOverlay.h
//  GameLink
//
//  The in-stream host actions menu: a ring that fills while Select is held, and
//  the menu itself over the running stream (resume, bring back Big Picture,
//  close the window in front, force-quit the game, cancel a pending sleep, sleep
//  the host, disconnect). Host items appear only when the host advertises the
//  action and lets this client run it.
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

@interface GLStreamMenuOverlay : NSObject <StreamMenuOverlay>
@end

NS_ASSUME_NONNULL_END
