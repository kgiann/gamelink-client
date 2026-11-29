//
//  Controller.h
//  Moonlight
//
//  Created by Cameron Gutman on 2/11/19.
//  Copyright © 2019 Moonlight Game Streaming Project. All rights reserved.
//

#import "HapticContext.h"

@import GameController;
@import CoreHaptics;

@class SelectHoldTracker;

@interface Controller : NSObject

typedef struct {
    float lastX;
    float lastY;
} controller_touch_context_t;

@property (nullable, nonatomic, retain) GCController* gamepad;
@property (nonatomic)                   int playerIndex;
@property (nonatomic)                   int lastButtonFlags;
@property (nonatomic)                   int emulatingButtonFlags;
@property (nonatomic)                   int supportedEmulationFlags;
@property (nonatomic)                   unsigned char lastLeftTrigger;
@property (nonatomic)                   unsigned char lastRightTrigger;
@property (nonatomic)                   short lastLeftStickX;
@property (nonatomic)                   short lastLeftStickY;
@property (nonatomic)                   short lastRightStickX;
@property (nonatomic)                   short lastRightStickY;

@property (nonatomic)                   controller_touch_context_t primaryTouch;
@property (nonatomic)                   controller_touch_context_t secondaryTouch;

@property (nonatomic)                   HapticContext* _Nullable lowFreqMotor;
@property (nonatomic)                   HapticContext* _Nullable highFreqMotor;
@property (nonatomic)                   HapticContext* _Nullable leftTriggerMotor;
@property (nonatomic)                   HapticContext* _Nullable rightTriggerMotor;

@property (nonatomic)                   NSTimer* _Nullable accelTimer;
@property (nonatomic)                   GCAcceleration lastAccelSample;
@property (nonatomic)                   NSTimer* _Nullable gyroTimer;
@property (nonatomic)                   GCRotationRate lastGyroSample;

@property (nonatomic)                   NSTimer* _Nullable batteryTimer;
@property (nonatomic)                   GCDeviceBatteryState lastBatteryState;
@property (nonatomic)                   float lastBatteryLevel;

@property (nonatomic)                   BOOL reportedArrival;
// tvOS: the flags this controller sends for its buttons labelled A and B,
// which the Siri Remote's click and Menu copy while merged into it.
@property (nonatomic)                   int labelAFlag;
@property (nonatomic)                   int labelBFlag;
@property (nonatomic)                   Controller* _Nullable mergedWithController;

// Source-flag -> target-flag remapping for this controller (nil == identity).
@property (nonatomic, retain)           NSDictionary<NSNumber *, NSNumber *>* _Nullable buttonRemap;

// GameLink in-stream menu: hold-Select detection and input capture.
@property (nonatomic, retain)           SelectHoldTracker* _Nullable selectHold;
@property (nonatomic)                   BOOL selectDown;            // physical Select state
@property (nonatomic)                   int suppressedButtonFlags;  // held when the menu closed; kept from the host until released
@property (nonatomic)                   int menuButtonFlags;        // last state the menu saw (buttons + stick directions)
@property (nonatomic)                   int cursorButtonFlags;      // mouse mode: BUTTON_LEFT/RIGHT bits this controller holds
@property (nonatomic)                   int menuStickFlags;         // left stick as d-pad, with hysteresis

@end
