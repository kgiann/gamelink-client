//
//  ControllerSupport.m
//  Moonlight
//
//  Created by Cameron Gutman on 10/20/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "ControllerSupport.h"
#import "Controller.h"
#import "ControllerButtonRemap.h"
#import "GLControllerTracker.h"
#import "GLHostActionsClient.h"
#import "SelectHoldTracker.h"
#import "RemoteNavTracker.h"
#import "GLMouseMode.h"

#import "OnScreenControls.h"

#import "DataManager.h"
#include "Limelight.h"

@import GameController;
@import AudioToolbox;

static const double MOUSE_SPEED_DIVISOR = 1.25;

// Select tap sent to the host after a short press that was held back. Long
// enough for a game polling once a frame to see it.
#define SELECT_TAP_MS 100

// Left stick as a d-pad while the menu has the controllers.
#define MENU_STICK_PRESS   (0x7FFE * 6 / 10)
#define MENU_STICK_RELEASE (0x7FFE * 35 / 100)

// How long to keep retrying controller arrival after the connection is up
#define ARRIVAL_RETRY_INTERVAL_MS 500
#define ARRIVAL_MAX_RETRIES       10
// How long a controller's arrival waits for the host to take the pads table.
#define PADS_TABLE_WAIT_MS        1000

@implementation ControllerSupport {
    id _controllerConnectObserver;
    id _controllerDisconnectObserver;
    id _mouseConnectObserver;
    id _mouseDisconnectObserver;
    id _keyboardConnectObserver;
    id _keyboardDisconnectObserver;
    
    NSLock *_controllerStreamLock;
    NSMutableDictionary *_controllers;
    id<ControllerSupportDelegate> _delegate;
    
    float accumulatedDeltaX;
    float accumulatedDeltaY;
    float accumulatedScrollX;
    float accumulatedScrollY;
    
    OnScreenControls *_osc;
    // The OSC's virtual controller, merged with player 1. tvOS has no on-screen
    // controls, so there it carries the Siri Remote (updateRemoteButtons:).
    Controller *_oscController;
    // The remote reported player 1 as a pad of its own (no controller there).
    BOOL _remoteOwnsPad;

    // GameLink: the host has been told (or did not answer within
    // PADS_TABLE_WAIT_MS) which controller each pad is (/gamelink/pads).
    // Physical pads' arrivals wait for it, so the host knows the controller
    // before it creates the pad.
    BOOL _padsTableSent;
    BOOL _connected;
    NSUInteger _padsGeneration;
    GLHostActionsClient* _hostClient;
    
#define EMULATING_SELECT     0x1
#define EMULATING_SPECIAL    0x2
    
    // Mouse mode with a controller: the cursor timer, the click buttons the
    // host was last sent, and motion left over below a whole pixel.
    NSTimer* _cursorTimer;
    CFTimeInterval _cursorTimerLast;
    int _cursorButtons;
    double _cursorRemainderX;
    double _cursorRemainderY;
    double _cursorRemainderScroll;

    bool _oscEnabled;
    char _controllerNumbers;
    bool _multiController;
    bool _swapABXYButtons;
}

// UPDATE_BUTTON_FLAG(controller, flag, pressed)
#define UPDATE_BUTTON_FLAG(controller, x, y) \
((y) ? [self setButtonFlag:controller flags:x] : [self clearButtonFlag:controller flags:x])

// Like UPDATE_BUTTON_FLAG, but routes the source flag through the controller's
// remapping table before applying it.
#define UPDATE_REMAP_BUTTON_FLAG(controller, srcFlag, pressed) \
UPDATE_BUTTON_FLAG(controller, [self mapFlag:(srcFlag) forController:(controller)], (pressed))

#define MAX_MAGNITUDE(x, y) (abs(x) > abs(y) ? (x) : (y))

-(void) rumble:(unsigned short)controllerNumber lowFreqMotor:(unsigned short)lowFreqMotor highFreqMotor:(unsigned short)highFreqMotor
{
    Controller* controller = [_controllers objectForKey:[NSNumber numberWithInteger:controllerNumber]];
    if (controller == nil && controllerNumber == 0 && _oscEnabled) {
        // TODO: Rumble emulation for OSC
    }
    if (controller == nil) {
        // No connected controller for this player
        return;
    }
    
    [controller.lowFreqMotor setMotorAmplitude:lowFreqMotor];
    [controller.highFreqMotor setMotorAmplitude:highFreqMotor];
}

-(void) rumbleTriggers:(uint16_t)controllerNumber leftTrigger:(uint16_t)leftTrigger rightTrigger:(uint16_t)rightTrigger
{
    Controller* controller = [_controllers objectForKey:[NSNumber numberWithInteger:controllerNumber]];
    if (controller == nil && controllerNumber == 0 && _oscEnabled) {
        // TODO: Trigger rumble emulation for OSC
    }
    if (controller == nil) {
        // No connected controller for this player
        return;
    }
    
    [controller.leftTriggerMotor setMotorAmplitude:leftTrigger];
    [controller.rightTriggerMotor setMotorAmplitude:rightTrigger];
}

- (void) setMotionEventState:(uint16_t)controllerNumber motionType:(uint8_t)motionType reportRateHz:(uint16_t)reportRateHz
{
    if (@available(iOS 14.0, tvOS 14.0, *)) {
        Controller* controller = [_controllers objectForKey:[NSNumber numberWithInteger:controllerNumber]];
        if (controller == nil) {
            // No connected controller for this player
            return;
        }
        
        if (controller.gamepad.motion == nil) {
            // No motion supported for this controller
            return;
        }
        
        switch (motionType) {
            case LI_MOTION_TYPE_ACCEL:
                [controller.accelTimer invalidate];
                controller.accelTimer = nil;
                                                                
                if (reportRateHz && controller.gamepad.motion.hasGravityAndUserAcceleration) {
                    // Reset the last motion sample
                    GCAcceleration emptyAccelSample = {};
                    controller.lastAccelSample = emptyAccelSample;
                    
                    dispatch_sync(dispatch_get_main_queue(), ^{
                        controller.accelTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 / reportRateHz repeats:YES block:^(NSTimer *timer) {
                            // Don't send duplicate samples
                            GCAcceleration lastAccelSample = controller.lastAccelSample;
                            GCAcceleration accelSample = controller.gamepad.motion.acceleration;
                            if (memcmp(&accelSample, &lastAccelSample, sizeof(accelSample)) == 0) {
                                return;
                            }
                            controller.lastAccelSample = accelSample;
                            
                            // Convert g to m/s^2
                            LiSendControllerMotionEvent((uint8_t)controllerNumber,
                                                        LI_MOTION_TYPE_ACCEL,
                                                        accelSample.x * -9.80665f,
                                                        accelSample.y * -9.80665f,
                                                        accelSample.z * -9.80665f);
                        }];
                    });
                }
                break;
                
            case LI_MOTION_TYPE_GYRO:
                [controller.gyroTimer invalidate];
                controller.gyroTimer = nil;
                
                if (reportRateHz && controller.gamepad.motion.hasRotationRate) {
                    // Reset the last motion sample
                    GCRotationRate emptyGyroSample = {};
                    controller.lastGyroSample = emptyGyroSample;
                    
                    dispatch_sync(dispatch_get_main_queue(), ^{
                        controller.gyroTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 / reportRateHz repeats:YES block:^(NSTimer *timer) {
                            // Don't send duplicate samples
                            GCRotationRate lastGyroSample = controller.lastGyroSample;
                            GCRotationRate gyroSample = controller.gamepad.motion.rotationRate;
                            if (memcmp(&gyroSample, &lastGyroSample, sizeof(gyroSample)) == 0) {
                                return;
                            }
                            controller.lastGyroSample = gyroSample;
                            
                            // Convert rad/s to deg/s
                            LiSendControllerMotionEvent((uint8_t)controllerNumber,
                                                        LI_MOTION_TYPE_GYRO,
                                                        gyroSample.x * 57.2957795f,
                                                        gyroSample.z * 57.2957795f,
                                                        gyroSample.y * -57.2957795f);
                        }];
                    });
                }
                break;
        }
        
        // Set the motion sensor state if they require manual activation
        if (controller.gamepad.motion.sensorsRequireManualActivation) {
            if (controller.gyroTimer || controller.accelTimer) {
                controller.gamepad.motion.sensorsActive = YES;
            }
            else {
                controller.gamepad.motion.sensorsActive = NO;
            }
        }
    }
}

-(void) setControllerLed:(uint16_t)controllerNumber r:(uint8_t)r g:(uint8_t)g b:(uint8_t)b {
    if (@available(iOS 14.0, tvOS 14.0, *)) {
        Controller* controller = [_controllers objectForKey:[NSNumber numberWithInteger:controllerNumber]];
        if (controller == nil) {
            // No connected controller for this player
            return;
        }
        
        if (controller.gamepad.light == nil) {
            // No LED control supported for this controller
            return;
        }
        
        controller.gamepad.light.color = [[GCColor alloc] initWithRed:(r / 255.0f) green:(g / 255.0f) blue:(b / 255.0f)];
    }
}

-(void) updateLeftStick:(Controller*)controller x:(short)x y:(short)y
{
    @synchronized(controller) {
        controller.lastLeftStickX = x;
        controller.lastLeftStickY = y;
    }
}

-(void) updateRightStick:(Controller*)controller x:(short)x y:(short)y
{
    @synchronized(controller) {
        controller.lastRightStickX = x;
        controller.lastRightStickY = y;
    }
}

-(void) updateLeftTrigger:(Controller*)controller left:(unsigned char)left
{
    @synchronized(controller) {
        controller.lastLeftTrigger = left;
    }
}

-(void) updateRightTrigger:(Controller*)controller right:(unsigned char)right
{
    @synchronized(controller) {
        controller.lastRightTrigger = right;
    }
}

-(void) updateTriggers:(Controller*) controller left:(unsigned char)left right:(unsigned char)right
{
    @synchronized(controller) {
        controller.lastLeftTrigger = left;
        controller.lastRightTrigger = right;
    }
}

-(void) handleSpecialCombosReleased:(Controller*)controller releasedButtons:(int)releasedButtons
{
    if ((controller.emulatingButtonFlags & EMULATING_SELECT) && (releasedButtons & (LB_FLAG | PLAY_FLAG))) {
        controller.lastButtonFlags &= ~BACK_FLAG;
        controller.emulatingButtonFlags &= ~EMULATING_SELECT;
    }
    
    if (controller.emulatingButtonFlags & EMULATING_SPECIAL) {
        // If Select is emulated, we use RB+Start to emulate special, otherwise we use Start+Select
        if (controller.supportedEmulationFlags & EMULATING_SELECT) {
            if (releasedButtons & (RB_FLAG | PLAY_FLAG)) {
                controller.lastButtonFlags &= ~SPECIAL_FLAG;
                controller.emulatingButtonFlags &= ~EMULATING_SPECIAL;
            }
        }
        else {
            if (releasedButtons & (BACK_FLAG | PLAY_FLAG)) {
                controller.lastButtonFlags &= ~SPECIAL_FLAG;
                controller.emulatingButtonFlags &= ~EMULATING_SPECIAL;
            }
        }
    }
}

