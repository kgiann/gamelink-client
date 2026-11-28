//
//  SelectHoldTracker.h
//  GameLink
//
//  Tells a short press of a controller's Select button (Options/Back/minus)
//  from a long hold that opens the in-stream menu.
//
//  While Select is down on its own, it is held back from the host. Releasing it
//  before the hold time sends the host a short tap; reaching the hold time opens
//  the menu and the host never sees the press. Pressing any other button while
//  Select is down hands Select to the host at once (a chord such as the
//  Start+Select+LB+RB exit combo), and the rest of that press passes through.
//
//  Pure state machine: callers pass the time, so it can be unit tested.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, SelectHoldState) {
    SelectHoldStateIdle,         // Select is up
    SelectHoldStatePending,      // down on its own, held back from the host, timing
    SelectHoldStatePassThrough,  // down and sent to the host (chord, or hold disabled)
    SelectHoldStateConsumed,     // the hold opened the menu; ignored until released
};

typedef NS_ENUM(NSInteger, SelectHoldAction) {
    SelectHoldActionNone,
    SelectHoldActionSendPress,    // set Select for the host now (it stays down)
    SelectHoldActionSendRelease,  // clear Select for the host now
    SelectHoldActionSendTap,      // press Select for the host, release it shortly after
    SelectHoldActionOpenMenu,     // the hold time was reached
};

@interface SelectHoldTracker : NSObject

// Seconds Select must be held to open the menu. 0 disables the hold: Select
// passes straight through with no delay.
@property (nonatomic) NSTimeInterval holdTime;

@property (nonatomic, readonly) SelectHoldState state;

// When the current press started (valid while not idle).
@property (nonatomic, readonly) NSTimeInterval pressTime;

// When the menu opens if Select is still held, or 0 when no hold is timing.
@property (nonatomic, readonly) NSTimeInterval deadline;

- (instancetype)initWithHoldTime:(NSTimeInterval)holdTime;

// Select went down / up. Repeated calls with the same state are ignored.
- (SelectHoldAction)selectPressedAt:(NSTimeInterval)now;
- (SelectHoldAction)selectReleasedAt:(NSTimeInterval)now;

// Another button went down while Select was down.
- (SelectHoldAction)otherButtonPressed;

// Call at (or after) the deadline. Returns OpenMenu once when the hold completes.
- (SelectHoldAction)checkAt:(NSTimeInterval)now;

// Treat the press in progress as used up, so its release sends nothing. Call
// only while Select is down (for example when the menu opens or closes while
// it is held).
- (void)consume;

@end

NS_ASSUME_NONNULL_END
