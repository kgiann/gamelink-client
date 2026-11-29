//
//  RemoteNavInput.m
//  GameLink
//

#import "RemoteNavInput.h"
#import "RemoteNavTracker.h"
#import "ControllerSupport.h"
#import "GLMouseMode.h"

#include <Limelight.h>

@import GameController;
@import QuartzCore;

@implementation RemoteNavInput {
    __weak ControllerSupport* _controllerSupport;
    RemoteNavTracker* _tracker;
    NSTimer* _timer;
    int _sentButtons;
    GCController* _remote;
    id _connectObserver;
    id _disconnectObserver;
    BOOL _touchScheduled;

    // Trackpad mode: the last touch sample, and motion below a whole pixel.
    BOOL _padTouching;
    float _lastPadX;
    float _lastPadY;
    CFTimeInterval _lastPadTime;
    double _cursorRemainderX;
    double _cursorRemainderY;
}

- (instancetype)initWithControllerSupport:(ControllerSupport*)controllerSupport {
    self = [super init];
    if (self) {
        _controllerSupport = controllerSupport;
        controllerSupport.remoteEnabled = YES;
        _tracker = [[RemoteNavTracker alloc] init];
        _enabled = YES;

        __weak RemoteNavInput* weakSelf = self;
        _connectObserver = [[NSNotificationCenter defaultCenter] addObserverForName:GCControllerDidConnectNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification* note) {
            [weakSelf findRemote];
        }];
        _disconnectObserver = [[NSNotificationCenter defaultCenter] addObserverForName:GCControllerDidDisconnectNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification* note) {
            RemoteNavInput* strongSelf = weakSelf;
            if (strongSelf != nil && note.object == strongSelf->_remote) {
                [strongSelf detachRemote];
                [strongSelf findRemote];
            }
        }];
        [self findRemote];
    }
    return self;
}

#pragma mark - Touch surface

+ (BOOL)isRemote:(GCController*)controller {
    return controller.microGamepad != nil && controller.extendedGamepad == nil;
}

- (void)findRemote {
    if (_remote != nil) {
        return;
    }
    for (GCController* controller in [GCController controllers]) {
        if ([RemoteNavInput isRemote:controller]) {
            [self attachRemote:controller];
            return;
        }
    }
}

- (void)attachRemote:(GCController*)controller {
    _remote = controller;
    GCMicroGamepad* micro = controller.microGamepad;
    // Where the finger is on the pad (-1..1), not a stick centred where it landed,
    // so a finger resting at the edge can be told from one resting mid-pad.
    micro.reportsAbsoluteDpadValues = YES;
    micro.allowsRotation = NO;
    __weak RemoteNavInput* weakSelf = self;
    micro.dpad.valueChangedHandler = ^(GCControllerDirectionPad* dpad, float x, float y) {
        [weakSelf touchChanged];
    };
    Log(LOG_I, @"Siri Remote navigation: using \"%@\"", controller.vendorName);
}

- (void)detachRemote {
    GCMicroGamepad* micro = _remote.microGamepad;
    micro.dpad.valueChangedHandler = nil;
    micro.reportsAbsoluteDpadValues = NO;
    _remote = nil;
    [_tracker touchX:0 y:0 at:CACurrentMediaTime()];
    [self sync];
}

// GameController reports x and y as separate changes, so a sample taken at the
// first one has the other axis stale (a touch starting at the edge reads as
// (x, 0), a lift as (0, y)). Read both once they have settled.
- (void)touchChanged {
    if (_touchScheduled) {
        return;
    }
    _touchScheduled = YES;
    __weak RemoteNavInput* weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        RemoteNavInput* strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        strongSelf->_touchScheduled = NO;
        GCControllerDirectionPad* dpad = strongSelf->_remote.microGamepad.dpad;
        if (dpad != nil) {
            [strongSelf touchX:dpad.xAxis.value y:dpad.yAxis.value];
        }
    });
}

- (void)touchX:(float)x y:(float)y {
    if (!_enabled) {
        return;
    }
    if (_trackpadMode) {
        [self trackpadX:x y:y];
        return;
    }
    [_tracker touchX:x y:y at:CACurrentMediaTime()];
    [self sync];
}

// The pad reports where the finger is; (0, 0) once it lifts. Motion between
// two samples of one touch moves the cursor, so landing anywhere doesn't jump.
- (void)trackpadX:(float)x y:(float)y {
    CFTimeInterval now = CACurrentMediaTime();
    BOOL touching = x != 0 || y != 0;
    if (touching && _padTouching) {
        GLTrackpadStep(x - _lastPadX, y - _lastPadY, now - _lastPadTime, &_cursorRemainderX, &_cursorRemainderY);
        short moveX = (short)_cursorRemainderX;
        short moveY = (short)_cursorRemainderY;
        if ((moveX != 0 || moveY != 0) && GLMouseForwardingEnabled()) {
            LiSendMouseMoveEvent(moveX, moveY);
        }
        _cursorRemainderX -= moveX;
        _cursorRemainderY -= moveY;
    }
    else {
        _cursorRemainderX = _cursorRemainderY = 0;
    }
    _padTouching = touching;
    _lastPadX = x;
    _lastPadY = y;
    _lastPadTime = now;
}