-(void) handleSpecialCombosPressed:(Controller*)controller pressedButtons:(int)pressedButtons
{
    // Special button combos for select and special
    if (controller.lastButtonFlags & PLAY_FLAG) {
        // If LB and start are down, trigger select
        if (controller.lastButtonFlags & LB_FLAG) {
            if (controller.supportedEmulationFlags & EMULATING_SELECT) {
                controller.lastButtonFlags |= BACK_FLAG;
                controller.lastButtonFlags &= ~(pressedButtons & (PLAY_FLAG | LB_FLAG));
                controller.emulatingButtonFlags |= EMULATING_SELECT;
            }
        }
        else if (controller.supportedEmulationFlags & EMULATING_SPECIAL) {
            // If Select is emulated too, use RB+Start to emulate special
            if (controller.supportedEmulationFlags & EMULATING_SELECT) {
                if (controller.lastButtonFlags & RB_FLAG) {
                    controller.lastButtonFlags |= SPECIAL_FLAG;
                    controller.lastButtonFlags &= ~(pressedButtons & (PLAY_FLAG | RB_FLAG));
                    controller.emulatingButtonFlags |= EMULATING_SPECIAL;
                }
            }
            else {
                // If Select is physical, use Start+Select to emulate special
                if (controller.lastButtonFlags & BACK_FLAG) {
                    controller.lastButtonFlags |= SPECIAL_FLAG;
                    controller.lastButtonFlags &= ~(pressedButtons & (PLAY_FLAG | BACK_FLAG));
                    controller.emulatingButtonFlags |= EMULATING_SPECIAL;
                }
            }
        }
    }
}

-(void) updateButtonFlags:(Controller*)controller flags:(int)flags
{
    @synchronized(controller) {
        controller.lastButtonFlags = flags;
        
        // This must be called before handleSpecialCombosPressed
        // because we clear the original button flags there
        int releasedButtons = (controller.lastButtonFlags ^ flags) & ~flags;
        int pressedButtons = (controller.lastButtonFlags ^ flags) & flags;
        
        [self handleSpecialCombosReleased:controller releasedButtons:releasedButtons];
        
        [self handleSpecialCombosPressed:controller pressedButtons:pressedButtons];
    }
}

-(void) setButtonFlag:(Controller*)controller flags:(int)flags
{
    @synchronized(controller) {
        controller.lastButtonFlags |= flags;
        [self handleSpecialCombosPressed:controller pressedButtons:flags];
    }
}

-(void) clearButtonFlag:(Controller*)controller flags:(int)flags
{
    @synchronized(controller) {
        controller.lastButtonFlags &= ~flags;
        [self handleSpecialCombosReleased:controller releasedButtons:flags];
    }
}

-(int) mapFlag:(int)flag forController:(Controller*)controller
{
    NSDictionary<NSNumber *, NSNumber *>* remap = controller.buttonRemap;
    if (remap == nil) {
        return flag;
    }
    NSNumber* mapped = remap[@(flag)];
    return mapped != nil ? mapped.intValue : flag;
}

// The gamepad number the host sees for this controller. Without
// multi-controller support every pad is reported as player 1.
-(uint8_t) hostIndexForController:(Controller*)controller
{
    return _multiController ? (uint8_t)controller.playerIndex : 0;
}

-(uint16_t) getActiveGamepadMask
{
    return (_multiController ? _controllerNumbers : 1) | (_oscEnabled || _remoteOwnsPad ? 1 : 0);
}

#pragma mark - Siri Remote (tvOS)

_Static_assert(RemoteNavButtonUp == UP_FLAG && RemoteNavButtonDown == DOWN_FLAG &&
               RemoteNavButtonLeft == LEFT_FLAG && RemoteNavButtonRight == RIGHT_FLAG &&
               RemoteNavButtonStart == PLAY_FLAG && RemoteNavButtonGuide == SPECIAL_FLAG &&
               RemoteNavButtonA == A_FLAG && RemoteNavButtonB == B_FLAG,
               "RemoteNavButton values must match the Limelight button flags");

-(void) updateRemoteButtons:(int)flags
{
    if (_inputCaptured) {
        return;
    }
    Controller* remote = _oscController;
    Controller* player1 = remote.mergedWithController;
    if (player1 == nil && !_remoteOwnsPad && flags == 0) {
        // Nothing to let go of, and no reason to create a pad for it.
        return;
    }
    @synchronized(remote) {
        remote.lastButtonFlags = flags;
    }
    if (player1 != nil) {
        // updateFinished merges the remote's buttons into player 1's.
        [self updateFinished:player1];
    }
    else {
        if (!_remoteOwnsPad) {
            Log(LOG_I, @"Siri Remote: reporting player 1 (no controller connected)");
            _remoteOwnsPad = YES;
        }
        [self updateFinished:remote];
    }
}

// The buttons of the controller merged into this one, as sent to the host.
// On tvOS that is the Siri Remote, whose click means confirm and Menu means
// back. Whether a given button confirms in Steam depends on the host's pad
// kind, its face-button swap and Steam's own layout settings, none of which
// the client can see. Player 1's own buttons go through all of them, so the
// remote presses whatever player 1's A and B buttons send (labelAFlag and
// labelBFlag): if player 1's labels are right in Steam, so is the remote.
-(int) mergedButtonFlagsFor:(Controller*)controller
{
    int flags = controller.mergedWithController.lastButtonFlags;
#if TARGET_OS_TV
    if (controller.mergedWithController == _oscController &&
        controller.labelAFlag != 0 && controller.labelBFlag != 0) {
        int remote = flags;
        flags &= ~(A_FLAG | B_FLAG);
        flags |= (remote & A_FLAG) ? controller.labelAFlag : 0;
        flags |= (remote & B_FLAG) ? controller.labelBFlag : 0;
    }
#endif
    return flags;
}

#if TARGET_OS_TV
// The flag a face button of this controller sends: the ABXY swap setting
// first, then the controller's remap, as in its valueChangedHandler.
-(int) flagForFaceButton:(GCControllerButtonInput*)button gamepad:(GCExtendedGamepad*)gamepad controller:(Controller*)controller
{
    int flag;
    if (button == gamepad.buttonA) {
        flag = _swapABXYButtons ? B_FLAG : A_FLAG;
    }
    else if (button == gamepad.buttonB) {
        flag = _swapABXYButtons ? A_FLAG : B_FLAG;
    }
    else if (button == gamepad.buttonX) {
        flag = _swapABXYButtons ? Y_FLAG : X_FLAG;
    }
    else {
        flag = _swapABXYButtons ? X_FLAG : Y_FLAG;
    }
    return [self mapFlag:flag forController:controller];
}

// The face button printed with this letter ("a" or "b"), from the symbol
// GameController gives each button (a.circle, b.circle...), or nil.
+(GCControllerButtonInput*) faceButtonLabelled:(NSString*)letter gamepad:(GCExtendedGamepad*)gamepad
{
    if (@available(tvOS 14.0, *)) {
        NSString* prefix = [letter stringByAppendingString:@".circle"];
        for (GCControllerButtonInput* button in @[ gamepad.buttonA, gamepad.buttonB, gamepad.buttonX, gamepad.buttonY ]) {
            if ([button.sfSymbolsName hasPrefix:prefix]) {
                return button;
            }
        }
    }
    return nil;
}

// Work out which flags this controller's A and B labels send, for the remote.
// GameController names each face button by its printed glyph; an 8BitDo in
// Switch mode reports buttonA as "a.circle", i.e. Nintendo pads are mapped by
// label, not position. PlayStation glyphs have no letters: their confirm
// (cross) is buttonA, which is also the fallback.
-(void) findLabelFlagsFor:(Controller*)limeController
{
    GCExtendedGamepad* gamepad = limeController.gamepad.extendedGamepad;
    if (gamepad == nil) {
        limeController.labelAFlag = limeController.labelBFlag = 0;
        return;
    }
    GCControllerButtonInput* labelA = [ControllerSupport faceButtonLabelled:@"a" gamepad:gamepad];
    GCControllerButtonInput* labelB = [ControllerSupport faceButtonLabelled:@"b" gamepad:gamepad];
    BOOL fromSymbols = labelA != nil && labelB != nil && labelA != labelB;
    if (!fromSymbols) {
        labelA = gamepad.buttonA;
        labelB = gamepad.buttonB;
    }
    limeController.labelAFlag = [self flagForFaceButton:labelA gamepad:gamepad controller:limeController];
    limeController.labelBFlag = [self flagForFaceButton:labelB gamepad:gamepad controller:limeController];
    NSString* symbols = @"";
    if (@available(tvOS 14.0, *)) {
        symbols = [NSString stringWithFormat:@", symbols A=%@ B=%@",
                   gamepad.buttonA.sfSymbolsName, gamepad.buttonB.sfSymbolsName];
    }
    Log(LOG_I, @"Siri Remote: player %d's A sends 0x%x, B sends 0x%x (%@%@)",
        limeController.playerIndex, limeController.labelAFlag, limeController.labelBFlag,
        fromSymbols ? @"from button symbols" : @"buttonA/buttonB", symbols);
}
#endif

// No controller holds host pad 0: give it to the remote now rather than on
// its first use (Steam takes seconds to notice a new pad). The caller reports
// the arrival.
-(BOOL) claimPadForRemote
{
    if (!_remoteEnabled || _oscController.mergedWithController != nil ||
        (!_multiController && _controllers.count > 0)) {
        return NO;
    }
    [_controllerStreamLock lock];
    if (!_remoteOwnsPad) {
        Log(LOG_I, @"Siri Remote: reporting player 1 (no controller connected)");
        _remoteOwnsPad = YES;
    }
    [_controllerStreamLock unlock];
    return YES;
}

// A controller is taking host pad 0: remove the remote's pad first, so the
// host creates the controller's own type instead of keeping the remote's.
-(void) releaseRemotePad
{
    [_controllerStreamLock lock];
    @synchronized(_oscController) {
        if (_remoteOwnsPad) {
            _remoteOwnsPad = NO;
            if (_oscController.reportedArrival) {
                Log(LOG_I, @"Siri Remote: giving player 1 to the controller");
                LiSendMultiControllerEvent(0, [self getActiveGamepadMask] & ~1, 0, 0, 0, 0, 0, 0, 0);
                _oscController.reportedArrival = NO;
            }
        }
    }
    [_controllerStreamLock unlock];
}

#pragma mark - Hold Select for the menu, and menu input capture

-(void) setSelectHoldTime:(NSTimeInterval)selectHoldTime
{
    _selectHoldTime = selectHoldTime;
    for (Controller* controller in _controllers.allValues) {
        controller.selectHold.holdTime = selectHoldTime;
    }
}

-(SelectHoldTracker*) selectHoldFor:(Controller*)controller
{
    if (controller.selectHold == nil) {
        controller.selectHold = [[SelectHoldTracker alloc] initWithHoldTime:_selectHoldTime];
    }
    return controller.selectHold;
}

// Buttons other than Select that count as a chord with it.
-(BOOL) otherButtonsDown:(Controller*)controller
{
    int selectFlag = [self mapFlag:BACK_FLAG forController:controller];
    int flags = controller.lastButtonFlags;
    unsigned char lt = controller.lastLeftTrigger, rt = controller.lastRightTrigger;
    if (controller.mergedWithController) {
        flags |= controller.mergedWithController.lastButtonFlags;
        lt = MAX(lt, controller.mergedWithController.lastLeftTrigger);
        rt = MAX(rt, controller.mergedWithController.lastRightTrigger);
    }
    return (flags & ~selectFlag) != 0 || lt > 0x7F || rt > 0x7F;
}

