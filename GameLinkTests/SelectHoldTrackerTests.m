//
//  SelectHoldTrackerTests.m
//  GameLinkTests
//

#import <XCTest/XCTest.h>
#import "SelectHoldTracker.h"

@interface SelectHoldTrackerTests : XCTestCase
@end

@implementation SelectHoldTrackerTests

- (void)testShortPressIsHeldBackThenSentAsTap {
    SelectHoldTracker* t = [[SelectHoldTracker alloc] initWithHoldTime:1.0];
    XCTAssertEqual([t selectPressedAt:10.0], SelectHoldActionNone);
    XCTAssertEqual(t.state, SelectHoldStatePending);
    XCTAssertEqualWithAccuracy(t.deadline, 11.0, 1e-9);
    XCTAssertEqual([t checkAt:10.5], SelectHoldActionNone);
    XCTAssertEqual([t selectReleasedAt:10.2], SelectHoldActionSendTap);
    XCTAssertEqual(t.state, SelectHoldStateIdle);
    XCTAssertEqual(t.deadline, 0);
}

- (void)testHoldOpensMenuAndReleaseSendsNothing {
    SelectHoldTracker* t = [[SelectHoldTracker alloc] initWithHoldTime:1.0];
    [t selectPressedAt:10.0];
    XCTAssertEqual([t checkAt:10.999], SelectHoldActionNone);
    XCTAssertEqual([t checkAt:11.0], SelectHoldActionOpenMenu);
    XCTAssertEqual(t.state, SelectHoldStateConsumed);
    // Only once
    XCTAssertEqual([t checkAt:12.0], SelectHoldActionNone);
    XCTAssertEqual([t selectReleasedAt:12.5], SelectHoldActionNone);
    XCTAssertEqual(t.state, SelectHoldStateIdle);
}

- (void)testReleaseAfterDeadlineBeforeTimerStillOpensMenu {
    SelectHoldTracker* t = [[SelectHoldTracker alloc] initWithHoldTime:0.5];
    [t selectPressedAt:1.0];
    XCTAssertEqual([t selectReleasedAt:1.6], SelectHoldActionOpenMenu);
    XCTAssertEqual([t checkAt:1.7], SelectHoldActionNone);
}

- (void)testChordSendsSelectAtOnceAndPassesThrough {
    SelectHoldTracker* t = [[SelectHoldTracker alloc] initWithHoldTime:1.0];
    [t selectPressedAt:5.0];
    XCTAssertEqual([t otherButtonPressed], SelectHoldActionSendPress);
    XCTAssertEqual(t.state, SelectHoldStatePassThrough);
    // No menu however long it is held now
    XCTAssertEqual([t checkAt:9.0], SelectHoldActionNone);
    XCTAssertEqual([t otherButtonPressed], SelectHoldActionNone);
    XCTAssertEqual([t selectReleasedAt:9.5], SelectHoldActionSendRelease);
}

- (void)testHoldDisabledPassesStraightThrough {
    SelectHoldTracker* t = [[SelectHoldTracker alloc] initWithHoldTime:0];
    XCTAssertEqual([t selectPressedAt:1.0], SelectHoldActionSendPress);
    XCTAssertEqual(t.state, SelectHoldStatePassThrough);
    XCTAssertEqual(t.deadline, 0);
    XCTAssertEqual([t checkAt:100.0], SelectHoldActionNone);
    XCTAssertEqual([t selectReleasedAt:100.0], SelectHoldActionSendRelease);
}

- (void)testRepeatedEventsAreIgnored {
    SelectHoldTracker* t = [[SelectHoldTracker alloc] initWithHoldTime:1.0];
    XCTAssertEqual([t selectReleasedAt:1.0], SelectHoldActionNone);
    [t selectPressedAt:2.0];
    XCTAssertEqual([t selectPressedAt:2.5], SelectHoldActionNone);
    XCTAssertEqualWithAccuracy(t.pressTime, 2.0, 1e-9);
    XCTAssertEqual([t selectReleasedAt:2.6], SelectHoldActionSendTap);
}

- (void)testConsumeMakesReleaseSilent {
    SelectHoldTracker* t = [[SelectHoldTracker alloc] initWithHoldTime:1.0];
    [t selectPressedAt:1.0];
    [t consume];
    XCTAssertEqual([t checkAt:3.0], SelectHoldActionNone);
    XCTAssertEqual([t selectReleasedAt:3.0], SelectHoldActionNone);

    // Also when the press had already reached the host
    [t selectPressedAt:4.0];
    [t otherButtonPressed];
    [t consume];
    XCTAssertEqual([t selectReleasedAt:4.5], SelectHoldActionNone);
}

- (void)testNewPressAfterTapStartsAFreshHold {
    SelectHoldTracker* t = [[SelectHoldTracker alloc] initWithHoldTime:1.0];
    [t selectPressedAt:1.0];
    [t selectReleasedAt:1.1];
    [t selectPressedAt:1.3];
    // A check scheduled for the first press finds nothing to do
    XCTAssertEqual([t checkAt:2.0], SelectHoldActionNone);
    XCTAssertEqual([t checkAt:2.3], SelectHoldActionOpenMenu);
}

- (void)testHoldTimeChangeAppliesToNextPress {
    SelectHoldTracker* t = [[SelectHoldTracker alloc] initWithHoldTime:1.0];
    t.holdTime = 2.0;
    [t selectPressedAt:0];
    XCTAssertEqual([t checkAt:1.5], SelectHoldActionNone);
    XCTAssertEqual([t checkAt:2.0], SelectHoldActionOpenMenu);
}

@end
