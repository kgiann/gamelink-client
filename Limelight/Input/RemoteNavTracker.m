//
//  RemoteNavTracker.m
//  GameLink
//

#import "RemoteNavTracker.h"

#define BUTTON_BITS 16

typedef NS_ENUM(NSInteger, ClickState) {
    ClickStateIdle,
    ClickStatePending,   // down, A or Start not decided yet
    ClickStateConsumed,  // Start sent; the release sends nothing
};

@implementation RemoteNavTracker {
    int _holdFlags;                         // held while their input is down
    int _tapFlags;                          // down until their release time
    NSTimeInterval _tapRelease[BUTTON_BITS];
    NSTimeInterval _holdStart[BUTTON_BITS];

    int _ringDown;
    BOOL _menuDown;
    BOOL _guideDown;
    ClickState _click;
    NSTimeInterval _clickDeadline;

    BOOL _touching;
    BOOL _touchSuppressed;                  // ignored until the finger lifts
    float _anchorX, _anchorY;
    int _stepDir;                           // direction of the last step in this touch
    NSTimeInterval _edgeSince;              // 0 when not at the edge
    NSTimeInterval _nextRepeat;             // 0 when not repeating
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _swipeThreshold = 0.3f;
        _edgeEnter = 0.6f;
        _edgeRelease = 0.45f;
        _repeatDelay = 0.5;
        _repeatInterval = 0.15;
        _tapDuration = 0.06;
        _holdTime = 0.6;
    }
    return self;
}

- (int)heldButtons {
    return _holdFlags | _tapFlags;
}

- (NSTimeInterval)deadline {
    NSTimeInterval next = 0;
    for (int i = 0; i < BUTTON_BITS; i++) {
        if ((_tapFlags & (1 << i)) && (next == 0 || _tapRelease[i] < next)) {
            next = _tapRelease[i];
        }
    }
    if (_nextRepeat != 0 && (next == 0 || _nextRepeat < next)) {
        next = _nextRepeat;
    }
    if (_click == ClickStatePending && (next == 0 || _clickDeadline < next)) {
        next = _clickDeadline;
    }
    return next;
}

#pragma mark - Taps

- (void)tap:(int)button at:(NSTimeInterval)time {
    if (self.heldButtons & button) {
        // Already down: a second press now would not reach the host as one.
        return;
    }
    _tapFlags |= button;
    for (int i = 0; i < BUTTON_BITS; i++) {
        if (button & (1 << i)) {
            _tapRelease[i] = time + _tapDuration;
        }
    }
}

- (void)pressHold:(int)button at:(NSTimeInterval)time {
    _holdFlags |= button;
    _tapFlags &= ~button;
    for (int i = 0; i < BUTTON_BITS; i++) {
        if (button & (1 << i)) {
            _holdStart[i] = time;
        }
    }
}

// A release sooner than tapDuration after the press (the remote's Menu
// button arrives as a blip of a few ms) keeps the button down until then, so
// the host sees it.
- (void)releaseHold:(int)button at:(NSTimeInterval)time {
    _holdFlags &= ~button;
    for (int i = 0; i < BUTTON_BITS; i++) {
        if ((button & (1 << i)) && time < _holdStart[i] + _tapDuration) {
            _tapFlags |= (1 << i);
            _tapRelease[i] = _holdStart[i] + _tapDuration;
        }
    }
}

- (void)releaseTapsAt:(NSTimeInterval)time {
    for (int i = 0; i < BUTTON_BITS; i++) {
        if ((_tapFlags & (1 << i)) && time >= _tapRelease[i]) {
            _tapFlags &= ~(1 << i);
        }
    }
}

#pragma mark - Touch surface

// How far along the step's direction the finger is.
- (float)positionAlong:(int)dir x:(float)x y:(float)y {
    switch (dir) {
        case RemoteNavButtonRight: return x;
        case RemoteNavButtonLeft:  return -x;
        case RemoteNavButtonUp:    return y;
        case RemoteNavButtonDown:  return -y;
        default:                   return 0;
    }
}

- (void)stopRepeat {
    _edgeSince = 0;
    _nextRepeat = 0;
}

- (void)suppressTouch {
    if (_touching) {
        _touchSuppressed = YES;
    }
    _stepDir = 0;
    [self stopRepeat];
}

- (void)updateEdgeX:(float)x y:(float)y at:(NSTimeInterval)time {
    float along = [self positionAlong:_stepDir x:x y:y];
    if (_edgeSince == 0) {
        if (along >= _edgeEnter) {
            _edgeSince = time;
            _nextRepeat = time + _repeatDelay;
        }
    }
    else if (along < _edgeRelease) {
        [self stopRepeat];
    }
}

