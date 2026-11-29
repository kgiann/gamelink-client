//
//  GLHostActionsTests.m
//  GameLinkTests
//
//  Answers as the GameLink host writes them (gamelink-host src/gamelink/actions.cpp
//  and src/nvhttp.cpp, Boost property tree XML).
//

#import <XCTest/XCTest.h>
#import "GLHostActions.h"

static NSData* XML(NSString* string) {
    return [string dataUsingEncoding:NSUTF8StringEncoding];
}

@interface GLHostActionsTests : XCTestCase
@end

@implementation GLHostActionsTests

- (void)testCapabilitiesFromGameLinkServerInfo {
    GLHostCapabilities* caps = [GLHostCapabilities capabilitiesFromServerInfo:XML(
        @"<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
        @"<root status_code=\"200\"><hostname>g1</hostname><PairStatus>1</PairStatus>"
        @"<GameLinkVersion>1</GameLinkVersion>"
        @"<GameLinkFeatures>cursor,taskbar,steam_focus,keep_focus,sleep,actions</GameLinkFeatures>"
        @"<GameLinkActions>status,sleep,quit_game,focus_steam</GameLinkActions></root>")];
    XCTAssertTrue(caps.isGameLinkHost);
    XCTAssertTrue(caps.actionsEnabled);
    XCTAssertTrue([caps allows:GLHostActionStatus]);
    XCTAssertTrue([caps allows:GLHostActionSleep]);
    XCTAssertTrue([caps allows:GLHostActionQuitGame]);
    XCTAssertTrue([caps allows:GLHostActionFocusSteam]);
    XCTAssertFalse([caps allows:GLHostActionCancelSleep]);
    XCTAssertFalse([caps allows:GLHostActionCloseWindow]);
}

- (void)testActionsListedButFeatureOffAllowsNothing {
    GLHostCapabilities* caps = [GLHostCapabilities capabilitiesFromServerInfo:XML(
        @"<root status_code=\"200\"><GameLinkVersion>1</GameLinkVersion>"
        @"<GameLinkFeatures>cursor,sleep</GameLinkFeatures>"
        @"<GameLinkActions>status,sleep</GameLinkActions></root>")];
    XCTAssertTrue(caps.isGameLinkHost);
    XCTAssertFalse(caps.actionsEnabled);
    XCTAssertFalse([caps allows:GLHostActionSleep]);
}

- (void)testEmptyPermissions {
    GLHostCapabilities* caps = [GLHostCapabilities capabilitiesFromServerInfo:XML(
        @"<root status_code=\"200\"><GameLinkVersion>1</GameLinkVersion>"
        @"<GameLinkFeatures>actions</GameLinkFeatures><GameLinkActions/></root>")];
    XCTAssertTrue(caps.actionsEnabled);
    XCTAssertEqual(caps.permittedActions.count, 0u);
}

- (void)testPlainSunshineIsNotGameLink {
    GLHostCapabilities* caps = [GLHostCapabilities capabilitiesFromServerInfo:XML(
        @"<root status_code=\"200\"><hostname>pc</hostname><state>SUNSHINE_SERVER_FREE</state></root>")];
    XCTAssertFalse(caps.isGameLinkHost);
    XCTAssertFalse(caps.actionsEnabled);
    XCTAssertFalse([caps allows:GLHostActionStatus]);
}

- (void)testAllAndWhitespace {
    GLHostCapabilities* caps = [GLHostCapabilities capabilitiesFromServerInfo:XML(
        @"<root status_code=\"200\"><GameLinkVersion>1</GameLinkVersion>"
        @"<GameLinkFeatures> sleep , actions </GameLinkFeatures><GameLinkActions>all</GameLinkActions></root>")];
    XCTAssertTrue([caps allows:GLHostActionCloseWindow]);
    XCTAssertTrue([caps allows:GLHostActionCancelSleep]);
}

- (void)testStatusWithGameAndPendingSleep {
    GLHostAnswer* answer = [GLHostAnswer answerFromXML:XML(
        @"<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
        @"<root status_code=\"200\"><game_running>1</game_running><steam_app_id>3240220</steam_app_id>"
        @"<game_name>Grand Theft Auto V Enhanced</game_name><foreground>Grand Theft Auto V</foreground>"
        @"<foreground_process>GTA5_Enhanced.exe</foreground_process><sleep_pending>1</sleep_pending>"
        @"<sleep_in>27</sleep_in><quit_state>idle</quit_state><quit_result>killed</quit_result>"
        @"<clients><client>GameLink - Apple TV</client><client>iPhone - GameLink</client></clients></root>")];
    XCTAssertTrue(answer.isOk);
    GLHostStatus* status = [GLHostStatus statusFromAnswer:answer];
    XCTAssertNotNil(status);
    XCTAssertTrue(status.gameRunning);
    XCTAssertEqual(status.steamAppId, 3240220);
    XCTAssertEqualObjects(status.gameName, @"Grand Theft Auto V Enhanced");
    XCTAssertEqualObjects(status.foreground, @"Grand Theft Auto V");
    XCTAssertEqualObjects(status.foregroundProcess, @"GTA5_Enhanced.exe");
    XCTAssertTrue(status.sleepPending);
    XCTAssertEqual(status.sleepIn, 27);
    XCTAssertFalse(status.quitInProgress);
    XCTAssertEqualObjects(status.quitResult, @"killed");
    NSArray* clients = @[@"GameLink - Apple TV", @"iPhone - GameLink"];
    XCTAssertEqualObjects(status.clients, clients);
}

