//
//  GLMouseMode.h
//  GameLink
//
//  Decides when the stream is in mouse mode: the host shows its cursor and
//  takes mouse input from this device, the pointer is captured (Mac, iPad with
//  a pointer), and a controller's sticks drive the cursor.
//
//  Mouse mode is off unless asked for (the stream menu's Mouse item, or
//  ⌃⌥⇧Z), so no cursor appears in controller play. The one exception is the
//  Mac with no controller connected (automaticWithoutGamepad): mouse mode is on
//  by itself, goes off while a controller is connected, and comes back when the
//  last one leaves, unless the user turned it off themself.
//
//  Pure state: no UIKit or GameController, so it is unit tested.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, GLMouseModeChoice) {
    GLMouseModeChoiceNone,  // the user has not chosen this stream: automatic rules apply
    GLMouseModeChoiceOn,
    GLMouseModeChoiceOff,
};

@interface GLMouseMode : NSObject

// The host serves the pointer action: without it mouse mode is never on.
@property (nonatomic) BOOL hostSupported;

// Mac: on by itself while no controller is connected.
@property (nonatomic) BOOL automaticWithoutGamepad;

// Physical controllers (and the shown on-screen controls) connected.
@property (nonatomic) NSUInteger gamepadCount;

// The stream menu is open: nothing is captured or sent meanwhile.
@property (nonatomic) BOOL menuOpen;

@property (nonatomic, readonly) GLMouseModeChoice choice;

// Mouse mode is on: the host has been (or should be) told so.
@property (nonatomic, readonly) BOOL active;

// Mouse input goes to the host now (active and the menu closed).
@property (nonatomic, readonly) BOOL forwarding;

// Controllers drive the cursor instead of going to the host as pads.
@property (nonatomic, readonly) BOOL controllerDrivesCursor;

// The user's toggle (menu item, ⌃⌥⇧Z): turns mouse mode off when on, on when
// off, and remembers it for the rest of the stream.
- (void)toggle;

// Forget the user's choice (a new stream).
- (void)reset;

@end

// One timer step of a stick driving the cursor: stick values as the host gets
// them (-32768..32767, up is positive), dt in seconds. Adds mouse motion (host
// pixels, down is positive) to *dx/*dy. A dead zone ignores a resting stick;
// past it the speed grows with the square of the deflection, so small pushes
// aim and full pushes cross the screen in about a second.
extern void GLStickCursorStep(int16_t x, int16_t y, double dt, double* dx, double* dy);

// The same for scrolling: adds high-resolution scroll units (120 = one wheel
// notch, positive = up) for a stick's vertical deflection.
extern void GLStickScrollStep(int16_t y, double dt, double* scroll);

// One sample of a finger moving on the Siri Remote's touch surface in mouse
// mode: dx/dy in pad units (the pad is -1..1 on each axis, y up), dt seconds
// since the last sample. Adds host pixels (down is positive) to *outX/*outY.
// Slow strokes move the cursor finely; fast ones are accelerated so a quick
// swipe covers most of a 4K screen.
extern void GLTrackpadStep(double dx, double dy, double dt, double* outX, double* outY);

// Whether any mouse input may go to the host right now. StreamView, the touch
// handlers and ControllerSupport check it before sending mouse events. YES by
// default (the Moonlight targets, which have no mouse mode); GameLink's stream
// sets it from GLMouseMode.forwarding.
extern BOOL GLMouseForwardingEnabled(void);
extern void GLSetMouseForwardingEnabled(BOOL enabled);

// Whether a GCMouse's relative motion and buttons drive the host (the pointer
// is captured) rather than UIKit's pointer position. YES by default (Moonlight).
// GameLink sets it from the scene's pointer lock: an uncaptured Mac or iPad
// pointer sends its position instead, so the host's cursor sits exactly under
// it (and the local pointer is hidden over the video).
extern BOOL GLRelativeMouseEnabled(void);
extern void GLSetRelativeMouseEnabled(BOOL enabled);

NS_ASSUME_NONNULL_END
