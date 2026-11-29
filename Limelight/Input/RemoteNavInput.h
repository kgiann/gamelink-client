//
//  RemoteNavInput.h
//  GameLink
//
//  tvOS: the Siri Remote as a gamepad for the host (RemoteNavTracker has the
//  mapping). Reads the touch surface through GameController (absolute
//  position) and takes the remote's button presses from StreamView. The
//  result goes to ControllerSupport updateRemoteButtons:, which merges it into
//  player 1 or, with no controller connected, reports a pad of its own.
//

#import <UIKit/UIKit.h>

@class ControllerSupport;

NS_ASSUME_NONNULL_BEGIN

@interface RemoteNavInput : NSObject

- (instancetype)initWithControllerSupport:(ControllerSupport*)controllerSupport;

// NO while the stream menu is open: everything is let go and nothing is sent.
@property (nonatomic) BOOL enabled;

// GameLink mouse mode: the touch surface moves the host's cursor like a
// trackpad (GLTrackpadStep) instead of acting as a d-pad, and a click anywhere
// on the pad is A (ControllerSupport turns it into a left click).
@property (nonatomic) BOOL trackpadMode;

// A remote press (no keyboard key) StreamView received. Returns NO for presses
// it doesn't use (keyboard keys, Play/Pause).
- (BOOL)handlePress:(UIPress*)press down:(BOOL)down;

// Menu/Back tapped while the stream menu is closed: B.
- (void)menuTapped;

// Play/Pause tapped: a tap of the Guide (Steam) button.
- (void)guideTapped;

- (void)cleanup;

@end

NS_ASSUME_NONNULL_END