// Called on the main thread (GameController handlers) for every Select change.
// The caller sends the state with updateFinished afterwards.
-(void) handleSelectButton:(Controller*)controller pressed:(BOOL)pressed
{
    if (controller == nil || controller.selectDown == pressed) {
        return;
    }
    controller.selectDown = pressed;
    SelectHoldTracker* tracker = [self selectHoldFor:controller];

    if (_inputCaptured) {
        // The menu has the controller: Select is just a button for it.
        if (!pressed) {
            [tracker selectReleasedAt:CACurrentMediaTime()];
        }
        UPDATE_REMAP_BUTTON_FLAG(controller, BACK_FLAG, pressed);
        return;
    }

    NSTimeInterval now = CACurrentMediaTime();
    SelectHoldAction action;
    if (pressed) {
        action = [tracker selectPressedAt:now];
        // Only a press on its own can become a hold; with other buttons already
        // down it is part of a chord and goes to the host at once.
        if (tracker.state == SelectHoldStatePending && [self otherButtonsDown:controller]) {
            action = [tracker otherButtonPressed];
        }
    }
    else {
        action = [tracker selectReleasedAt:now];
    }
    [self applySelectAction:action controller:controller];

    if (tracker.state == SelectHoldStatePending) {
        [self scheduleSelectHoldCheck:controller];
        NSTimeInterval holdTime = tracker.holdTime;
        [self notifyDelegate:^(id<ControllerSupportDelegate> d) {
            if ([d respondsToSelector:@selector(selectHoldStarted:)]) {
                [d selectHoldStarted:holdTime];
            }
        }];
    }
}

-(void) applySelectAction:(SelectHoldAction)action controller:(Controller*)controller
{
    int selectFlag = [self mapFlag:BACK_FLAG forController:controller];
    switch (action) {
        case SelectHoldActionNone:
            break;

        case SelectHoldActionSendPress:
            [self setButtonFlag:controller flags:selectFlag];
            [self notifySelectHoldCancelled];
            break;

        case SelectHoldActionSendRelease:
            [self clearButtonFlag:controller flags:selectFlag];
            break;

        case SelectHoldActionSendTap: {
            // Press now (the caller's updateFinished sends it), release shortly after.
            [self setButtonFlag:controller flags:selectFlag];
            [self notifySelectHoldCancelled];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, SELECT_TAP_MS * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                SelectHoldState state = controller.selectHold.state;
                // A newer press that already reached the host keeps the flag.
                if (state == SelectHoldStateIdle || state == SelectHoldStatePending) {
                    [self clearButtonFlag:controller flags:selectFlag];
                    [self updateFinished:controller];
                }
            });
            break;
        }

        case SelectHoldActionOpenMenu:
            [self notifyDelegate:^(id<ControllerSupportDelegate> d) {
                if ([d respondsToSelector:@selector(selectHoldCompleted)]) {
                    [d selectHoldCompleted];
                }
            }];
            break;
    }
}

-(void) scheduleSelectHoldCheck:(Controller*)controller
{
    SelectHoldTracker* tracker = controller.selectHold;
    NSTimeInterval delay = MAX(0, tracker.deadline - CACurrentMediaTime());
    NSTimeInterval pressTime = tracker.pressTime;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        // Ignore checks left over from an earlier press.
        if (tracker.state != SelectHoldStatePending || tracker.pressTime != pressTime) {
            return;
        }
        SelectHoldAction action = [tracker checkAt:CACurrentMediaTime() + 0.002];
        if (action == SelectHoldActionNone) {
            [self scheduleSelectHoldCheck:controller];
        }
        else {
            [self applySelectAction:action controller:controller];
        }
    });
}

-(void) notifySelectHoldCancelled
{
    [self notifyDelegate:^(id<ControllerSupportDelegate> d) {
        if ([d respondsToSelector:@selector(selectHoldCancelled)]) {
            [d selectHoldCancelled];
        }
    }];
}

-(void) notifyDelegate:(void (^)(id<ControllerSupportDelegate> delegate))block
{
    dispatch_async(dispatch_get_main_queue(), ^{
        id<ControllerSupportDelegate> delegate = self->_delegate;
        if (delegate != nil) {
            block(delegate);
        }
    });
}

// A chord: another button went down while Select was held back.
-(void) checkSelectChord:(Controller*)controller
{
    SelectHoldTracker* tracker = controller.selectHold;
    if (tracker.state == SelectHoldStatePending && [self otherButtonsDown:controller]) {
        [self applySelectAction:[tracker otherButtonPressed] controller:controller];
    }
}

// Buttons as the menu sees them: the controller's mapped flags plus the left
// stick as a d-pad.
-(int) menuFlagsFor:(Controller*)controller
{
    int flags = controller.lastButtonFlags;
    short x = controller.lastLeftStickX, y = controller.lastLeftStickY;
    if (controller.mergedWithController) {
        flags |= controller.mergedWithController.lastButtonFlags;
        x = MAX_MAGNITUDE(x, controller.mergedWithController.lastLeftStickX);
        y = MAX_MAGNITUDE(y, controller.mergedWithController.lastLeftStickY);
    }

    int stick = controller.menuStickFlags;
    if (y > MENU_STICK_PRESS) { stick = (stick & ~DOWN_FLAG) | UP_FLAG; }
    else if (y < -MENU_STICK_PRESS) { stick = (stick & ~UP_FLAG) | DOWN_FLAG; }
    else if (abs(y) < MENU_STICK_RELEASE) { stick &= ~(UP_FLAG | DOWN_FLAG); }
    if (x > MENU_STICK_PRESS) { stick = (stick & ~LEFT_FLAG) | RIGHT_FLAG; }
    else if (x < -MENU_STICK_PRESS) { stick = (stick & ~RIGHT_FLAG) | LEFT_FLAG; }
    else if (abs(x) < MENU_STICK_RELEASE) { stick &= ~(LEFT_FLAG | RIGHT_FLAG); }
    controller.menuStickFlags = stick;

    return flags | stick;
}

-(void) setInputCaptured:(BOOL)inputCaptured
{
    [_controllerStreamLock lock];
    if (_inputCaptured == inputCaptured) {
        [_controllerStreamLock unlock];
        return;
    }
    _inputCaptured = inputCaptured;

    if (inputCaptured) {
        // The Siri Remote lets go too (RemoteNavInput sends nothing meanwhile).
        @synchronized(_oscController) {
            if (_remoteOwnsPad) {
                _oscController.lastButtonFlags = 0;
                if (_oscController.reportedArrival) {
                    LiSendMultiControllerEvent(0, [self getActiveGamepadMask], 0, 0, 0, 0, 0, 0, 0);
                }
            }
        }
    }

    for (Controller* controller in _controllers.allValues) {
        @synchronized(controller) {
            if (inputCaptured) {
                // A press in progress belongs to whatever opened the menu.
                if (controller.selectDown) {
                    [[self selectHoldFor:controller] consume];
                }
                controller.menuStickFlags = 0;
                controller.menuButtonFlags = [self menuFlagsFor:controller];

                // The host sees the controller let go of everything.
                if (controller.reportedArrival) {
                    LiSendMultiControllerEvent([self hostIndexForController:controller], [self getActiveGamepadMask],
                                               0, 0, 0, 0, 0, 0, 0);
                }
            }
            else {
                // Select held while the menu closes: its release must not reach
                // the host either.
                if (controller.selectDown) {
                    controller.lastButtonFlags &= ~[self mapFlag:BACK_FLAG forController:controller];
                    [[self selectHoldFor:controller] consume];
                }
                // Whatever is still held (the A that chose Resume) stays hidden
                // from the host until it is released.
                int held = controller.lastButtonFlags;
                if (controller.mergedWithController) {
                    held |= controller.mergedWithController.lastButtonFlags;
                }
                controller.suppressedButtonFlags = held;
            }
        }
    }
    [_controllerStreamLock unlock];

    if (inputCaptured) {
        [self notifySelectHoldCancelled];
    }
}

#pragma mark - Mouse mode (GameLink)

-(NSUInteger) padCountForMouseMode
{
    return _controllers.count + ([self oscOwnsPad] || _remoteEnabled ? 1 : 0);
}

// Everything a controller holds now, merged inputs included, as sent to the host.
-(int) heldFlagsFor:(Controller*)controller
{
    int held = controller.lastButtonFlags;
    if (controller.mergedWithController) {
        held |= [self mergedButtonFlagsFor:controller];
    }
    return held;
}

-(NSArray<Controller*>*) cursorControllers
{
    NSMutableArray* all = [NSMutableArray arrayWithArray:_controllers.allValues];
    if (_oscController != nil && _oscController.mergedWithController == nil) {
        [all addObject:_oscController];
    }
    return all;
}

-(void) setControllerDrivesCursor:(BOOL)on
{
    [_controllerStreamLock lock];
    if (_controllerDrivesCursor == on) {
        [_controllerStreamLock unlock];
        return;
    }
    _controllerDrivesCursor = on;
    Log(LOG_I, @"Mouse mode: controllers %@ the cursor", on ? @"drive" : @"no longer drive");

    for (Controller* controller in [self cursorControllers]) {
        @synchronized(controller) {
            // What is held now (the A that chose Mouse in the menu) neither
            // clicks nor reaches the host as a pad button until released.
            controller.suppressedButtonFlags = [self heldFlagsFor:controller];
            controller.cursorButtonFlags = 0;
            if (on && controller.reportedArrival && (controller != _oscController || _remoteOwnsPad || [self oscOwnsPad])) {
                // The host sees the pad let go of everything.
                LiSendMultiControllerEvent([self hostIndexForController:controller], [self getActiveGamepadMask],
                                           0, 0, 0, 0, 0, 0, 0);
            }
        }
    }
    if (!on) {
        [self releaseCursorButtonsLocked];
    }
    [_controllerStreamLock unlock];

    [_cursorTimer invalidate];
    _cursorTimer = nil;
    if (on) {
        _cursorRemainderX = _cursorRemainderY = _cursorRemainderScroll = 0;
        _cursorTimerLast = CACurrentMediaTime();
        _cursorTimer = [NSTimer timerWithTimeInterval:1.0 / 120 target:self selector:@selector(cursorTimerFired:) userInfo:nil repeats:YES];
        [[NSRunLoop mainRunLoop] addTimer:_cursorTimer forMode:NSRunLoopCommonModes];
    }
}

-(void) releaseCursorButtonsLocked
{
    if (_cursorButtons & (1 << BUTTON_LEFT)) {
        LiSendMouseButtonEvent(BUTTON_ACTION_RELEASE, BUTTON_LEFT);
    }
    if (_cursorButtons & (1 << BUTTON_RIGHT)) {
        LiSendMouseButtonEvent(BUTTON_ACTION_RELEASE, BUTTON_RIGHT);
    }
    _cursorButtons = 0;
}

-(void) releaseMouseButtons
{
    [_controllerStreamLock lock];
    [self releaseCursorButtonsLocked];
    [_controllerStreamLock unlock];
    for (int button = BUTTON_LEFT; button <= BUTTON_X2; button++) {
        LiSendMouseButtonEvent(BUTTON_ACTION_RELEASE, button);
    }
}

