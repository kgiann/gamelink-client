//
//  RemoteNavTrackerTests.m
//  GameLinkTests
//

#import <XCTest/XCTest.h>
#import "RemoteNavTracker.h"

@interface RemoteNavTrackerTests : XCTestCase
@end

@implementation RemoteNavTrackerTests {
    RemoteNavTracker* t;
}

- (void)setUp {
    t = [[RemoteNavTracker alloc] init];
}

// Counts the taps of a button: rising edges seen while driving checkAt: from
// `from` to `to` in 10 ms steps.
- (int)tapsOf:(int)button from:(NSTimeInterval)from to:(NSTimeInterval)to wasDown:(BOOL)wasDown {
    int taps = 0;
    BOOL down = wasDown;
    for (NSTimeInterval now = from; now <= to + 1e-9; now += 0.01) {
        [t checkAt:now];
        BOOL isDown = (t.heldButtons & button) != 0;
        if (isDown && !down) {
            taps++;
        }
        down = isDown;
    }
    return taps;
}

#pragma mark - Swipes

- (void)testOneSwipeIsOneStep {
    [t touchX:-0.1f y:0 at:1.0];
    XCTAssertEqual(t.heldButtons, 0);
    [t touchX:0.1f y:0.02f at:1.02];
    XCTAssertEqual(t.heldButtons, 0);
    [t touchX:0.25f y:0.03f at:1.04];
    XCTAssertEqual(t.heldButtons, RemoteNavButtonRight);
    // Keeps going right: no more steps
    [t touchX:0.4f y:0.04f at:1.06];
    [t touchX:0.55f y:0.05f at:1.08];
    XCTAssertEqual([self tapsOf:RemoteNavButtonRight from:1.08 to:1.2 wasDown:YES], 0);
    XCTAssertEqual(t.heldButtons, 0);
    XCTAssertEqual(t.deadline, 0);
    [t touchX:0 y:0 at:1.25];
    XCTAssertEqual(t.heldButtons, 0);
}

- (void)testTapReleasesAfterTapDuration {
    [t touchX:0 y:0.1f at:1.0];
    [t touchX:0 y:-0.25f at:1.05];
    XCTAssertEqual(t.heldButtons, RemoteNavButtonDown);
    XCTAssertEqualWithAccuracy(t.deadline, 1.05 + t.tapDuration, 1e-9);
    [t checkAt:1.05 + t.tapDuration - 0.001];
    XCTAssertEqual(t.heldButtons, RemoteNavButtonDown);
    [t checkAt:1.05 + t.tapDuration];
    XCTAssertEqual(t.heldButtons, 0);
}

- (void)testShortMovementIsNoStep {
    [t touchX:0.1f y:0.1f at:1.0];
    [t touchX:0.3f y:0.15f at:1.1];
    [t touchX:0 y:0 at:1.2];
    XCTAssertEqual(t.heldButtons, 0);
}

- (void)testDiagonalWaitsForADominantAxis {
    [t touchX:0 y:0.01f at:1.0];
    [t touchX:0.3f y:0.3f at:1.05];
    XCTAssertEqual(t.heldButtons, 0);
    [t touchX:0.3f y:0.6f at:1.1];
    XCTAssertEqual(t.heldButtons, RemoteNavButtonUp);
}

- (void)testTurnInTheSameSwipeStepsOnceMore {
    [t touchX:-0.3f y:0 at:1.0];
    [t touchX:0.1f y:0 at:1.05];
    XCTAssertEqual(t.heldButtons, RemoteNavButtonRight);
    [t touchX:0.3f y:0 at:1.1];           // furthest point
    [t checkAt:1.2];
    [t touchX:0.1f y:0 at:1.25];          // 0.2 back: not yet
    XCTAssertEqual(t.heldButtons, 0);
    [t touchX:-0.05f y:0 at:1.3];         // 0.35 back from 0.3
    XCTAssertEqual(t.heldButtons, RemoteNavButtonLeft);
}

- (void)testDriftWhileSwipingIsNotAStep {
    // A long swipe right that drifts up as it goes
    [t touchX:-0.8f y:-0.2f at:1.0];
    for (int i = 1; i <= 8; i++) {
        [t touchX:-0.8f + i * 0.2f y:-0.2f + i * 0.06f at:1.0 + i * 0.02];
    }
    XCTAssertEqual([self tapsOf:RemoteNavButtonUp from:1.2 to:1.3 wasDown:NO], 0);
    XCTAssertEqual(t.heldButtons & RemoteNavButtonUp, 0);
}

- (void)testLiftAndSwipeAgainStepsAgain {
    [t touchX:0 y:0.01f at:1.0];
    [t touchX:0.4f y:0.01f at:1.05];
    [t touchX:0 y:0 at:1.1];
    [t checkAt:1.2];
    XCTAssertEqual(t.heldButtons, 0);
    [t touchX:0 y:0.01f at:1.3];
    [t touchX:0.4f y:0.01f at:1.35];
    XCTAssertEqual(t.heldButtons, RemoteNavButtonRight);
}

