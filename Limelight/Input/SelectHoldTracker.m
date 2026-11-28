//
//  SelectHoldTracker.m
//  GameLink
//

#import "SelectHoldTracker.h"

@implementation SelectHoldTracker

- (instancetype)initWithHoldTime:(NSTimeInterval)holdTime {
    self = [super init];
    if (self) {
        _holdTime = holdTime;
        _state = SelectHoldStateIdle;
    }
    return self;
}

- (NSTimeInterval)deadline {
    return _state == SelectHoldStatePending ? _pressTime + _holdTime : 0;
}

- (SelectHoldAction)selectPressedAt:(NSTimeInterval)now {
    if (_state != SelectHoldStateIdle) {
        return SelectHoldActionNone;
    }
    _pressTime = now;
    if (_holdTime <= 0) {
        _state = SelectHoldStatePassThrough;
        return SelectHoldActionSendPress;
    }
    _state = SelectHoldStatePending;
    return SelectHoldActionNone;
}

- (SelectHoldAction)selectReleasedAt:(NSTimeInterval)now {
    SelectHoldState previous = _state;
    _state = SelectHoldStateIdle;
    switch (previous) {
        case SelectHoldStatePending:
            // The release is what tells a short press from a hold; a release at
            // or after the deadline that beat the timer still counts as a hold.
            if (now >= _pressTime + _holdTime) {
                return SelectHoldActionOpenMenu;
            }
            return SelectHoldActionSendTap;
        case SelectHoldStatePassThrough:
            return SelectHoldActionSendRelease;
        case SelectHoldStateConsumed:
        case SelectHoldStateIdle:
            return SelectHoldActionNone;
    }
}

- (SelectHoldAction)otherButtonPressed {
    if (_state != SelectHoldStatePending) {
        return SelectHoldActionNone;
    }
    _state = SelectHoldStatePassThrough;
    return SelectHoldActionSendPress;
}

- (SelectHoldAction)checkAt:(NSTimeInterval)now {
    if (_state != SelectHoldStatePending || now < _pressTime + _holdTime) {
        return SelectHoldActionNone;
    }
    _state = SelectHoldStateConsumed;
    return SelectHoldActionOpenMenu;
}

- (void)consume {
    _state = SelectHoldStateConsumed;
}

@end