// Called with _controllerStreamLock held and the controller locked.
-(void) updateCursorButtonsLocked:(Controller*)controller
{
    int flags = [self heldFlagsFor:controller];
    if (controller.suppressedButtonFlags) {
        controller.suppressedButtonFlags &= flags;
        flags &= ~controller.suppressedButtonFlags;
    }
    int leftFlag = controller.labelAFlag ?: A_FLAG;
    int rightFlag = controller.labelBFlag ?: B_FLAG;
    controller.cursorButtonFlags = ((flags & leftFlag) ? (1 << BUTTON_LEFT) : 0) |
                                   ((flags & rightFlag) ? (1 << BUTTON_RIGHT) : 0);

    int buttons = 0;
    for (Controller* other in [self cursorControllers]) {
        buttons |= other.cursorButtonFlags;
    }
    int changed = buttons ^ _cursorButtons;
    for (int button = BUTTON_LEFT; button <= BUTTON_RIGHT; button++) {
        if (changed & (1 << button)) {
            LiSendMouseButtonEvent((buttons & (1 << button)) ? BUTTON_ACTION_PRESS : BUTTON_ACTION_RELEASE, button);
        }
    }
    _cursorButtons = buttons;
}

-(void) cursorTimerFired:(NSTimer*)timer
{
    CFTimeInterval now = CACurrentMediaTime();
    double dt = MIN(now - _cursorTimerLast, 0.05);
    _cursorTimerLast = now;
    if (_inputCaptured) {
        return;
    }

    double dx = 0, dy = 0, scroll = 0;
    for (Controller* controller in [self cursorControllers]) {
        @synchronized(controller) {
            int16_t lx = controller.lastLeftStickX, ly = controller.lastLeftStickY;
            int flags = [self heldFlagsFor:controller];
            if (controller.mergedWithController) {
                lx = MAX_MAGNITUDE(lx, controller.mergedWithController.lastLeftStickX);
                ly = MAX_MAGNITUDE(ly, controller.mergedWithController.lastLeftStickY);
            }
            // The d-pad (and the Siri Remote's) moves at three quarters speed.
            const int16_t dpad = 24575;
            if (flags & LEFT_FLAG) lx = -dpad;
            if (flags & RIGHT_FLAG) lx = dpad;
            if (flags & UP_FLAG) ly = dpad;
            if (flags & DOWN_FLAG) ly = -dpad;
            GLStickCursorStep(lx, ly, dt, &dx, &dy);
            GLStickScrollStep(controller.lastRightStickY, dt, &scroll);
        }
    }

    _cursorRemainderX += dx;
    _cursorRemainderY += dy;
    short moveX = (short)_cursorRemainderX;
    short moveY = (short)_cursorRemainderY;
    if (moveX != 0 || moveY != 0) {
        LiSendMouseMoveEvent(moveX, moveY);
        _cursorRemainderX -= moveX;
        _cursorRemainderY -= moveY;
    }
    _cursorRemainderScroll += scroll;
    short scrollAmount = (short)_cursorRemainderScroll;
    if (scrollAmount != 0) {
        LiSendHighResScrollEvent(scrollAmount);
        _cursorRemainderScroll -= scrollAmount;
    }
}

-(void) updateFinished:(Controller*)controller
{
    BOOL exitRequested = NO;
    int menuButtons = 0;
    
    if (!_inputCaptured && [NSThread isMainThread]) {
        [self checkSelectChord:controller];
    }
    
    [_controllerStreamLock lock];
    @synchronized(controller) {
        if (_inputCaptured) {
            // The menu has the controllers: report new presses to it, send nothing.
            int flags = [self menuFlagsFor:controller];
            menuButtons = flags & ~controller.menuButtonFlags;
            controller.menuButtonFlags = flags;
        }
        else if (_controllerDrivesCursor) {
            // Mouse mode: buttons click, sticks move the cursor (cursorTimerFired)
            [self updateCursorButtonsLocked:controller];
        }
        // Handle Start+Select+L1+R1 gamepad quit combo
        else if (controller.lastButtonFlags == (PLAY_FLAG | BACK_FLAG | LB_FLAG | RB_FLAG)) {
            controller.lastButtonFlags = 0;
            exitRequested = YES;
        }
        
        // Only send controller events if we successfully reported controller arrival
        if ([self reportControllerArrival:controller] && !_inputCaptured && !_controllerDrivesCursor) {
            uint32_t buttonFlags = controller.lastButtonFlags;
            uint8_t leftTrigger = controller.lastLeftTrigger;
            uint8_t rightTrigger = controller.lastRightTrigger;
            int16_t leftStickX = controller.lastLeftStickX;
            int16_t leftStickY = controller.lastLeftStickY;
            int16_t rightStickX = controller.lastRightStickX;
            int16_t rightStickY = controller.lastRightStickY;
            
            // If this is merged with another controller, combine the inputs
            if (controller.mergedWithController) {
                buttonFlags |= [self mergedButtonFlagsFor:controller];
                leftTrigger = MAX(leftTrigger, controller.mergedWithController.lastLeftTrigger);
                rightTrigger = MAX(rightTrigger, controller.mergedWithController.lastRightTrigger);
                leftStickX = MAX_MAGNITUDE(leftStickX, controller.mergedWithController.lastLeftStickX);
                leftStickY = MAX_MAGNITUDE(leftStickY, controller.mergedWithController.lastLeftStickY);
                rightStickX = MAX_MAGNITUDE(rightStickX, controller.mergedWithController.lastRightStickX);
                rightStickY = MAX_MAGNITUDE(rightStickY, controller.mergedWithController.lastRightStickY);
            }
            
            // Buttons held when the menu closed stay hidden until released
            if (controller.suppressedButtonFlags) {
                controller.suppressedButtonFlags &= buttonFlags;
                if (controller.mergedWithController) {
                    controller.mergedWithController.suppressedButtonFlags &= buttonFlags;
                }
                buttonFlags &= ~controller.suppressedButtonFlags;
            }
            
            // Player 1 is always present for OSC
            LiSendMultiControllerEvent([self hostIndexForController:controller], [self getActiveGamepadMask],
                                       buttonFlags, leftTrigger, rightTrigger,
                                       leftStickX, leftStickY, rightStickX, rightStickY);
        }
    }
    [_controllerStreamLock unlock];
    
    if (exitRequested) {
        // Invoke the delegate callback on the main thread
        dispatch_async(dispatch_get_main_queue(), ^{
            [self->_delegate streamExitRequested];
        });
    }
    else if (menuButtons != 0) {
        [self notifyDelegate:^(id<ControllerSupportDelegate> d) {
            if ([d respondsToSelector:@selector(capturedButtonsPressed:)]) {
                [d capturedButtonsPressed:menuButtons];
            }
        }];
    }
}

// A keyboard or mouse was used during this stream (GameLink, iPad: see below).
static BOOL sKeyboardOrMouseUsed;

// Whether a keyboard or mouse makes Auto hide the on-screen controls. GameLink:
// not on iPhone, which reports a mouse with none attached (an iPhone 17 Pro:
// "CoreDevice touchscreenGesture", from its developer connection to a Mac); a
// phone is played by touch. On iPad only once one is used in the stream: an
// iPad Air (M3) showed no controls with nothing in use (a paired keyboard or
// mouse that is idle, or a phantom like the iPhone's).
+(BOOL) keyboardOrMouseHidesOnScreenControls {
#if TARGET_OS_TV
    return [ControllerSupport hasKeyboardOrMouse];
#else
    return UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone && sKeyboardOrMouseUsed && [ControllerSupport hasKeyboardOrMouse];
#endif
}

// A key was pressed or the mouse moved/clicked: from now on in this stream a
// keyboard or mouse hides Auto on-screen controls (iPad).
-(void) keyboardOrMouseUsed {
    if (sKeyboardOrMouseUsed) {
        return;
    }
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self keyboardOrMouseUsed];
        });
        return;
    }
    sKeyboardOrMouseUsed = YES;
    Log(LOG_I, @"Keyboard or mouse used");
    [self updateAutoOnScreenControlMode];
}

+(BOOL) hasKeyboardOrMouse {
    if (@available(iOS 14.0, tvOS 14.0, *)) {
        return GCMouse.mice.count > 0 || GCKeyboard.coalescedKeyboard != nil;
    }
    else {
        return NO;
    }
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

-(void) unregisterControllerCallbacks:(GCController*) controller
{
    if (controller != NULL) {
        controller.controllerPausedHandler = NULL;
        
        if (controller.extendedGamepad != NULL) {
            // Re-enable system gestures on the gamepad buttons now
            if (@available(iOS 14.0, tvOS 14.0, *)) {
                for (GCControllerElement* element in controller.physicalInputProfile.allElements) {
                    element.preferredSystemGestureState = GCSystemGestureStateEnabled;
                }
            }
            
            controller.extendedGamepad.valueChangedHandler = NULL;

            // Remove the physical-profile button handlers we installed
            [self setExtendedButtonHandlersForController:controller enable:NO];
        }
    }
}

-(void) initializeControllerHaptics:(Controller*) controller
{
    controller.lowFreqMotor = [HapticContext createContextForLowFreqMotor:controller.gamepad];
    controller.highFreqMotor = [HapticContext createContextForHighFreqMotor:controller.gamepad];
    controller.leftTriggerMotor = [HapticContext createContextForLeftTrigger:controller.gamepad];
    controller.rightTriggerMotor = [HapticContext createContextForRightTrigger:controller.gamepad];
}

-(void) cleanupControllerHaptics:(Controller*) controller
{
    [controller.lowFreqMotor cleanup];
    [controller.highFreqMotor cleanup];
    [controller.leftTriggerMotor cleanup];
    [controller.rightTriggerMotor cleanup];
}

-(void) cleanupControllerMotion:(Controller*) controller
{
    if (@available(iOS 14.0, tvOS 14.0, *)) {
        // Stop sensor sampling timers
        [controller.gyroTimer invalidate];
        [controller.accelTimer invalidate];
        
        // Disable motion sensors if they require manual activation
        if (controller.gamepad && controller.gamepad.motion && controller.gamepad.motion.sensorsRequireManualActivation) {
            controller.gamepad.motion.sensorsActive = NO;
        }
    }
}

-(void) initializeControllerBattery:(Controller*) controller
{
    if (@available(iOS 14.0, tvOS 14.0, *)) {
        if (controller.gamepad.battery) {
            // Arrival can be reported from a GCD worker thread (input handlers),
            // whose run loop never runs, so a timer scheduled there would fire
            // once and never again. Always schedule it on the main run loop.
            if (![NSThread isMainThread]) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self initializeControllerBattery:controller];
                });
                return;
            }

            // Restart cleanly if arrival is ever re-reported for this controller
            [controller.batteryTimer invalidate];

            // Force the first report even if the state matches the defaults
            controller.lastBatteryLevel = -1.0f;

            uint8_t hostIndex = [self hostIndexForController:controller];

            // Poll for updated battery status every 30 seconds
            controller.batteryTimer = [NSTimer scheduledTimerWithTimeInterval:30 repeats:YES block:^(NSTimer *timer) {
                if (controller.lastBatteryState != controller.gamepad.battery.batteryState ||
                    controller.lastBatteryLevel != controller.gamepad.battery.batteryLevel) {
                    uint8_t batteryState;
                    
                    switch (controller.gamepad.battery.batteryState) {
                        case GCDeviceBatteryStateFull:
                            batteryState = LI_BATTERY_STATE_FULL;
                            break;
                        case GCDeviceBatteryStateCharging:
                            batteryState = LI_BATTERY_STATE_CHARGING;
                            break;
                        case GCDeviceBatteryStateDischarging:
                            batteryState = LI_BATTERY_STATE_DISCHARGING;
                            break;
                        case GCDeviceBatteryStateUnknown:
                        default:
                            batteryState = LI_BATTERY_STATE_UNKNOWN;
                            break;
                    }
                    
                    LiSendControllerBatteryEvent(hostIndex, batteryState, (uint8_t)(controller.gamepad.battery.batteryLevel * 100));
                    
                    controller.lastBatteryState = controller.gamepad.battery.batteryState;
                    controller.lastBatteryLevel = controller.gamepad.battery.batteryLevel;
                }
            }];
            
            // Fire the timer immediately to send the initial battery state
            [controller.batteryTimer fire];
        }
    }
}

