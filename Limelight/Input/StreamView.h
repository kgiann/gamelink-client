//
//  StreamView.h
//  Moonlight
//
//  Created by Cameron Gutman on 10/19/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "ControllerSupport.h"
#import "OnScreenControls.h"
#import "Moonlight-Swift.h"
#import "StreamConfiguration.h"
#import "RemoteNavInput.h"

@protocol UserInteractionDelegate <NSObject>

- (void) userInteractionBegan;
- (void) userInteractionEnded;

@optional
// GameLink: Escape held on its own (escapeHoldTime): the ring fills, the hold
// was let go early (Escape went to the host), or it completed (open the menu).
- (void) escapeHoldStarted:(NSTimeInterval)holdTime;
- (void) escapeHoldCancelled;
- (void) escapeHoldCompleted;

@end

#if TARGET_OS_TV
@interface StreamView : UIView <X1KitMouseDelegate, UITextFieldDelegate>
#else
@interface StreamView : UIView <X1KitMouseDelegate, UITextFieldDelegate, UIPointerInteractionDelegate>
#endif

// tvOS (GameLink): the Siri Remote as a gamepad instead of a mouse. Set before
// setupStreamView:, which then leaves out the remote's mouse handling.
@property (nonatomic, strong) RemoteNavInput* remoteNav;

// GameLink: seconds a hardware keyboard's Escape must be held on its own to
// open the stream menu (the interaction delegate's escapeHoldCompleted). A
// short tap still reaches the host, as a tap on release; Escape with a
// modifier or another key goes to the host at once. 0 (the default) sends
// Escape straight through.
@property (nonatomic) NSTimeInterval escapeHoldTime;

- (void) setupStreamView:(ControllerSupport*)controllerSupport
     interactionDelegate:(id<UserInteractionDelegate>)interactionDelegate
                  config:(StreamConfiguration*)streamConfig;
- (void) showOnScreenControls;
- (OnScreenControlsLevel) getCurrentOscState;
// Shows the system keyboard, whose typing goes to the host as key presses, or
// hides it (also the three-finger tap).
- (void) toggleKeyboard;

#if !TARGET_OS_TV
- (void) updateCursorLocation:(CGPoint)location isMouse:(BOOL)isMouse;
#endif

@end
