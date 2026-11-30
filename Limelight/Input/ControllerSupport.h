//
//  ControllerSupport.h
//  Moonlight
//
//  Created by Cameron Gutman on 10/20/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "StreamConfiguration.h"
#import "Controller.h"

@class OnScreenControls;

@protocol ControllerSupportDelegate <NSObject>

- (void) gamepadPresenceChanged;
- (void) mousePresenceChanged;
- (void) streamExitRequested;

@optional
// GameLink in-stream menu. All are called on the main thread.
// Select went down on its own and the menu opens after holdTime if it stays down.
- (void) selectHoldStarted:(NSTimeInterval)holdTime;
// The hold ended early (released, chord, or capture began).
- (void) selectHoldCancelled;
// Select was held for the hold time: open the menu.
- (void) selectHoldCompleted;
// While input is captured: buttons that went down (Limelight flags after the
// controller's remap; the left stick also reports UP/DOWN/LEFT/RIGHT_FLAG).
- (void) capturedButtonsPressed:(int)buttons;

@end

@interface ControllerSupport : NSObject

-(id) initWithConfig:(StreamConfiguration*)streamConfig delegate:(id<ControllerSupportDelegate>)delegate;
-(void) connectionEstablished;

-(void) initAutoOnScreenControlMode:(OnScreenControls*)osc;
-(void) cleanup;
-(Controller*) getOscController;

-(void) updateLeftStick:(Controller*)controller x:(short)x y:(short)y;
-(void) updateRightStick:(Controller*)controller x:(short)x y:(short)y;

-(void) updateLeftTrigger:(Controller*)controller left:(unsigned char)left;
-(void) updateRightTrigger:(Controller*)controller right:(unsigned char)right;
-(void) updateTriggers:(Controller*)controller left:(unsigned char)left right:(unsigned char)right;

-(void) updateButtonFlags:(Controller*)controller flags:(int)flags;
-(void) setButtonFlag:(Controller*)controller flags:(int)flags;
-(void) clearButtonFlag:(Controller*)controller flags:(int)flags;

-(void) updateFinished:(Controller*)controller;

-(void) rumble:(unsigned short)controllerNumber lowFreqMotor:(unsigned short)lowFreqMotor highFreqMotor:(unsigned short)highFreqMotor;
-(void) rumbleTriggers:(uint16_t)controllerNumber leftTrigger:(uint16_t)leftTrigger rightTrigger:(uint16_t)rightTrigger;
-(void) setMotionEventState:(uint16_t)controllerNumber motionType:(uint8_t)motionType reportRateHz:(uint16_t)reportRateHz;
-(void) setControllerLed:(uint16_t)controllerNumber r:(uint8_t)r g:(uint8_t)g b:(uint8_t)b;

+(int) getConnectedGamepadMask:(StreamConfiguration*)streamConfig;

// A hardware keyboard or a mouse/trackpad is connected (GCKeyboard / GCMouse).
+(BOOL) hasKeyboardOrMouse;

// A hardware key was pressed or the mouse/trackpad used in this stream. On iPad
// Auto on-screen controls hide for a keyboard or mouse only after this.
-(void) keyboardOrMouseUsed;

-(NSUInteger) getConnectedGamepadCount;

// Seconds Select must be held on its own to open the menu (selectHoldCompleted).
// 0 (the default) turns the hold off and Select passes straight through.
@property (nonatomic) NSTimeInterval selectHoldTime;

// While YES, controller input goes to capturedButtonsPressed: instead of the
// host, and the host sees every controller released. Buttons still held when it
// goes back to NO stay hidden from the host until they are released.
@property (nonatomic) BOOL inputCaptured;

// tvOS: the Siri Remote's buttons (Limelight flags, from RemoteNavInput). They
// are merged into player 1; with no controller there the remote reports an
// Xbox pad of its own, which is removed when a controller takes player 1.
// Ignored while input is captured. Main thread only.
-(void) updateRemoteButtons:(int)flags;

// tvOS: the Siri Remote is in use (RemoteNavInput). While no controller holds
// player 1, the remote's pad is reported as soon as the stream is up, so Steam
// has found it by the time the remote is first used.
@property (nonatomic) BOOL remoteEnabled;

// GameLink mouse mode with a controller (GLMouseMode controllerDrivesCursor):
// controllers stop going to the host as pads (it sees them let go); the left
// stick or d-pad moves the host's cursor, the right stick scrolls, the button
// labelled A clicks and B right-clicks. Holding Select still opens the menu.
// Buttons held when it changes stay hidden until released. Main thread only.
@property (nonatomic) BOOL controllerDrivesCursor;

// Pads that count for mouse mode: connected controllers, plus the on-screen
// controls while they are player 1, plus the Siri Remote when it is a pad.
-(NSUInteger) padCountForMouseMode;

// Mouse mode went off: let go of every mouse button the host may think is
// held (pressed through a real mouse or a controller).
-(void) releaseMouseButtons;

@end