-(void) cleanupControllerBattery:(Controller*) controller
{
    if (@available(iOS 14.0, tvOS 14.0, *)) {
        NSTimer* timer = controller.batteryTimer;
        controller.batteryTimer = nil;
        // NSTimer must be invalidated on the thread it was scheduled on (main)
        if ([NSThread isMainThread]) {
            [timer invalidate];
        }
        else {
            dispatch_async(dispatch_get_main_queue(), ^{
                [timer invalidate];
            });
        }
    }
}

-(BOOL) reportControllerArrival:(Controller*) limeController
{
    // Only report arrival once
    if (limeController.reportedArrival) {
        return YES;
    }
    
    uint8_t type = LI_CTYPE_UNKNOWN;
    uint16_t capabilities = 0;
    uint32_t supportedButtonFlags = 0;
    
    GCController *controller = limeController.gamepad;
    if (controller) {
        // This is a physical controller with a corresponding GCController object
        
        // Start is always present
        supportedButtonFlags |= PLAY_FLAG;
        
        // Detect buttons present in the GCExtendedGamepad profile
        if (controller.extendedGamepad.dpad) {
            supportedButtonFlags |= UP_FLAG | DOWN_FLAG | LEFT_FLAG | RIGHT_FLAG;
        }
        if (controller.extendedGamepad.leftShoulder) {
            supportedButtonFlags |= LB_FLAG;
        }
        if (controller.extendedGamepad.rightShoulder) {
            supportedButtonFlags |= RB_FLAG;
        }
        if (@available(iOS 13.0, tvOS 13.0, *)) {
            if (controller.extendedGamepad.buttonOptions) {
                supportedButtonFlags |= BACK_FLAG;
            }
        }
        if (@available(iOS 14.0, tvOS 14.0, *)) {
            if (controller.extendedGamepad.buttonHome) {
                supportedButtonFlags |= SPECIAL_FLAG;
            }
        }
        if (controller.extendedGamepad.buttonA) {
            supportedButtonFlags |= A_FLAG;
        }
        if (controller.extendedGamepad.buttonB) {
            supportedButtonFlags |= B_FLAG;
        }
        if (controller.extendedGamepad.buttonX) {
            supportedButtonFlags |= X_FLAG;
        }
        if (controller.extendedGamepad.buttonY) {
            supportedButtonFlags |= Y_FLAG;
        }
        if (@available(iOS 12.1, tvOS 12.1, *)) {
            if (controller.extendedGamepad.leftThumbstickButton) {
                supportedButtonFlags |= LS_CLK_FLAG;
            }
            if (controller.extendedGamepad.rightThumbstickButton) {
                supportedButtonFlags |= RS_CLK_FLAG;
            }
        }
        
        if (@available(iOS 14.0, tvOS 14.0, *)) {
            // Xbox One/Series controller
            if (controller.physicalInputProfile.buttons[GCInputXboxPaddleOne]) {
                supportedButtonFlags |= PADDLE1_FLAG;
            }
            if (controller.physicalInputProfile.buttons[GCInputXboxPaddleTwo]) {
                supportedButtonFlags |= PADDLE2_FLAG;
            }
            if (controller.physicalInputProfile.buttons[GCInputXboxPaddleThree]) {
                supportedButtonFlags |= PADDLE3_FLAG;
            }
            if (controller.physicalInputProfile.buttons[GCInputXboxPaddleFour]) {
                supportedButtonFlags |= PADDLE4_FLAG;
            }
            if (@available(iOS 15.0, tvOS 15.0, *)) {
                if (controller.physicalInputProfile.buttons[GCInputButtonShare]) {
                    supportedButtonFlags |= MISC_FLAG;
                }
            }
            
            // DualShock/DualSense controller
            if (controller.physicalInputProfile.buttons[GCInputDualShockTouchpadButton]) {
                supportedButtonFlags |= TOUCHPAD_FLAG;
            }
            if (controller.physicalInputProfile.dpads[GCInputDualShockTouchpadOne]) {
                capabilities |= LI_CCAP_TOUCHPAD;
            }
            
            // Detected from the profile class or name strings, unless the user
            // picked a type for this controller in the GameLink settings.
            type = [ControllerButtonRemap reportedTypeForGamepad:controller];
            
            Log(LOG_I, @"Controller detected: player %d, productCategory \"%@\", vendorName \"%@\", type %d (detected %d)",
                limeController.playerIndex, controller.productCategory, controller.vendorName, type,
                [ControllerButtonRemap detectedTypeForGamepad:controller]);
            
            // Detect supported haptics localities
            Log(LOG_I, @"Controller haptics: player %d, %@", limeController.playerIndex,
                controller.haptics == nil ? @"none" :
                [NSString stringWithFormat:@"localities [%@]",
                 [[controller.haptics.supportedLocalities.allObjects sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@", "]]);
            if (controller.haptics) {
                if ([controller.haptics.supportedLocalities containsObject:GCHapticsLocalityHandles]) {
                    capabilities |= LI_CCAP_RUMBLE;
                }
                if ([controller.haptics.supportedLocalities containsObject:GCHapticsLocalityTriggers]) {
                    capabilities |= LI_CCAP_TRIGGER_RUMBLE;
                }
            }
            
            // Detect supported motion sensors
            if (controller.motion) {
                if (controller.motion.hasGravityAndUserAcceleration) {
                    capabilities |= LI_CCAP_ACCEL;
                }
                if (controller.motion.hasRotationRate) {
                    capabilities |= LI_CCAP_GYRO;
                }
            }
            
            // Detect RGB LED support
            if (controller.light) {
                capabilities |= LI_CCAP_RGB_LED;
            }
            
            // Detect battery support
            if (controller.battery) {
                capabilities |= LI_CCAP_BATTERY_STATE;
            }
        }
    }
    else {
        // This is a virtual controller corresponding to our OSC

        // TODO: Support various layouts and button labels on the OSC
        type = LI_CTYPE_XBOX;
        capabilities = 0;
        supportedButtonFlags =
            PLAY_FLAG | BACK_FLAG | UP_FLAG | DOWN_FLAG | LEFT_FLAG | RIGHT_FLAG |
            LB_FLAG | RB_FLAG | LS_CLK_FLAG | RS_CLK_FLAG | A_FLAG | B_FLAG | X_FLAG | Y_FLAG;
#if TARGET_OS_TV
        // The Siri Remote (Play/Pause held is the Guide button)
        supportedButtonFlags |= SPECIAL_FLAG;
#endif
    }

#if TARGET_OS_TV
    if (controller) {
        [self findLabelFlagsFor:limeController];
    }
#endif

    // Physical pads wait until the host has the pads table (sendPadsTableThen:)
    if (controller && !_padsTableSent) {
        return NO;
    }

    // Report the new controller to the host
    // NB: This will fail if the connection hasn't been fully established yet
    // and we will try again later.
    if (LiSendControllerArrivalEvent([self hostIndexForController:limeController],
                                     [self getActiveGamepadMask],
                                     type,
                                     supportedButtonFlags,
                                     capabilities) != 0) {
        return NO;
    }
    
    // Begin polling for battery status
    [self initializeControllerBattery:limeController];
    
    // Remember that we've reported arrival already
    limeController.reportedArrival = YES;
    return YES;
}

-(void) handleControllerTouchpad:(Controller*)controller touch:(GCControllerDirectionPad*)touch index:(int)index
{
    controller_touch_context_t context = index == 0 ? controller.primaryTouch : controller.secondaryTouch;
    
    // This magic is courtesy of SDL
    float normalizedX = (1.0f + touch.xAxis.value) * 0.5f;
    float normalizedY = 1.0f - (1.0f + touch.yAxis.value) * 0.5f;
    
    // If we went from a touch to no touch, generate a touch up event
    if ((context.lastX || context.lastY) && (!touch.xAxis.value && !touch.yAxis.value)) {
        LiSendControllerTouchEvent([self hostIndexForController:controller], LI_TOUCH_EVENT_UP, index, normalizedX, normalizedY, 1.0f);
    }
    else if (touch.xAxis.value || touch.yAxis.value) {
        // If we went from no touch to a touch, generate a touch down event
        if (!context.lastX && !context.lastY) {
            LiSendControllerTouchEvent([self hostIndexForController:controller], LI_TOUCH_EVENT_DOWN, index, normalizedX, normalizedY, 1.0f);
        }
        else if (context.lastX != touch.xAxis.value || context.lastY != touch.yAxis.value) {
            // Otherwise it's just a move
            LiSendControllerTouchEvent([self hostIndexForController:controller], LI_TOUCH_EVENT_MOVE, index, normalizedX, normalizedY, 1.0f);
        }
    }
    
    // We have to assign the whole struct because this is a property rather than a standard
    // field that we could modify through a pointer.
    if (index == 0) {
        controller.primaryTouch = (controller_touch_context_t) {
            touch.xAxis.value,
            touch.yAxis.value
        };
    }
    else {
        controller.secondaryTouch = (controller_touch_context_t) {
            touch.xAxis.value,
            touch.yAxis.value
        };
    }
}

-(void) registerControllerCallbacks:(GCController*) controller
{
    if (controller != NULL) {
        // iOS 13 allows the Start button to behave like a normal button, however
        // older MFi controllers can send an instant down+up event for the start button
        // which means the button will not be down long enough to register on the PC.
        // To work around this issue, use the old controllerPausedHandler if the controller
        // doesn't have a Select button (which indicates it probably doesn't have a proper
        // Start button either).
        BOOL useLegacyPausedHandler = YES;
        if (@available(iOS 13.0, tvOS 13.0, *)) {
            if (controller.extendedGamepad != nil &&
                controller.extendedGamepad.buttonOptions != nil) {
                useLegacyPausedHandler = NO;
            }
        }
        
        if (useLegacyPausedHandler) {
            controller.controllerPausedHandler = ^(GCController *controller) {
                Controller* limeController = [self->_controllers objectForKey:[NSNumber numberWithInteger:controller.playerIndex]];
                
                // Get off the main thread
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
                    [self setButtonFlag:limeController flags:PLAY_FLAG];
                    [self updateFinished:limeController];
                    
                    // Pause for 100 ms
                    usleep(100 * 1000);
                    
                    [self clearButtonFlag:limeController flags:PLAY_FLAG];
                    [self updateFinished:limeController];
                });
            };
        }
        
        if (controller.extendedGamepad != NULL) {
            // Disable system gestures on the gamepad to avoid interfering
            // with in-game controller actions
            if (@available(iOS 14.0, tvOS 14.0, *)) {
                for (GCControllerElement* element in controller.physicalInputProfile.allElements) {
                    element.preferredSystemGestureState = GCSystemGestureStateDisabled;
                }
            }
            
            controller.extendedGamepad.valueChangedHandler = ^(GCExtendedGamepad *gamepad, GCControllerElement *element) {
                Controller* limeController = [self->_controllers objectForKey:[NSNumber numberWithInteger:gamepad.controller.playerIndex]];
                short leftStickX, leftStickY;
                short rightStickX, rightStickY;
                unsigned char leftTrigger, rightTrigger;
                
                if (self->_swapABXYButtons) {
                    UPDATE_REMAP_BUTTON_FLAG(limeController, B_FLAG, gamepad.buttonA.pressed);
                    UPDATE_REMAP_BUTTON_FLAG(limeController, A_FLAG, gamepad.buttonB.pressed);
                    UPDATE_REMAP_BUTTON_FLAG(limeController, Y_FLAG, gamepad.buttonX.pressed);
                    UPDATE_REMAP_BUTTON_FLAG(limeController, X_FLAG, gamepad.buttonY.pressed);
                }
                else {
                    UPDATE_REMAP_BUTTON_FLAG(limeController, A_FLAG, gamepad.buttonA.pressed);
                    UPDATE_REMAP_BUTTON_FLAG(limeController, B_FLAG, gamepad.buttonB.pressed);
                    UPDATE_REMAP_BUTTON_FLAG(limeController, X_FLAG, gamepad.buttonX.pressed);
                    UPDATE_REMAP_BUTTON_FLAG(limeController, Y_FLAG, gamepad.buttonY.pressed);
                }

                UPDATE_REMAP_BUTTON_FLAG(limeController, UP_FLAG, gamepad.dpad.up.pressed);
                UPDATE_REMAP_BUTTON_FLAG(limeController, DOWN_FLAG, gamepad.dpad.down.pressed);
                UPDATE_REMAP_BUTTON_FLAG(limeController, LEFT_FLAG, gamepad.dpad.left.pressed);
                UPDATE_REMAP_BUTTON_FLAG(limeController, RIGHT_FLAG, gamepad.dpad.right.pressed);

                UPDATE_REMAP_BUTTON_FLAG(limeController, LB_FLAG, gamepad.leftShoulder.pressed);
                UPDATE_REMAP_BUTTON_FLAG(limeController, RB_FLAG, gamepad.rightShoulder.pressed);

                // Yay, iOS 12.1 now supports analog stick buttons
                if (@available(iOS 12.1, tvOS 12.1, *)) {
                    if (gamepad.leftThumbstickButton != nil) {
                        UPDATE_REMAP_BUTTON_FLAG(limeController, LS_CLK_FLAG, gamepad.leftThumbstickButton.pressed);
                    }
                    if (gamepad.rightThumbstickButton != nil) {
                        UPDATE_REMAP_BUTTON_FLAG(limeController, RS_CLK_FLAG, gamepad.rightThumbstickButton.pressed);
                    }
                }

                if (@available(iOS 13.0, tvOS 13.0, *)) {
                    // Options button is optional (only present on Xbox One S and PS4 gamepads)
                    if (gamepad.buttonOptions != nil) {
                        // Held back from the host while a menu hold may be starting.
                        [self handleSelectButton:limeController pressed:gamepad.buttonOptions.pressed];

                        // For older MFi gamepads, the menu button will already be handled by
                        // the controllerPausedHandler.
                        UPDATE_REMAP_BUTTON_FLAG(limeController, PLAY_FLAG, gamepad.buttonMenu.pressed);
                    }
                }

                if (@available(iOS 14.0, tvOS 14.0, *)) {
                    // Home/Guide, the Xbox paddles, the Share/Capture button and the
                    // DualSense touchpad button are NOT part of the extended gamepad
                    // profile, so this handler only samples them when some other element
                    // changes. They are instead driven by dedicated pressedChangedHandlers
                    // (see setExtendedButtonHandlersForController:) so isolated presses
                    // register reliably and can be remapped.

                    // DualShock/DualSense touchpad surfaces (touch positions)
                    if (gamepad.controller.physicalInputProfile.dpads[GCInputDualShockTouchpadOne]) {
                        [self handleControllerTouchpad:limeController
                                                 touch:gamepad.controller.physicalInputProfile.dpads[GCInputDualShockTouchpadOne]
                                                 index:0];
                    }
                    if (gamepad.controller.physicalInputProfile.dpads[GCInputDualShockTouchpadTwo]) {
                        [self handleControllerTouchpad:limeController
                                                 touch:gamepad.controller.physicalInputProfile.dpads[GCInputDualShockTouchpadTwo]
                                                 index:1];
                    }
                }
                
                leftStickX = gamepad.leftThumbstick.xAxis.value * 0x7FFE;
                leftStickY = gamepad.leftThumbstick.yAxis.value * 0x7FFE;
                
                rightStickX = gamepad.rightThumbstick.xAxis.value * 0x7FFE;
                rightStickY = gamepad.rightThumbstick.yAxis.value * 0x7FFE;
                
                leftTrigger = gamepad.leftTrigger.value * 0xFF;
                rightTrigger = gamepad.rightTrigger.value * 0xFF;
                
                [self updateLeftStick:limeController x:leftStickX y:leftStickY];
                [self updateRightStick:limeController x:rightStickX y:rightStickY];
                [self updateTriggers:limeController left:leftTrigger right:rightTrigger];
                [self updateFinished:limeController];
            };

            // Wire up the buttons that live only in the physical input profile.
            [self setExtendedButtonHandlersForController:controller enable:YES];
        }
    } else {
        Log(LOG_W, @"Tried to register controller callbacks on NULL controller");
    }
}