#pragma mark - Edge repeat

- (void)testFingerAtTheEdgeRepeats {
    [t touchX:0.2f y:0.01f at:1.0];
    [t touchX:0.7f y:0.01f at:1.05];      // step, already at the edge
    XCTAssertEqual(t.heldButtons, RemoteNavButtonRight);
    XCTAssertEqualWithAccuracy(t.deadline, 1.05 + t.tapDuration, 1e-9);
    // Nothing more before the repeat delay
    XCTAssertEqual([self tapsOf:RemoteNavButtonRight from:1.06 to:1.54 wasDown:YES], 0);
    // Then one every repeatInterval: at 1.55, 1.70, 1.85, 2.00
    XCTAssertEqual([self tapsOf:RemoteNavButtonRight from:1.55 to:2.0 wasDown:NO], 4);
    // Lifting stops it
    [t touchX:0 y:0 at:2.01];
    XCTAssertEqual([self tapsOf:RemoteNavButtonRight from:2.02 to:3.0 wasDown:YES], 0);
    XCTAssertEqual(t.deadline, 0);
}

- (void)testRestingAwayFromTheEdgeDoesNotRepeat {
    [t touchX:-0.4f y:0 at:1.0];
    [t touchX:0.0f y:0.01f at:1.05];
    XCTAssertEqual(t.heldButtons, RemoteNavButtonRight);
    XCTAssertEqual([self tapsOf:RemoteNavButtonRight from:1.06 to:3.0 wasDown:YES], 0);
}

- (void)testReachingTheEdgeLaterStartsTheDelayThen {
    [t touchX:-0.4f y:0 at:1.0];
    [t touchX:0.0f y:0.01f at:1.05];
    [t checkAt:1.5];
    [t touchX:0.65f y:0 at:2.0];
    XCTAssertEqualWithAccuracy(t.deadline, 2.0 + t.repeatDelay, 1e-9);
    XCTAssertEqual([self tapsOf:RemoteNavButtonRight from:2.01 to:2.49 wasDown:NO], 0);
    XCTAssertEqual([self tapsOf:RemoteNavButtonRight from:2.5 to:2.55 wasDown:NO], 1);
}

- (void)testLeavingTheEdgeStopsTheRepeat {
    [t touchX:-0.2f y:0 at:1.0];
    [t touchX:-0.7f y:0 at:1.05];
    XCTAssertEqual(t.heldButtons, RemoteNavButtonLeft);
    XCTAssertEqual([self tapsOf:RemoteNavButtonLeft from:1.06 to:1.6 wasDown:YES], 1);
    [t touchX:-0.5f y:0 at:1.61];         // still beyond the release line
    XCTAssertEqual([self tapsOf:RemoteNavButtonLeft from:1.62 to:1.71 wasDown:NO], 1);
    [t touchX:-0.4f y:0 at:1.72];         // left the edge
    XCTAssertEqual([self tapsOf:RemoteNavButtonLeft from:1.73 to:2.5 wasDown:YES], 0);
}

- (void)testLateCheckDoesNotBurst {
    [t touchX:0 y:0.2f at:1.0];
    [t touchX:0 y:0.7f at:1.05];
    [t checkAt:1.2];
    [t checkAt:3.0];                      // the timer fired very late
    XCTAssertEqual(t.heldButtons, RemoteNavButtonUp);
    XCTAssertEqualWithAccuracy(t.deadline, 3.0 + t.tapDuration, 1e-9);
    [t checkAt:3.0 + t.tapDuration];
    XCTAssertEqualWithAccuracy(t.deadline, 3.0 + t.repeatInterval, 1e-9);
}

#pragma mark - Ring

- (void)testRingPressIsHeld {
    [t input:RemoteNavControlDown down:YES at:1.0];
    XCTAssertEqual(t.heldButtons, RemoteNavButtonDown);
    XCTAssertEqual(t.deadline, 0);
    [t checkAt:5.0];
    XCTAssertEqual(t.heldButtons, RemoteNavButtonDown);
    [t input:RemoteNavControlDown down:NO at:5.1];
    XCTAssertEqual(t.heldButtons, 0);
}

- (void)testTouchDuringRingPressIsNoSwipe {
    [t touchX:0.8f y:0.05f at:1.0];       // finger lands on the right of the ring
    [t input:RemoteNavControlRight down:YES at:1.05];
    [t touchX:0.4f y:0.05f at:1.1];       // rolls back while pressing
    XCTAssertEqual(t.heldButtons, RemoteNavButtonRight);
    [t input:RemoteNavControlRight down:NO at:1.2];
    [t touchX:0.0f y:0.05f at:1.25];
    XCTAssertEqual(t.heldButtons, 0);
    [t touchX:0 y:0 at:1.3];
    // A new touch swipes again
    [t touchX:0.01f y:0.4f at:1.4];
    [t touchX:0.01f y:0.0f at:1.45];
    XCTAssertEqual(t.heldButtons, RemoteNavButtonDown);
}

