//
//  GLMouseModeTests.m
//  GameLinkTests
//

#import <XCTest/XCTest.h>
#import "GLMouseMode.h"

@interface GLMouseModeTests : XCTestCase
@end

@implementation GLMouseModeTests

- (GLMouseMode*)supported {
    GLMouseMode* mode = [[GLMouseMode alloc] init];
    mode.hostSupported = YES;
    return mode;
}

- (void)testOffByDefaultWithoutAController {
    // Apple TV, iPhone, iPad: no cursor unless asked for, controller or not.
    GLMouseMode* mode = [self supported];
    XCTAssertFalse(mode.active);
    XCTAssertFalse(mode.forwarding);
    mode.gamepadCount = 1;
    XCTAssertFalse(mode.active);
}

- (void)testNeverOnWithoutHostSupport {
    GLMouseMode* mode = [[GLMouseMode alloc] init];
    mode.automaticWithoutGamepad = YES;
    XCTAssertFalse(mode.active);
    [mode toggle];
    XCTAssertFalse(mode.active);
    mode.hostSupported = YES;
    XCTAssertTrue(mode.active, @"the user's choice applies once the host is known to support it");
}

- (void)testToggleTurnsOnAndOff {
    GLMouseMode* mode = [self supported];
    [mode toggle];
    XCTAssertTrue(mode.active);
    XCTAssertTrue(mode.forwarding);
    XCTAssertFalse(mode.controllerDrivesCursor);
    [mode toggle];
    XCTAssertFalse(mode.active);
    XCTAssertEqual(mode.choice, GLMouseModeChoiceOff);
}

- (void)testControllerDrivesCursorWhenOnWithAController {
    GLMouseMode* mode = [self supported];
    mode.gamepadCount = 2;
    [mode toggle];
    XCTAssertTrue(mode.active);
    XCTAssertTrue(mode.controllerDrivesCursor);
}

- (void)testMenuPausesForwardingButKeepsModeOn {
    GLMouseMode* mode = [self supported];
    mode.gamepadCount = 1;
    [mode toggle];
    mode.menuOpen = YES;
    XCTAssertTrue(mode.active, @"the host keeps showing the cursor");
    XCTAssertFalse(mode.forwarding);
    XCTAssertFalse(mode.controllerDrivesCursor, @"the menu has the controller");
    mode.menuOpen = NO;
    XCTAssertTrue(mode.controllerDrivesCursor);
}

- (void)testMacAutomaticFollowsControllers {
    GLMouseMode* mode = [self supported];
    mode.automaticWithoutGamepad = YES;
    XCTAssertTrue(mode.active, @"Mac with no controller");
    mode.gamepadCount = 1;
    XCTAssertFalse(mode.active, @"a controller turns the automatic mode off");
    mode.gamepadCount = 0;
    XCTAssertTrue(mode.active, @"and the last one leaving turns it back on");
}

- (void)testMacUserOffStaysOffWhenControllersComeAndGo {
    GLMouseMode* mode = [self supported];
    mode.automaticWithoutGamepad = YES;
    [mode toggle];
    XCTAssertFalse(mode.active);
    mode.gamepadCount = 1;
    mode.gamepadCount = 0;
    XCTAssertFalse(mode.active);
}

- (void)testMacUserOnStaysOnWithAController {
    GLMouseMode* mode = [self supported];
    mode.automaticWithoutGamepad = YES;
    mode.gamepadCount = 1;
    [mode toggle];
    XCTAssertTrue(mode.active);
    XCTAssertTrue(mode.controllerDrivesCursor);
}

- (void)testResetForgetsChoice {
    GLMouseMode* mode = [self supported];
    [mode toggle];
    [mode reset];
    XCTAssertFalse(mode.active);
    XCTAssertEqual(mode.choice, GLMouseModeChoiceNone);
}

- (void)testStickDeadZoneAndDirection {
    double dx = 0, dy = 0;
    GLStickCursorStep(3000, -3000, 0.1, &dx, &dy);
    XCTAssertEqual(dx, 0);
    XCTAssertEqual(dy, 0);

    GLStickCursorStep(32767, 0, 0.1, &dx, &dy);
    XCTAssertGreaterThan(dx, 100);
    XCTAssertEqualWithAccuracy(dy, 0, 1e-9);

    dx = dy = 0;
    GLStickCursorStep(0, 32767, 0.1, &dx, &dy);
    XCTAssertLessThan(dy, -100, @"stick up moves the cursor up");
}

- (void)testStickSpeedGrowsWithDeflection {
    double small = 0, large = 0, unused = 0;
    GLStickCursorStep(16000, 0, 0.1, &small, &unused);
    GLStickCursorStep(32767, 0, 0.1, &large, &unused);
    XCTAssertGreaterThan(small, 0);
    XCTAssertGreaterThan(large, small * 3);
}

- (void)testStickScroll {
    double scroll = 0;
    GLStickScrollStep(2000, 0.1, &scroll);
    XCTAssertEqual(scroll, 0);
    GLStickScrollStep(32767, 0.1, &scroll);
    XCTAssertGreaterThan(scroll, 100, @"stick up scrolls up");
    scroll = 0;
    GLStickScrollStep(-32767, 0.1, &scroll);
    XCTAssertLessThan(scroll, -100);
}

- (void)testTrackpadDirectionAndAcceleration {
    double x = 0, y = 0;
    GLTrackpadStep(0.1, 0.1, 0.1, &x, &y);   // slow stroke up-right
    XCTAssertGreaterThan(x, 0);
    XCTAssertLessThan(y, 0, @"finger up moves the cursor up");
    double slow = x;

    x = y = 0;
    GLTrackpadStep(0.1, 0, 0.01, &x, &y);    // same distance, ten times faster
    XCTAssertGreaterThan(x, slow * 2, @"fast strokes go further");

    x = y = 0;
    GLTrackpadStep(2.0, 0, 0.25, &x, &y);    // one quick swipe across the pad
    XCTAssertGreaterThan(x, 1920, @"covers at least half a 4K screen");
    XCTAssertLessThan(x, 3840, @"but not more than all of it");

    x = y = 0;
    GLTrackpadStep(0, 0, 0.01, &x, &y);
    XCTAssertEqual(x, 0);
}

- (void)testForwardingFlag {
    XCTAssertTrue(GLMouseForwardingEnabled(), @"on by default for the Moonlight targets");
    GLSetMouseForwardingEnabled(NO);
    XCTAssertFalse(GLMouseForwardingEnabled());
    GLSetMouseForwardingEnabled(YES);
}

@end