// Home/Guide, paddles, the Share/Capture button and the DualSense touchpad button
// are not part of the extended gamepad profile, so we install per-button
// pressedChangedHandlers to guarantee isolated presses are delivered (and can be
// remapped). Pass enable:NO to remove them.
-(void) setExtendedButtonHandlersForController:(GCController*)controller enable:(BOOL)enable
{
    if (@available(iOS 14.0, tvOS 14.0, *)) {
        GCPhysicalInputProfile* profile = controller.physicalInputProfile;
        int playerIndex = (int)controller.playerIndex;

        // Simple momentary buttons: source flag is fixed, target comes from the remap.
        NSDictionary<NSString*, NSNumber*>* simpleButtons = @{
            GCInputButtonHome:              @(MISC_FLAG),
            GCInputXboxPaddleOne:           @(PADDLE1_FLAG),
            GCInputXboxPaddleTwo:           @(PADDLE2_FLAG),
            GCInputXboxPaddleThree:         @(PADDLE3_FLAG),
            GCInputXboxPaddleFour:          @(PADDLE4_FLAG),
            GCInputDualShockTouchpadButton: @(TOUCHPAD_FLAG),
        };

        for (NSString* inputName in simpleButtons) {
            GCControllerButtonInput* button = profile.buttons[inputName];
            if (button == nil) {
                continue;
            }
            if (!enable) {
                button.pressedChangedHandler = nil;
                continue;
            }
            int sourceFlag = simpleButtons[inputName].intValue;
            button.pressedChangedHandler = ^(GCControllerButtonInput* b, float value, BOOL pressed) {
                Controller* lime = [self->_controllers objectForKey:@(playerIndex)];
                if (lime == nil) {
                    return;
                }
                UPDATE_REMAP_BUTTON_FLAG(lime, sourceFlag, pressed);
                [self updateFinished:lime];
            };
        }

        // Share/Capture: momentary if the user remapped it, otherwise the default
        // tap = Guide, double-tap = stream menu behavior.
        if (@available(iOS 15.0, tvOS 15.0, *)) {
            GCControllerButtonInput* shareButton = profile.buttons[GCInputButtonShare];
            if (shareButton != nil) {
                if (!enable) {
                    shareButton.pressedChangedHandler = nil;
                }
                else {
                    shareButton.pressedChangedHandler = ^(GCControllerButtonInput* b, float value, BOOL pressed) {
                        Controller* lime = [self->_controllers objectForKey:@(playerIndex)];
                        if (lime == nil) {
                            return;
                        }
                        int target = [self mapFlag:SPECIAL_FLAG forController:lime];
                        UPDATE_BUTTON_FLAG(lime, target, pressed);
                        [self updateFinished:lime];
                    };
                }
            }
        }
    }
}

-(void) unregisterMouseCallbacks:(GCMouse*)mouse API_AVAILABLE(ios(14.0)) {
    mouse.mouseInput.mouseMovedHandler = nil;
    
    mouse.mouseInput.leftButton.pressedChangedHandler = nil;
    mouse.mouseInput.middleButton.pressedChangedHandler = nil;
    mouse.mouseInput.rightButton.pressedChangedHandler = nil;
    
    for (GCControllerButtonInput* auxButton in mouse.mouseInput.auxiliaryButtons) {
        auxButton.pressedChangedHandler = nil;
    }
    
#if TARGET_OS_TV
    mouse.mouseInput.scroll.xAxis.valueChangedHandler = nil;
    mouse.mouseInput.scroll.yAxis.valueChangedHandler = nil;
#endif
}