- (void)touchX:(float)x y:(float)y at:(NSTimeInterval)time {
    [self releaseTapsAt:time];

    if (x == 0 && y == 0) {
        _touching = NO;
        _touchSuppressed = NO;
        _stepDir = 0;
        [self stopRepeat];
        return;
    }

    if (!_touching) {
        _touching = YES;
        _anchorX = x;
        _anchorY = y;
        _stepDir = 0;
        [self stopRepeat];
        // A finger that lands while the ring or the click is down is pressing it.
        _touchSuppressed = _ringDown != 0 || _click != ClickStateIdle;
        return;
    }
    if (_touchSuppressed) {
        return;
    }

    // Still going the way of the last step: follow the finger, so a turn is
    // measured from where it stopped and drift along the way doesn't count.
    if (_stepDir != 0 &&
        [self positionAlong:_stepDir x:x y:y] > [self positionAlong:_stepDir x:_anchorX y:_anchorY]) {
        _anchorX = x;
        _anchorY = y;
    }

    float dx = x - _anchorX, dy = y - _anchorY;
    float major = MAX(fabsf(dx), fabsf(dy)), minor = MIN(fabsf(dx), fabsf(dy));
    if (major >= _swipeThreshold && major >= 1.3f * minor) {
        int dir;
        if (fabsf(dx) >= fabsf(dy)) {
            dir = dx > 0 ? RemoteNavButtonRight : RemoteNavButtonLeft;
        }
        else {
            dir = dy > 0 ? RemoteNavButtonUp : RemoteNavButtonDown;
        }
        if (dir != _stepDir) {
            [self tap:dir at:time];
            _stepDir = dir;
            _anchorX = x;
            _anchorY = y;
            [self stopRepeat];
        }
    }

    if (_stepDir != 0) {
        [self updateEdgeX:x y:y at:time];
    }
}

#pragma mark - Buttons

- (int)flagForRing:(RemoteNavControl)input {
    switch (input) {
        case RemoteNavControlUp:    return RemoteNavButtonUp;
        case RemoteNavControlDown:  return RemoteNavButtonDown;
        case RemoteNavControlLeft:  return RemoteNavButtonLeft;
        case RemoteNavControlRight: return RemoteNavButtonRight;
        default:                  return 0;
    }
}

- (void)input:(RemoteNavControl)input down:(BOOL)down at:(NSTimeInterval)time {
    [self releaseTapsAt:time];

    switch (input) {
        case RemoteNavControlUp:
        case RemoteNavControlDown:
        case RemoteNavControlLeft:
        case RemoteNavControlRight: {
            int flag = [self flagForRing:input];
            if (down) {
                _ringDown |= flag;
                [self pressHold:flag at:time];
                [self suppressTouch];
            }
            else if (_ringDown & flag) {
                _ringDown &= ~flag;
                [self releaseHold:flag at:time];
            }
            break;
        }

        case RemoteNavControlSelect:
            if (down) {
                // (A consumed click whose release was lost starts over.)
                if (_click != ClickStatePending) {
                    _click = ClickStatePending;
                    _clickDeadline = time + _holdTime;
                    [self suppressTouch];
                }
            }
            else if (_click == ClickStatePending) {
                [self tap:(time >= _clickDeadline ? RemoteNavButtonStart : RemoteNavButtonA) at:time];
                _click = ClickStateIdle;
            }
            else {
                _click = ClickStateIdle;
            }
            break;

        case RemoteNavControlMenu:
            if (down) {
                _menuDown = YES;
                [self pressHold:RemoteNavButtonB at:time];
            }
            else if (_menuDown) {
                _menuDown = NO;
                [self releaseHold:RemoteNavButtonB at:time];
            }
            break;

        case RemoteNavControlGuide:
            if (down) {
                _guideDown = YES;
                [self pressHold:RemoteNavButtonGuide at:time];
            }
            else if (_guideDown) {
                _guideDown = NO;
                [self releaseHold:RemoteNavButtonGuide at:time];
            }
            break;
    }
}

- (void)checkAt:(NSTimeInterval)time {
    [self releaseTapsAt:time];

    if (_click == ClickStatePending && time >= _clickDeadline) {
        [self tap:RemoteNavButtonStart at:time];
        _click = ClickStateConsumed;
    }

    if (_nextRepeat != 0 && time >= _nextRepeat) {
        [self tap:_stepDir at:time];
        _nextRepeat += _repeatInterval;
        if (_nextRepeat <= time) {
            // Called late: don't burst to catch up.
            _nextRepeat = time + _repeatInterval;
        }
    }
}

- (void)reset {
    _holdFlags = 0;
    _tapFlags = 0;
    _ringDown = 0;
    _menuDown = NO;
    _guideDown = NO;
    // A click in progress ends with nothing sent.
    _click = _click == ClickStateIdle ? ClickStateIdle : ClickStateConsumed;
    [self suppressTouch];
}

@end