- (void)testIdleStatus {
    GLHostStatus* status = [GLHostStatus statusFromAnswer:[GLHostAnswer answerFromXML:XML(
        @"<root status_code=\"200\"><game_running>0</game_running><steam_app_id>0</steam_app_id><game_name/>"
        @"<foreground>Steam Big Picture Mode</foreground><foreground_process>steamwebhelper.exe</foreground_process>"
        @"<sleep_pending>0</sleep_pending><quit_state>closing</quit_state><quit_result/><clients/></root>")]];
    XCTAssertFalse(status.gameRunning);
    XCTAssertEqualObjects(status.gameName, @"");
    XCTAssertFalse(status.sleepPending);
    XCTAssertEqual(status.sleepIn, -1);
    XCTAssertTrue(status.quitInProgress);
    XCTAssertEqualObjects(status.quitResult, @"");
    XCTAssertEqual(status.clients.count, 0u);
    XCTAssertEqual(status.ownStreams, 0);
}

// Take over: the asking device's own stream is left out of clients and counted
// in own_stream; the action answers with how many streams it ended.
- (void)testOwnStreamAndTakeOver {
    GLHostStatus* status = [GLHostStatus statusFromAnswer:[GLHostAnswer answerFromXML:XML(
        @"<root status_code=\"200\"><game_running>0</game_running><clients/><own_stream>1</own_stream></root>")]];
    XCTAssertEqual(status.clients.count, 0u);
    XCTAssertEqual(status.ownStreams, 1);
    GLHostActionResult* result = [GLHostActionResult resultFromAnswer:[GLHostAnswer answerFromXML:XML(
        @"<root status_code=\"200\"><action>take_over</action><result>ended</result><ended>1</ended></root>")]];
    XCTAssertEqualObjects(result.action, GLHostActionTakeOver);
    XCTAssertEqualObjects(result.result, @"ended");
}

- (void)testActionResults {
    GLHostActionResult* sleep = [GLHostActionResult resultFromAnswer:[GLHostAnswer answerFromXML:XML(
        @"<root status_code=\"200\"><action>sleep</action><result>scheduled</result><sleep_in>3</sleep_in></root>")]];
    XCTAssertEqualObjects(sleep.action, @"sleep");
    XCTAssertEqualObjects(sleep.result, @"scheduled");
    XCTAssertEqual(sleep.sleepIn, 3);

    GLHostActionResult* quit = [GLHostActionResult resultFromAnswer:[GLHostAnswer answerFromXML:XML(
        @"<root status_code=\"200\"><action>quit_game</action><result>started</result></root>")]];
    XCTAssertEqualObjects(quit.result, @"started");
    XCTAssertEqual(quit.sleepIn, -1);
}

- (void)testErrorAnswers {
    GLHostAnswer* denied = [GLHostAnswer answerFromXML:XML(
        @"<root status_code=\"403\" status_message=\"Not allowed\"/>")];
    XCTAssertFalse(denied.isOk);
    XCTAssertEqual(denied.statusCode, 403);
    XCTAssertEqualObjects(denied.statusMessage, @"Not allowed");
    XCTAssertNil([GLHostActionResult resultFromAnswer:denied]);
    XCTAssertNil([GLHostStatus statusFromAnswer:denied]);
    XCTAssertTrue([[denied failureDescriptionWithTransportCode:0 transportMessage:nil] containsString:@"not allowed"]);

    GLHostAnswer* busy = [GLHostAnswer answerFromXML:XML(
        @"<root status_code=\"409\" status_message=\"A quit is already running\"/>")];
    XCTAssertEqualObjects([busy failureDescriptionWithTransportCode:0 transportMessage:nil], @"Not now: A quit is already running");

    GLHostAnswer* ok = [GLHostAnswer answerFromXML:XML(@"<root status_code=\"200\"/>")];
    XCTAssertNil([ok failureDescriptionWithTransportCode:0 transportMessage:nil]);
}

- (void)testNoAnswer {
    GLHostAnswer* none = [GLHostAnswer answerFromXML:nil];
    XCTAssertEqual(none.statusCode, 0);
    NSString* text = [none failureDescriptionWithTransportCode:-1001 transportMessage:@"The request timed out."];
    XCTAssertEqualObjects(text, @"The host did not answer: The request timed out.");

    GLHostAnswer* garbage = [GLHostAnswer answerFromXML:XML(@"<html><body>404</body></html>")];
    XCTAssertEqual(garbage.statusCode, 0);
    XCTAssertFalse(garbage.isOk);
}

@end
