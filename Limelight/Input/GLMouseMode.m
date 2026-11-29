//
//  GLMouseMode.m
//  GameLink
//

#import "GLMouseMode.h"
#import <stdatomic.h>
#import <math.h>

static atomic_bool gMouseForwarding = true;

BOOL GLMouseForwardingEnabled(void) {
    return atomic_load(&gMouseForwarding);
}

void GLSetMouseForwardingEnabled(BOOL enabled) {
    atomic_store(&gMouseForwarding, enabled);
}

static atomic_bool gRelativeMouse = true;

BOOL GLRelativeMouseEnabled(void) {
    return atomic_load(&gRelativeMouse);
}

void GLSetRelativeMouseEnabled(BOOL enabled) {
    atomic_store(&gRelativeMouse, enabled);
}

static const double kStickDeadZone = 0.2;        // of full deflection
static const double kCursorMaxSpeed = 1800;      // host pixels per second at full deflection
static const double kScrollMaxSpeed = 1500;      // scroll units (120 a notch) per second

// Deflection past the dead zone, 0..1, squared for fine aim near the centre.
static double GLStickCurve(double magnitude) {
    if (magnitude <= kStickDeadZone) {
        return 0;
    }
    double m = MIN(1.0, (magnitude - kStickDeadZone) / (1.0 - kStickDeadZone));
    return m * m;
}

void GLStickCursorStep(int16_t x, int16_t y, double dt, double* dx, double* dy) {
    double nx = x / 32767.0;
    double ny = y / 32767.0;
    double magnitude = sqrt(nx * nx + ny * ny);
    double speed = GLStickCurve(magnitude) * kCursorMaxSpeed;
    if (speed == 0) {
        return;
    }
    *dx += nx / magnitude * speed * dt;
    *dy += -ny / magnitude * speed * dt;
}

void GLStickScrollStep(int16_t y, double dt, double* scroll) {
    double ny = y / 32767.0;
    double speed = GLStickCurve(fabs(ny)) * kScrollMaxSpeed;
    *scroll += (ny < 0 ? -speed : speed) * dt;
}

static const double kTrackpadGain = 500;         // host pixels per pad unit at moderate speed
static const double kTrackpadMinAccel = 0.5;
static const double kTrackpadMaxAccel = 2.5;

void GLTrackpadStep(double dx, double dy, double dt, double* outX, double* outY) {
    double distance = sqrt(dx * dx + dy * dy);
    if (distance == 0) {
        return;
    }
    double speed = distance / MAX(dt, 0.004);  // pad units per second
    double accel = MIN(kTrackpadMaxAccel, MAX(kTrackpadMinAccel, 0.35 + speed * 0.4));
    *outX += dx * kTrackpadGain * accel;
    *outY += -dy * kTrackpadGain * accel;
}

@implementation GLMouseMode

- (BOOL)active {
    if (!_hostSupported) {
        return NO;
    }
    switch (_choice) {
        case GLMouseModeChoiceOn:
            return YES;
        case GLMouseModeChoiceOff:
            return NO;
        case GLMouseModeChoiceNone:
            return _automaticWithoutGamepad && _gamepadCount == 0;
    }
    return NO;
}

- (BOOL)forwarding {
    return self.active && !_menuOpen;
}

- (BOOL)controllerDrivesCursor {
    return self.forwarding && _gamepadCount > 0;
}

- (void)toggle {
    _choice = self.active ? GLMouseModeChoiceOff : GLMouseModeChoiceOn;
}

- (void)reset {
    _choice = GLMouseModeChoiceNone;
}

@end