- (void)setTrackpadMode:(BOOL)trackpadMode {
    if (_trackpadMode == trackpadMode) {
        return;
    }
    // Let go of what the other mode held (a swipe's d-pad press, a click).
    [_tracker reset];
    [self sync];
    _padTouching = NO;
    _trackpadMode = trackpadMode;
    Log(LOG_I, @"Siri Remote: touch surface is a %@", trackpadMode ? @"trackpad" : @"d-pad");
}

#pragma mark - Buttons

- (BOOL)handlePress:(UIPress*)press down:(BOOL)down {
    if (@available(iOS 13.4, tvOS 13.4, *)) {
        if (press.key != nil) {
            return NO;
        }
    }

    RemoteNavControl input;
    switch (press.type) {
        case UIPressTypeUpArrow:    input = RemoteNavControlUp; break;
        case UIPressTypeDownArrow:  input = RemoteNavControlDown; break;
        case UIPressTypeLeftArrow:  input = RemoteNavControlLeft; break;
        case UIPressTypeRightArrow: input = RemoteNavControlRight; break;
        case UIPressTypeSelect:     input = RemoteNavControlSelect; break;
        case UIPressTypeMenu:       return YES; // StreamFrameViewController's recognizer (menuTapped)
        default:                    return NO;
    }
    if (_trackpadMode && input != RemoteNavControlSelect) {
        // A click on the ring is still a click: the finger is wherever it is.
        input = RemoteNavControlSelect;
    }

    // Used even while disabled, so the press doesn't fall through to the
    // keyboard handling and reach the host as arrow keys.
    if (_enabled) {
        [_tracker input:input down:down at:CACurrentMediaTime()];
        [self sync];
    }
    return YES;
}

- (void)menuTapped {
    // The recognizer fires on release: a tap of B (held tapDuration).
    if (!_enabled) {
        return;
    }
    NSTimeInterval now = CACurrentMediaTime();
    [_tracker input:RemoteNavControlMenu down:YES at:now];
    [_tracker input:RemoteNavControlMenu down:NO at:now];
    [self sync];
}

- (void)guideTapped {
    if (!_enabled) {
        return;
    }
    [_tracker input:RemoteNavControlGuide down:YES at:CACurrentMediaTime()];
    [self sync];
    // Long enough for Steam to take it as a press of its button
    __weak RemoteNavInput* weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        RemoteNavInput* strongSelf = weakSelf;
        if (strongSelf != nil) {
            [strongSelf->_tracker input:RemoteNavControlGuide down:NO at:CACurrentMediaTime()];
            [strongSelf sync];
        }
    });
}

- (void)setEnabled:(BOOL)enabled {
    if (_enabled == enabled) {
        return;
    }
    if (!enabled) {
        // Let go before the menu takes the controllers.
        [_tracker reset];
        [self sync];
    }
    _enabled = enabled;
}

#pragma mark - Output

- (void)sync {
    int buttons = _tracker.heldButtons;
    if (buttons != _sentButtons) {
        _sentButtons = buttons;
        [_controllerSupport updateRemoteButtons:buttons];
    }

    [_timer invalidate];
    _timer = nil;
    NSTimeInterval deadline = _tracker.deadline;
    if (deadline > 0) {
        NSTimeInterval delay = MAX(0, deadline - CACurrentMediaTime());
        __weak RemoteNavInput* weakSelf = self;
        _timer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer* timer) {
            [weakSelf timerFired];
        }];
        _timer.tolerance = 0.005;
    }
}

- (void)timerFired {
    _timer = nil;
    [_tracker checkAt:CACurrentMediaTime() + 0.001];
    [self sync];
}

- (void)cleanup {
    [[NSNotificationCenter defaultCenter] removeObserver:_connectObserver];
    [[NSNotificationCenter defaultCenter] removeObserver:_disconnectObserver];
    _connectObserver = nil;
    _disconnectObserver = nil;
    [_timer invalidate];
    _timer = nil;
    if (_remote != nil) {
        GCMicroGamepad* micro = _remote.microGamepad;
        micro.dpad.valueChangedHandler = nil;
        micro.reportsAbsoluteDpadValues = NO;
        _remote = nil;
    }
    [_tracker reset];
    _sentButtons = 0;
}

@end