#pragma mark - Click

- (void)testClickIsATapOfAOnRelease {
    [t input:RemoteNavControlSelect down:YES at:1.0];
    XCTAssertEqual(t.heldButtons, 0);
    XCTAssertEqualWithAccuracy(t.deadline, 1.0 + t.holdTime, 1e-9);
    [t input:RemoteNavControlSelect down:NO at:1.2];
    XCTAssertEqual(t.heldButtons, RemoteNavButtonA);
    [t checkAt:1.2 + t.tapDuration];
    XCTAssertEqual(t.heldButtons, 0);
    XCTAssertEqual(t.deadline, 0);
}

- (void)testHeldClickIsStartAndReleaseSendsNothing {
    [t input:RemoteNavControlSelect down:YES at:1.0];
    [t checkAt:1.0 + t.holdTime - 0.01];
    XCTAssertEqual(t.heldButtons, 0);
    [t checkAt:1.0 + t.holdTime];
    XCTAssertEqual(t.heldButtons, RemoteNavButtonStart);
    [t checkAt:1.0 + t.holdTime + t.tapDuration];
    XCTAssertEqual(t.heldButtons, 0);
    [t input:RemoteNavControlSelect down:NO at:2.5];
    XCTAssertEqual(t.heldButtons, 0);
    XCTAssertEqual(t.deadline, 0);
}

- (void)testReleaseAfterHoldTimeBeforeTheTimerIsStart {
    [t input:RemoteNavControlSelect down:YES at:1.0];
    [t input:RemoteNavControlSelect down:NO at:1.7];
    XCTAssertEqual(t.heldButtons, RemoteNavButtonStart);
}

- (void)testClickingWhileTouchingIsNoSwipe {
    [t touchX:0.1f y:0.1f at:1.0];
    [t input:RemoteNavControlSelect down:YES at:1.05];
    [t touchX:0.5f y:0.1f at:1.1];
    [t input:RemoteNavControlSelect down:NO at:1.15];
    [t touchX:0.6f y:0.1f at:1.2];
    XCTAssertEqual(t.heldButtons, RemoteNavButtonA);
}

#pragma mark - Menu and Guide

- (void)testMenuIsBHeld {
    [t input:RemoteNavControlMenu down:YES at:1.0];
    XCTAssertEqual(t.heldButtons, RemoteNavButtonB);
    [t input:RemoteNavControlMenu down:NO at:1.08];
    XCTAssertEqual(t.heldButtons, 0);
}

- (void)testBlipOfMenuStillReachesTheHost {
    // GameController reports the remote's Menu as down and up 17 ms apart
    [t input:RemoteNavControlMenu down:YES at:1.0];
    [t input:RemoteNavControlMenu down:NO at:1.017];
    XCTAssertEqual(t.heldButtons, RemoteNavButtonB);
    XCTAssertEqualWithAccuracy(t.deadline, 1.0 + t.tapDuration, 1e-9);
    [t checkAt:1.0 + t.tapDuration];
    XCTAssertEqual(t.heldButtons, 0);
}

- (void)testGuideChordWithClick {
    [t input:RemoteNavControlGuide down:YES at:1.0];
    [t input:RemoteNavControlSelect down:YES at:1.2];
    [t input:RemoteNavControlSelect down:NO at:1.3];
    XCTAssertEqual(t.heldButtons, RemoteNavButtonGuide | RemoteNavButtonA);
    [t checkAt:1.3 + t.tapDuration];
    XCTAssertEqual(t.heldButtons, RemoteNavButtonGuide);
    [t input:RemoteNavControlGuide down:NO at:1.5];
    XCTAssertEqual(t.heldButtons, 0);
}

#pragma mark - Reset (stream menu opened)

- (void)testResetReleasesEverythingAndIgnoresStaleReleases {
    [t input:RemoteNavControlMenu down:YES at:1.0];
    [t input:RemoteNavControlLeft down:YES at:1.0];
    [t input:RemoteNavControlSelect down:YES at:1.0];
    [t touchX:0.1f y:0.1f at:1.0];
    [t reset];
    XCTAssertEqual(t.heldButtons, 0);
    XCTAssertEqual(t.deadline, 0);
    [t input:RemoteNavControlSelect down:NO at:1.2];   // the click that chose a menu item
    [t input:RemoteNavControlMenu down:NO at:1.2];
    [t touchX:0.7f y:0.1f at:1.3];                   // same touch: ignored
    XCTAssertEqual(t.heldButtons, 0);
    [t checkAt:3.0];
    XCTAssertEqual(t.heldButtons, 0);
}

- (void)testReleaseWithoutPressIsIgnored {
    [t input:RemoteNavControlSelect down:NO at:1.0];
    [t input:RemoteNavControlUp down:NO at:1.0];
    [t input:RemoteNavControlGuide down:NO at:1.0];
    XCTAssertEqual(t.heldButtons, 0);
    XCTAssertEqual(t.deadline, 0);
}

@end