-(void) registerMouseCallbacks:(GCMouse*) mouse API_AVAILABLE(ios(14.0)) {
    mouse.mouseInput.mouseMovedHandler = ^(GCMouseInput * _Nonnull mouse, float deltaX, float deltaY) {
        [self keyboardOrMouseUsed];
        if (self->_inputCaptured || !GLMouseForwardingEnabled() || !GLRelativeMouseEnabled()) {
            // The stream menu is open, mouse mode is off, or the pointer is
            // not captured (StreamView sends its position instead)
            return;
        }
        self->accumulatedDeltaX += deltaX / MOUSE_SPEED_DIVISOR;
        self->accumulatedDeltaY += -deltaY / MOUSE_SPEED_DIVISOR;
        
        short truncatedDeltaX = (short)self->accumulatedDeltaX;
        short truncatedDeltaY = (short)self->accumulatedDeltaY;
        
        if (truncatedDeltaX != 0 || truncatedDeltaY != 0) {
            LiSendMouseMoveEvent(truncatedDeltaX, truncatedDeltaY);
            
            self->accumulatedDeltaX -= truncatedDeltaX;
            self->accumulatedDeltaY -= truncatedDeltaY;
        }
    };
    
    mouse.mouseInput.leftButton.pressedChangedHandler = ^(GCControllerButtonInput * _Nonnull button, float value, BOOL pressed) {
        [self keyboardOrMouseUsed];
        if (!(pressed && self->_inputCaptured) && GLMouseForwardingEnabled() && GLRelativeMouseEnabled()) {
            LiSendMouseButtonEvent(pressed ? BUTTON_ACTION_PRESS : BUTTON_ACTION_RELEASE, BUTTON_LEFT);
        }
    };
    mouse.mouseInput.middleButton.pressedChangedHandler = ^(GCControllerButtonInput * _Nonnull button, float value, BOOL pressed) {
        [self keyboardOrMouseUsed];
        if (!(pressed && self->_inputCaptured) && GLMouseForwardingEnabled() && GLRelativeMouseEnabled()) {
            LiSendMouseButtonEvent(pressed ? BUTTON_ACTION_PRESS : BUTTON_ACTION_RELEASE, BUTTON_MIDDLE);
        }
    };
    mouse.mouseInput.rightButton.pressedChangedHandler = ^(GCControllerButtonInput * _Nonnull button, float value, BOOL pressed) {
        [self keyboardOrMouseUsed];
        if (!(pressed && self->_inputCaptured) && GLMouseForwardingEnabled() && GLRelativeMouseEnabled()) {
            LiSendMouseButtonEvent(pressed ? BUTTON_ACTION_PRESS : BUTTON_ACTION_RELEASE, BUTTON_RIGHT);
        }
    };
    
    if (mouse.mouseInput.auxiliaryButtons != nil) {
        if (mouse.mouseInput.auxiliaryButtons.count >= 1) {
            mouse.mouseInput.auxiliaryButtons[0].pressedChangedHandler = ^(GCControllerButtonInput * _Nonnull button, float value, BOOL pressed) {
                if (!(pressed && self->_inputCaptured) && GLMouseForwardingEnabled() && GLRelativeMouseEnabled()) {
                    LiSendMouseButtonEvent(pressed ? BUTTON_ACTION_PRESS : BUTTON_ACTION_RELEASE, BUTTON_X1);
                }
            };
        }
        if (mouse.mouseInput.auxiliaryButtons.count >= 2) {
            mouse.mouseInput.auxiliaryButtons[1].pressedChangedHandler = ^(GCControllerButtonInput * _Nonnull button, float value, BOOL pressed) {
                if (!(pressed && self->_inputCaptured) && GLMouseForwardingEnabled() && GLRelativeMouseEnabled()) {
                    LiSendMouseButtonEvent(pressed ? BUTTON_ACTION_PRESS : BUTTON_ACTION_RELEASE, BUTTON_X2);
                }
            };
        }
    }
    
    // We use UIPanGestureRecognizer on iPadOS because it allows us to distinguish
    // between discrete and continuous scroll events and also works around a bug
    // in iPadOS 15 where discrete scroll events are dropped. tvOS only supports
    // GCMouse for mice, so we will have to just use it and hope for the best.
#if TARGET_OS_TV
    mouse.mouseInput.scroll.xAxis.valueChangedHandler = ^(GCControllerAxisInput * _Nonnull axis, float value) {
        if (self->_inputCaptured || !GLMouseForwardingEnabled()) {
            return;
        }
        self->accumulatedScrollX += value;
        
        short truncatedScrollX = (short)self->accumulatedScrollX;
        
        if (truncatedScrollX != 0) {
            // Direction is reversed from vertical scrolling
            LiSendHighResHScrollEvent(-truncatedScrollX * 20);
            
            self->accumulatedScrollX -= truncatedScrollX;
        }
    };
    mouse.mouseInput.scroll.yAxis.valueChangedHandler = ^(GCControllerAxisInput * _Nonnull axis, float value) {
        if (self->_inputCaptured || !GLMouseForwardingEnabled()) {
            return;
        }
        self->accumulatedScrollY += value;
        
        short truncatedScrollY = (short)self->accumulatedScrollY;
        
        if (truncatedScrollY != 0) {
            LiSendHighResScrollEvent(truncatedScrollY * 20);
            
            self->accumulatedScrollY -= truncatedScrollY;
        }
    };
#endif
}

-(void) updateAutoOnScreenControlMode
{
    // Auto on-screen control support may not be enabled
    if (_osc == NULL) {
        return;
    }
    
    OnScreenControlsLevel level = OnScreenControlsLevelFull;
    
    // We currently stop after the first controller we find.
    // Maybe we'll want to change that logic later.
    for (int i = 0; i < [[GCController controllers] count]; i++) {
        GCController *controller = [GCController controllers][i];
        
        if (controller != NULL) {
            if (controller.extendedGamepad != NULL) {
                level = OnScreenControlsLevelAutoGCExtendedGamepad;
                if (@available(iOS 12.1, tvOS 12.1, *)) {
                    if (controller.extendedGamepad.leftThumbstickButton != nil &&
                        controller.extendedGamepad.rightThumbstickButton != nil) {
                        level = OnScreenControlsLevelAutoGCExtendedGamepadWithStickButtons;
                        if (@available(iOS 13.0, tvOS 13.0, *)) {
                            if (controller.extendedGamepad.buttonOptions != nil) {
                                // Has L3/R3 and Select, so we can show nothing :)
                                level = OnScreenControlsLevelOff;
                            }
                        }
                    }
                }
                break;
            }
        }
    }
    
    // If we didn't find a gamepad present and we have a keyboard or mouse, turn
    // the on-screen controls off to get the overlays out of the way.
    if (level == OnScreenControlsLevelFull && [ControllerSupport keyboardOrMouseHidesOnScreenControls]) {
        level = OnScreenControlsLevelOff;
        
        // Ensure the virtual gamepad disappears to avoid confusing some games.
        // If the mouse and keyboard disconnect later, it will reappear when the
        // first OSC input is received.
        LiSendMultiControllerEvent(0, 0, 0, 0, 0, 0, 0, 0, 0);
    }
    
    // Why the on-screen controls are what they are (GameLink: they did not
    // show on an iPhone with no controller).
    NSMutableArray* names = [NSMutableArray array];
    for (GCController* controller in [GCController controllers]) {
        [names addObject:[NSString stringWithFormat:@"%@ (%@)", controller.vendorName ?: @"?", controller.productCategory ?: @"?"]];
    }
    BOOL keyboard = NO, mouse = NO;
    if (@available(iOS 14.0, tvOS 14.0, *)) {
        keyboard = GCKeyboard.coalescedKeyboard != nil;
        mouse = GCMouse.mice.count > 0;
        for (GCMouse* m in GCMouse.mice) {
            [names addObject:[NSString stringWithFormat:@"mouse %@", m.vendorName ?: @"?"]];
        }
    }
    Log(LOG_I, @"On-screen controls (auto): level %d; devices: %@; keyboard %d, mouse %d",
        (int)level, names.count > 0 ? [names componentsJoinedByString:@", "] : @"none", keyboard, mouse);
    [_osc setLevel:level];
}

-(void) initAutoOnScreenControlMode:(OnScreenControls*)osc
{
    _osc = osc;
    
    [self updateAutoOnScreenControlMode];
}

-(Controller*) assignController:(GCController*)controller {
    for (int i = 0; i < 4; i++) {
        if (!(_controllerNumbers & (1 << i))) {
            _controllerNumbers |= (1 << i);
            controller.playerIndex = i;
            
            Controller* limeController = [[Controller alloc] init];
            limeController.playerIndex = i;
            limeController.supportedEmulationFlags = EMULATING_SPECIAL | EMULATING_SELECT;
            limeController.gamepad = controller;

            // Load any saved button remapping for this controller model
            limeController.buttonRemap = [ControllerButtonRemap mappingForControllerKey:
                                          [ControllerButtonRemap keyForGamepad:controller]];

            // Only player 1 shares state with the OSC. Linking every pad would
            // overwrite the OSC's link and mix player 2's input into player 1.
            if (i == 0) {
                limeController.mergedWithController = _oscController;
                _oscController.mergedWithController = limeController;
            }
            
            if (@available(iOS 13.0, tvOS 13.0, *)) {
                if (controller.extendedGamepad != nil &&
                    controller.extendedGamepad.buttonOptions != nil) {
                    // Disable select button emulation since we have a physical select button
                    limeController.supportedEmulationFlags &= ~EMULATING_SELECT;
                }
            }
            
            if (@available(iOS 14.0, tvOS 14.0, *)) {
                if (controller.extendedGamepad != nil &&
                    controller.extendedGamepad.buttonHome != nil) {
                    // Disable special button emulation since we have a physical special button
                    limeController.supportedEmulationFlags &= ~EMULATING_SPECIAL;
                }
            }
            
            // Prepare controller haptics for use
            [self initializeControllerHaptics:limeController];

            [_controllers setObject:limeController forKey:[NSNumber numberWithInteger:controller.playerIndex]];
            
            Log(LOG_I, @"Assigning controller index: %d", i);
            return limeController;
        }
    }
    
    return nil;
}

-(Controller*) getOscController {
    return _oscController;
}

+(bool) isSupportedGamepad:(GCController*) controller {
    return controller.extendedGamepad != nil;
}

#pragma clang diagnostic pop

+(int) getGamepadCount {
    int count = 0;
    
    for (GCController* controller in [GCController controllers]) {
        if ([ControllerSupport isSupportedGamepad:controller]) {
            count++;
        }
    }
    
    return count;
}

+(int) getConnectedGamepadMask:(StreamConfiguration*)streamConfig {
    int mask = 0;
    
    if (streamConfig.multiController) {
        int i = 0;
        for (GCController* controller in [GCController controllers]) {
            if ([ControllerSupport isSupportedGamepad:controller]) {
                mask |= 1 << i++;
            }
        }
    }
    else {
        // Some games don't deal with having controller reconnected
        // properly so always report controller 1 if not in MC mode
        mask = 0x1;
    }
    
    DataManager* dataMan = [[DataManager alloc] init];
    TemporarySettings* settings = [dataMan getSettings];
    OnScreenControlsLevel level = (OnScreenControlsLevel)[settings.onscreenControls integerValue];
    
    // Even if no gamepads are present, we will always count one if OSC is enabled,
    // or it's set to auto and no keyboard or mouse is present. Absolute touch mode
    // disables the OSC.
    if (level != OnScreenControlsLevelOff && (![ControllerSupport keyboardOrMouseHidesOnScreenControls] || level != OnScreenControlsLevelAuto) && !settings.absoluteTouchMode) {
        mask |= 0x1;
    }
    
    return mask;
}

-(NSUInteger) getConnectedGamepadCount
{
    return _controllers.count;
}

