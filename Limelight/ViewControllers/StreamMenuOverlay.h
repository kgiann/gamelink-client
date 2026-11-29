//
//  StreamMenuOverlay.h
//  GameLink
//
//  The in-stream menu as StreamFrameViewController sees it. The GameLink
//  targets implement it (GLStreamMenuOverlay); the Moonlight targets have none,
//  so StreamFrameViewController looks the class up by name and keeps its old
//  behaviour when it is missing.
//

#import <UIKit/UIKit.h>

@class StreamConfiguration;

NS_ASSUME_NONNULL_BEGIN

@protocol StreamMenuOverlayDelegate <NSObject>
// The menu opened or closed: capture controller input for it, or give it back.
- (void)streamMenuDidOpen;
- (void)streamMenuDidClose;
- (void)streamMenuRequestsDisconnect;
// The full-screen "Starting X" cover appeared or went away (launchCoverShown).
- (void)streamMenuLaunchCoverChanged;
// What the host offers is known or changed (hostSupportsMouseMode).
- (void)streamMenuCapabilitiesChanged;
// The Mouse Mode row: turn mouse mode on or off (GLMouseMode toggle).
- (void)streamMenuToggleMouseMode;
// The Keyboard row: show the system keyboard.
- (void)streamMenuShowKeyboard;
@end

@protocol StreamMenuOverlay <NSObject>

- (instancetype)initWithViewController:(UIViewController*)viewController
                                config:(StreamConfiguration*)config
                              delegate:(id<StreamMenuOverlayDelegate>)delegate;

@property (nonatomic, readonly) BOOL isOpen;
// The full-screen cover over a Top Shelf game launch is up: Back leaves.
@property (nonatomic, readonly) BOOL launchCoverShown;

// Seconds Select must be held to open the menu (0 = the hold is off).
+ (NSTimeInterval)holdTime;

// tvOS: use the Siri Remote as a gamepad during the stream (RemoteNavInput).
+ (BOOL)remoteAsController;

// The stream is up: a good time to ask the host what it offers.
- (void)streamStarted;

// The host can show its cursor and take this device's mouse (pointer action).
@property (nonatomic, readonly) BOOL hostSupportsMouseMode;
// Mouse mode is on: the Mouse Mode row offers to turn it off.
@property (nonatomic) BOOL mouseModeOn;
// Tells the host to show its cursor and take the mouse, or to stop.
- (void)sendMouseMode:(BOOL)on;
// A short note over the stream that goes away by itself.
- (void)showHint:(NSString*)text;

// Select is being held: show the ring filling over holdTime, or hide it.
- (void)showHoldProgress:(NSTimeInterval)holdTime;
- (void)hideHoldProgress;

- (void)open;
- (void)close;
// B or the remote's Menu button: back out of a confirmation, else close.
- (void)cancel;

// Controller buttons pressed while the menu has the controllers
// (ControllerSupport capturedButtonsPressed:).
- (void)controllerButtonsPressed:(int)buttons;

// tvOS: the view the focus engine should start on while the menu is open.
- (nullable UIView*)preferredFocusView;

@end

NS_ASSUME_NONNULL_END
