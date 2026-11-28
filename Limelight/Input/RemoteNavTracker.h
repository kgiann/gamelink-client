//
//  RemoteNavTracker.h
//  GameLink
//
//  Turns the Siri Remote into gamepad buttons for navigating Steam Big Picture.
//
//  - Touch surface: one d-pad step per swipe. A swipe that turns to a new
//    direction steps once more. A finger left near the edge after a step
//    repeats that step after repeatDelay, every repeatInterval.
//  - Ring presses (clickpad remote): the d-pad direction is held while pressed.
//  - Click: A on release, or Start once held for holdTime (then nothing on release).
//  - Menu/Back: B, held while pressed. Guide: held while pressed (the caller
//    taps it when Play/Pause is tapped).
//
//  Pure state machine: callers pass the time, read heldButtons after every
//  call, and call checkAt: by the deadline. Taps release themselves there.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Same values as moonlight-common's button flags.
typedef NS_OPTIONS(int, RemoteNavButton) {
    RemoteNavButtonUp     = 0x0001,
    RemoteNavButtonDown   = 0x0002,
    RemoteNavButtonLeft   = 0x0004,
    RemoteNavButtonRight  = 0x0008,
    RemoteNavButtonStart  = 0x0010,
    RemoteNavButtonGuide  = 0x0400,
    RemoteNavButtonA      = 0x1000,
    RemoteNavButtonB      = 0x2000,
};

typedef NS_ENUM(NSInteger, RemoteNavControl) {
    RemoteNavControlUp,       // ring presses
    RemoteNavControlDown,
    RemoteNavControlLeft,
    RemoteNavControlRight,
    RemoteNavControlSelect,   // click
    RemoteNavControlMenu,     // Menu / Back
    RemoteNavControlGuide,    // Play/Pause tap
};

@interface RemoteNavTracker : NSObject

// Distance (pad units, the pad is -1..1 on each axis) a swipe must travel.
@property (nonatomic) float swipeThreshold;
// Beyond this along the step's direction the finger is "at the edge"; it leaves
// the edge below edgeRelease.
@property (nonatomic) float edgeEnter;
@property (nonatomic) float edgeRelease;
@property (nonatomic) NSTimeInterval repeatDelay;
@property (nonatomic) NSTimeInterval repeatInterval;
// How long a tap holds its button down.
@property (nonatomic) NSTimeInterval tapDuration;
// Click held this long sends Start instead of A.
@property (nonatomic) NSTimeInterval holdTime;

// Buttons the host should see down right now.
@property (nonatomic, readonly) int heldButtons;
// When checkAt: must be called next; 0 when nothing is timed.
@property (nonatomic, readonly) NSTimeInterval deadline;

// Absolute touch position; (0, 0) means no finger on the surface.
- (void)touchX:(float)x y:(float)y at:(NSTimeInterval)time;
- (void)input:(RemoteNavControl)input down:(BOOL)down at:(NSTimeInterval)time;
- (void)checkAt:(NSTimeInterval)time;
// Let go of everything and forget presses in progress (their releases are ignored).
- (void)reset;

@end

NS_ASSUME_NONNULL_END