-(id) initWithConfig:(StreamConfiguration*)streamConfig delegate:(id<ControllerSupportDelegate>)delegate
{
    self = [super init];
    
    _controllerStreamLock = [[NSLock alloc] init];
    _controllers = [[NSMutableDictionary alloc] init];
    _controllerNumbers = 0;
    _multiController = streamConfig.multiController;
    _swapABXYButtons = streamConfig.swapABXYButtons;
    _delegate = delegate;
    sKeyboardOrMouseUsed = NO;
    _hostClient = [[GLHostActionsClient alloc] initWithStreamConfig:streamConfig];

    // Player order: connected pads take slots in the order the user chose
    // (GameLink Settings > Controllers). The stream owns playerIndex from here.
    GLControllerTracker* tracker = [GLControllerTracker sharedTracker];
    [tracker start];
    tracker.streamActive = YES;

    _oscController = [[Controller alloc] init];
    _oscController.playerIndex = 0;

    DataManager* dataMan = [[DataManager alloc] init];
    TemporarySettings* oscSettings = [dataMan getSettings];
    // Absolute touch mode turns the on-screen controls off (StreamView).
    _oscEnabled = (OnScreenControlsLevel)[oscSettings.onscreenControls integerValue] != OnScreenControlsLevelOff &&
                  !oscSettings.absoluteTouchMode;
    
    Log(LOG_I, @"Number of supported controllers connected: %d", [ControllerSupport getGamepadCount]);
    Log(LOG_I, @"Multi-controller: %d", _multiController);
    
    for (GCController* controller in tracker.connectedControllersInPlayerOrder) {
        if ([ControllerSupport isSupportedGamepad:controller]) {
            [self assignController:controller];
            [self registerControllerCallbacks:controller];
            
            // Note: We cannot report controller arrival to the host here,
            // because the connection has not been established yet.
        }
    }
    
    if (@available(iOS 14.0, tvOS 14.0, *)) {
        for (GCMouse* mouse in [GCMouse mice]) {
            [self registerMouseCallbacks:mouse];
        }
    }
    
    _controllerConnectObserver = [[NSNotificationCenter defaultCenter] addObserverForName:GCControllerDidConnectNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        Log(LOG_I, @"Controller connected!");
        
        GCController* controller = note.object;
        
        if (![ControllerSupport isSupportedGamepad:controller]) {
            // Ignore micro gamepads and motion controllers
            return;
        }
        
        Controller* limeController = [self assignController:controller];
        if (limeController) {
            if ([self hostIndexForController:limeController] == 0) {
                [self releaseRemotePad];
            }
            
            // Register callbacks on the new controller
            [self registerControllerCallbacks:controller];
            
            // Report the controller arrival to the host if we're connected,
            // once the host knows which controller it is. If the stream isn't
            // up yet, connectionEstablished reports it.
            if (self->_connected) {
                __weak ControllerSupport* weakSelf = self;
                [self sendPadsTableThen:^{
                    [weakSelf reportControllerArrivalLocked:limeController];
                }];
            }
            
            // Re-evaluate the on-screen control mode
            [self updateAutoOnScreenControlMode];
            
            // Notify the delegate
            [self->_delegate gamepadPresenceChanged];
        }
    }];
    _controllerDisconnectObserver = [[NSNotificationCenter defaultCenter] addObserverForName:GCControllerDidDisconnectNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
        Log(LOG_I, @"Controller disconnected!");
        
        GCController* controller = note.object;
        
        if (![ControllerSupport isSupportedGamepad:controller]) {
            // Ignore micro gamepads and motion controllers
            return;
        }
        
        [self unregisterControllerCallbacks:controller];
        
        // Ignore pads we never gave a slot to (more than 4 connected); their
        // playerIndex is unset (-1) or belongs to another controller.
        Controller* limeController = [self->_controllers objectForKey:[NSNumber numberWithInteger:controller.playerIndex]];
        if (limeController == nil || limeController.gamepad != controller) {
            Log(LOG_I, @"Ignoring disconnect of unassigned controller");
            return;
        }
        
        self->_controllerNumbers &= ~(1 << controller.playerIndex);
        Log(LOG_I, @"Unassigning controller index: %ld", (long)controller.playerIndex);
        
        if (limeController) {
            // Stop haptics on this controller
            [self cleanupControllerHaptics:limeController];
            
            // Stop motion reports on this controller
            [self cleanupControllerMotion:limeController];
            
            // Stop battery reports on this controller
            [self cleanupControllerBattery:limeController];
            
            // Disassociate this controller from any controllers merged with it
            if (limeController.mergedWithController) {
                assert(limeController.mergedWithController.mergedWithController == limeController);
                limeController.mergedWithController.mergedWithController = nil;
            }
            
            // Inform the server of the updated active gamepads before removing this controller
            [self updateFinished:limeController];
            [self->_controllers removeObjectForKey:[NSNumber numberWithInteger:controller.playerIndex]];
            
            // Player 1 is free again: the Siri Remote takes it
            if ([self claimPadForRemote]) {
                [self reportControllerArrivalLocked:self->_oscController];
            }
            
            // Re-evaluate the on-screen control mode
            [self updateAutoOnScreenControlMode];
            
            // Notify the delegate
            [self->_delegate gamepadPresenceChanged];
        }
    }];
    
    if (@available(iOS 14.0, tvOS 14.0, *)) {
        _mouseConnectObserver = [[NSNotificationCenter defaultCenter] addObserverForName:GCMouseDidConnectNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
            Log(LOG_I, @"Mouse connected!");
            
            GCMouse* mouse = note.object;
            
            // Register for mouse events
            [self registerMouseCallbacks: mouse];

            // Re-evaluate the on-screen control mode
            [self updateAutoOnScreenControlMode];
            
            // Notify the delegate
            [self->_delegate mousePresenceChanged];
        }];
        _mouseDisconnectObserver = [[NSNotificationCenter defaultCenter] addObserverForName:GCMouseDidDisconnectNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
            Log(LOG_I, @"Mouse disconnected!");
            
            GCMouse* mouse = note.object;
            
            // Unregister for mouse events
            [self unregisterMouseCallbacks: mouse];

            // Re-evaluate the on-screen control mode
            [self updateAutoOnScreenControlMode];
            
            // Notify the delegate
            [self->_delegate mousePresenceChanged];
        }];
        _keyboardConnectObserver = [[NSNotificationCenter defaultCenter] addObserverForName:GCKeyboardDidConnectNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
            Log(LOG_I, @"Keyboard connected!");
            
            // Re-evaluate the on-screen control mode
            [self updateAutoOnScreenControlMode];
        }];
        _keyboardDisconnectObserver = [[NSNotificationCenter defaultCenter] addObserverForName:GCKeyboardDidDisconnectNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
            Log(LOG_I, @"Keyboard disconnected!");

            // Re-evaluate the on-screen control mode
            [self updateAutoOnScreenControlMode];
        }];
    }
    
    return self;
}

// Report arrival under the same locks updateFinished uses, so an input event
// racing with connectionEstablished can't report the same pad twice.
-(BOOL) reportControllerArrivalLocked:(Controller*)controller
{
    BOOL reported;
    [_controllerStreamLock lock];
    @synchronized(controller) {
        reported = [self reportControllerArrival:controller];
    }
    [_controllerStreamLock unlock];
    return reported;
}

// iPhone and iPad: the on-screen controls are player 1 while no controller is
// connected and they are showing. Reported at the start like a physical pad, so
// the host's pad (and Steam's) exists before the first tap; otherwise the
// first taps only create it.
-(BOOL) oscOwnsPad
{
    if (!_oscEnabled || _controllers.count > 0) {
        return NO;
    }
    return _osc == nil || [_osc getLevel] != OnScreenControlsLevelOff;
}

-(void) reportPendingArrivals:(int)attempt
{
    BOOL pending = NO;
    // In slot order, so the host creates (and Steam numbers) the pads in player order
    for (NSNumber* slot in [[_controllers allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
        Controller* controller = _controllers[slot];
        if (![self reportControllerArrivalLocked:controller]) {
            pending = YES;
        }
    }
    if ((_remoteOwnsPad || [self oscOwnsPad]) && ![self reportControllerArrivalLocked:_oscController]) {
        pending = YES;
    }
    
    if (!pending) {
        return;
    }
    if (attempt >= ARRIVAL_MAX_RETRIES) {
        // Input events still retry arrival, so a late pad isn't lost
        Log(LOG_W, @"Controller arrival still pending after %d attempts", attempt);
        return;
    }
    
    __weak ControllerSupport* weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ARRIVAL_RETRY_INTERVAL_MS * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [weakSelf reportPendingArrivals:attempt + 1];
    });
}

-(void) connectionEstablished
{
    // Tell the host about every connected pad right away instead of waiting for
    // the first input, so its virtual pads (with the right type and battery
    // state) exist as soon as the stream starts.
    Log(LOG_I, @"Connection established, reporting %lu controller(s)", (unsigned long)_controllers.count);
    _connected = YES;
    [self claimPadForRemote];
    __weak ControllerSupport* weakSelf = self;
    [self sendPadsTableThen:^{
        [weakSelf reportPendingArrivals:0];
    }];
}

// Tells the host which controller each pad is (GET /gamelink/pads, ignored by
// a host without it), then runs `then` on the main thread: when the host
// answers or after PADS_TABLE_WAIT_MS, whichever comes first. Physical pads'
// arrivals are held until then.
-(void) sendPadsTableThen:(void (^)(void))then
{
    NSMutableArray<NSDictionary*>* entries = [NSMutableArray array];
    for (NSNumber* slot in [[_controllers allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
        Controller* controller = _controllers[slot];
        GLControllerRecord* record = [[GLControllerTracker sharedTracker] recordForController:controller.gamepad];
        if (record == nil) {
            continue;
        }
        NSMutableDictionary* entry = [@{
            @"index": @([self hostIndexForController:controller]),
            @"id": record.identifier,
            @"name": record.name,
            @"type": @([ControllerButtonRemap reportedTypeForGamepad:controller.gamepad]),
        } mutableCopy];
        // The real controller's address: the host can give its pad the same
        // one, so Steam keeps that controller's name and settings.
        NSString* address = [GLControllerRegistry bluetoothAddressFromDeviceID:record.deviceID];
        if (address != nil) {
            entry[@"address"] = address;
        }
        [entries addObject:entry];
        if (!_multiController) {
            break;   // every pad is player 1; only the first is reported
        }
    }
    if (entries.count == 0) {
        _padsTableSent = YES;
        then();
        return;
    }

    _padsTableSent = NO;
    NSUInteger generation = ++_padsGeneration;
    __weak ControllerSupport* weakSelf = self;
    void (^finish)(NSString*) = ^(NSString* how) {
        ControllerSupport* strongSelf = weakSelf;
        if (strongSelf == nil || strongSelf->_padsGeneration != generation || strongSelf->_padsTableSent) {
            return;
        }
        Log(LOG_I, @"Pads table: %@", how);
        strongSelf->_padsTableSent = YES;
        then();
    };
    for (NSDictionary* entry in entries) {
        Log(LOG_I, @"Pads table: player %d is \"%@\" (%@, %@)", [entry[@"index"] intValue] + 1, entry[@"name"], entry[@"id"],
            entry[@"address"] ?: @"no address");
    }
    [_hostClient sendPads:[GLControllerRegistry padsQueryValueForEntries:entries] completion:^(NSInteger statusCode, NSString* error) {
        finish(error == nil ? @"host took it" : [NSString stringWithFormat:@"host did not take it (%ld)", (long)statusCode]);
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, PADS_TABLE_WAIT_MS * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        finish(@"no answer in time");
    });
}

-(void) cleanup
{
    sKeyboardOrMouseUsed = NO;
    
    NSTimer* cursorTimer = _cursorTimer;
    _cursorTimer = nil;
    dispatch_async(dispatch_get_main_queue(), ^{
        [cursorTimer invalidate];
    });
    
    [[NSNotificationCenter defaultCenter] removeObserver:_controllerConnectObserver];
    [[NSNotificationCenter defaultCenter] removeObserver:_controllerDisconnectObserver];
    [[NSNotificationCenter defaultCenter] removeObserver:_mouseConnectObserver];
    [[NSNotificationCenter defaultCenter] removeObserver:_mouseDisconnectObserver];
    [[NSNotificationCenter defaultCenter] removeObserver:_keyboardConnectObserver];
    [[NSNotificationCenter defaultCenter] removeObserver:_keyboardDisconnectObserver];
    
    _controllerConnectObserver = nil;
    _controllerDisconnectObserver = nil;
    _mouseConnectObserver = nil;
    _mouseDisconnectObserver = nil;
    _keyboardConnectObserver = nil;
    _keyboardDisconnectObserver = nil;
    
    _controllerNumbers = 0;
    _connected = NO;
    
    for (Controller* controller in [_controllers allValues]) {
        [self cleanupControllerHaptics:controller];
        [self cleanupControllerMotion:controller];
        [self cleanupControllerBattery:controller];
    }
    [_controllers removeAllObjects];
    
    for (GCController* controller in [GCController controllers]) {
        if ([ControllerSupport isSupportedGamepad:controller]) {
            [self unregisterControllerCallbacks:controller];
        }
    }
    
    if (@available(iOS 14.0, tvOS 14.0, *)) {
        for (GCMouse* mouse in [GCMouse mice]) {
            [self unregisterMouseCallbacks:mouse];
        }
    }

    // Player lights go back to showing the player order
    [GLControllerTracker sharedTracker].streamActive = NO;
}

@end
