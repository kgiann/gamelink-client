//
//  GLTopShelfTests.m
//  GameLinkTests
//
//  Steam library parsing and ordering, the Top Shelf snapshot rules, the
//  shared cache and the gamelink:// links. Answers as the GameLink host writes
//  them (gamelink-host src/gamelink/steam_library.cpp, gamelink/README.md).
//

#import <XCTest/XCTest.h>
#import "GLHostActions.h"
#import "GLSteamLibrary.h"
#import "GLTopShelfModel.h"

static NSData* XML(NSString* string) {
    return [string dataUsingEncoding:NSUTF8StringEncoding];
}

static NSString* const kLibrary =
    @"<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
    @"<root status_code=\"200\">"
    @"<app><id>367520</id><name>Hollow Knight</name><last_played>1795853465</last_played><state>ready</state>"
    @"<running>0</running><art>portrait,icon</art></app>"
    @"<app><id>3240220</id><name>Grand Theft Auto V Enhanced</name><last_played>1795800000</last_played>"
    @"<state>ready</state><running>1</running><art>portrait,header,hero,logo,icon</art></app>"
    @"<app><id>105600</id><name>Terraria</name><last_played>1795700000</last_played><state>update</state>"
    @"<running>0</running><art>header</art></app>"
    @"<app><id>1817190</id><name>Marvel’s Spider-Man Remastered</name><last_played>0</last_played>"
    @"<state>ready</state><running>0</running><art/></app>"
    @"<app><id>1091500</id><name>Cyberpunk 2077</name><last_played>0</last_played><state>ready</state>"
    @"<running>0</running><art>portrait</art></app>"
    @"</root>";

static GLSteamGame* Game(NSInteger appId, NSString* name, int64_t lastPlayed, BOOL running) {
    return [[GLSteamGame alloc] initWithAppId:appId name:name lastPlayed:lastPlayed needsUpdate:NO running:running
                                     artKinds:@[ GLSteamArtPortrait ]];
}

static NSArray<NSNumber*>* Ids(NSArray<GLSteamGame*>* games) {
    return [games valueForKey:@"appId"];
}

static GLHostCapabilities* Caps(NSString* features, NSString* actions) {
    return [GLHostCapabilities capabilitiesFromServerInfo:XML([NSString stringWithFormat:
        @"<root status_code=\"200\"><GameLinkVersion>1</GameLinkVersion>"
        @"<GameLinkFeatures>%@</GameLinkFeatures><GameLinkActions>%@</GameLinkActions></root>", features, actions])];
}

static GLHostStatus* Status(NSInteger steamAppId, NSString* name) {
    return [GLHostStatus statusFromAnswer:[GLHostAnswer answerFromXML:XML([NSString stringWithFormat:
        @"<root status_code=\"200\"><game_running>%d</game_running><steam_app_id>%ld</steam_app_id>"
        @"<game_name>%@</game_name><quit_state>idle</quit_state><steam_running>1</steam_running>"
        @"<big_picture>0</big_picture></root>", steamAppId != 0, (long)steamAppId, name])]];
}

@interface GLTopShelfTests : XCTestCase
@end

@implementation GLTopShelfTests {
    NSString* _suite;
    NSUserDefaults* _defaults;
    NSURL* _dir;
}

- (void)setUp {
    _suite = [NSString stringWithFormat:@"GameLinkTests.%@", NSUUID.UUID.UUIDString];
    _defaults = [[NSUserDefaults alloc] initWithSuiteName:_suite];
    _dir = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:_suite isDirectory:YES];
}

- (void)tearDown {
    [_defaults removePersistentDomainForName:_suite];
    [[NSFileManager defaultManager] removeItemAtURL:_dir error:nil];
}

- (GLSharedContainer*)container {
    return [[GLSharedContainer alloc] initWithDefaults:_defaults cacheDirectory:_dir keychainAccessGroup:nil];
}

#pragma mark Library parsing

- (void)testLibraryParsing {
    NSArray<GLSteamGame*>* games = [GLSteamLibrary gamesFromXML:XML(kLibrary)];
    XCTAssertEqual(games.count, 5u);
    GLSteamGame* hk = games[0];
    XCTAssertEqual(hk.appId, 367520);
    XCTAssertEqualObjects(hk.name, @"Hollow Knight");
    XCTAssertEqual(hk.lastPlayed, 1795853465);
    XCTAssertFalse(hk.needsUpdate);
    XCTAssertFalse(hk.running);
    XCTAssertEqualObjects(hk.artKinds, (@[ @"portrait", @"icon" ]));
    XCTAssertEqualObjects(hk.posterArtKind, GLSteamArtPortrait);

    XCTAssertTrue(games[1].running);
    XCTAssertTrue(games[2].needsUpdate);
    XCTAssertEqualObjects(games[2].posterArtKind, GLSteamArtHeader);
    XCTAssertEqualObjects(games[3].name, @"Marvel’s Spider-Man Remastered");
    XCTAssertEqualObjects(games[3].artKinds, @[]);
    XCTAssertNil(games[3].posterArtKind);
}

- (void)testEmptyLibrary {
    XCTAssertEqualObjects([GLSteamLibrary gamesFromXML:XML(@"<root status_code=\"200\"/>")], @[]);
}

- (void)testLibraryErrorsAreNil {
    XCTAssertNil([GLSteamLibrary gamesFromXML:nil]);
    XCTAssertNil([GLSteamLibrary gamesFromXML:XML(@"not xml")]);
    XCTAssertNil([GLSteamLibrary gamesFromXML:XML(@"<root status_code=\"403\" status_message=\"Forbidden\"/>")]);
    XCTAssertNil([GLSteamLibrary gamesFromXML:XML(@"<html><app><id>1</id><name>x</name></app></html>")]);
}

- (void)testLibrarySkipsInvalidApps {
    NSArray* games = [GLSteamLibrary gamesFromXML:XML(
        @"<root status_code=\"200\">"
        @"<app><id>0</id><name>Zero</name></app>"
        @"<app><id>4294967296</id><name>Too big</name></app>"
        @"<app><id>12</id><name></name></app>"
        @"<app><id>4294967295</id><name>Max</name></app>"
        @"</root>")];
    XCTAssertEqualObjects(Ids(games), @[ @4294967295 ]);
}

#pragma mark Logo position

- (void)testLogoPositionParsing {
    NSArray<GLSteamGame*>* games = [GLSteamLibrary gamesFromXML:XML(
        @"<root status_code=\"200\">"
        @"<app><id>990080</id><name>Hogwarts Legacy</name><logo_pinned>CenterCenter</logo_pinned>"
        @"<logo_width_pct>30.5</logo_width_pct><logo_height_pct>45</logo_height_pct></app>"
        @"<app><id>1118310</id><name>RetroArch</name><logo_pinned>BottomLeft</logo_pinned>"
        @"<logo_width_pct>20</logo_width_pct><logo_height_pct>100</logo_height_pct></app>"
        @"<app><id>1</id><name>Unknown anchor</name><logo_pinned>Sideways</logo_pinned>"
        @"<logo_width_pct>20</logo_width_pct><logo_height_pct>20</logo_height_pct></app>"
        @"<app><id>2</id><name>Too wide</name><logo_pinned>UpperLeft</logo_pinned>"
        @"<logo_width_pct>120</logo_width_pct><logo_height_pct>20</logo_height_pct></app>"
        @"<app><id>3</id><name>None</name></app>"
        @"</root>")];
    XCTAssertEqualObjects(games[0].logoPosition.pinned, @"CenterCenter");
    XCTAssertEqual(games[0].logoPosition.widthPct, 30.5);
    XCTAssertEqual(games[0].logoPosition.heightPct, 45);
    XCTAssertEqualObjects(games[1].logoPosition.pinned, @"BottomLeft");
    XCTAssertNil(games[2].logoPosition);
    XCTAssertNil(games[3].logoPosition);
    XCTAssertNil(games[4].logoPosition);

    // Kept in the cache and through gameWithRunning:.
    GLSteamGame* cached = [GLSteamGame gameFromPlist:games[0].plist];
    XCTAssertEqualObjects(cached.logoPosition, games[0].logoPosition);
    XCTAssertEqualObjects([games[1] gameWithRunning:YES].logoPosition, games[1].logoPosition);
}

- (void)testLogoPlacement {
    CGRect hero = CGRectMake(0, 0, 1920, 620);
    CGSize wide = CGSizeMake(800, 200); // 4:1 logo
    // Centred: box 960x310 inside the inset hero, logo 960x240 centred in it.
    CGRect centre = [[GLSteamLogoPosition positionWithPinned:@"CenterCenter" widthPct:50 heightPct:50] rectForLogoSize:wide inHero:hero];
    XCTAssertEqualWithAccuracy(CGRectGetMidX(centre), 960, 0.5);
    XCTAssertEqualWithAccuracy(CGRectGetMidY(centre), 310, 0.5);
    XCTAssertEqualWithAccuracy(centre.size.width, 960, 0.5);

    // Bottom-left: against the inset's left and bottom edges.
    CGRect bottomLeft = [[GLSteamLogoPosition positionWithPinned:@"BottomLeft" widthPct:25 heightPct:100] rectForLogoSize:wide inHero:hero];
    XCTAssertEqualWithAccuracy(bottomLeft.origin.x, 1920 * 0.03, 0.5);
    XCTAssertEqualWithAccuracy(CGRectGetMaxY(bottomLeft), 620 - 620 * 0.06, 0.5);
    XCTAssertEqualWithAccuracy(bottomLeft.size.width, 480, 0.5);

    // Upper-centre: top edge of the inset, centred horizontally.
    CGRect upper = [[GLSteamLogoPosition positionWithPinned:@"UpperCenter" widthPct:30 heightPct:30] rectForLogoSize:wide inHero:hero];
    XCTAssertEqualWithAccuracy(upper.origin.y, 620 * 0.06, 0.5);
    XCTAssertEqualWithAccuracy(CGRectGetMidX(upper), 960, 0.5);

    // A tall logo is limited by the box height.
    CGRect tall = [[GLSteamLogoPosition positionWithPinned:@"UpperLeft" widthPct:40 heightPct:40] rectForLogoSize:CGSizeMake(100, 100) inHero:hero];
    XCTAssertEqualWithAccuracy(tall.size.height, 248, 0.5);

    // Default: left, middle.
    CGRect fallback = [GLSteamLogoPosition defaultRectForLogoSize:wide inHero:hero];
    XCTAssertEqualWithAccuracy(fallback.origin.x, 1920 * 0.04, 0.5);
    XCTAssertEqualWithAccuracy(CGRectGetMidY(fallback), 310, 0.5);
}

#pragma mark Ordering

- (void)testOrderRunningFirstThenRecentThenName {
    NSArray* games = @[ Game(1, @"beta", 0, NO), Game(2, @"Alpha", 0, NO), Game(3, @"Old", 100, NO),
                        Game(4, @"New", 200, NO), Game(5, @"Playing", 50, NO) ];
    XCTAssertEqualObjects(Ids([GLSteamLibrary orderedGames:games runningAppId:5]), (@[ @5, @4, @3, @2, @1 ]));
    XCTAssertEqualObjects(Ids([GLSteamLibrary orderedGames:games runningAppId:0]), (@[ @4, @3, @5, @2, @1 ]));
}

- (void)testOrderUsesRunningFlagWithoutStatus {
    NSArray* games = @[ Game(1, @"A", 300, NO), Game(2, @"B", 100, YES) ];
    XCTAssertEqualObjects(Ids([GLSteamLibrary orderedGames:games runningAppId:0]), (@[ @2, @1 ]));
}

#pragma mark Capabilities and status

- (void)testSteamCapabilities {
    GLHostCapabilities* caps = Caps(@"actions,steam", @"status,steam_library,steam_launch,quit_game");
    XCTAssertTrue(caps.steamEnabled);
    XCTAssertTrue([caps allowsSteamLibrary]);
    XCTAssertTrue([caps allowsSteamLaunch]);

    caps = Caps(@"actions", @"steam_library,steam_launch");
    XCTAssertFalse(caps.steamEnabled);
    XCTAssertFalse([caps allowsSteamLibrary]);

    caps = Caps(@"actions,steam", @"status");
    XCTAssertTrue(caps.steamEnabled);
    XCTAssertFalse([caps allowsSteamLibrary]);
    XCTAssertFalse([caps allowsSteamLaunch]);

    caps = Caps(@"actions,steam", @"all");
    XCTAssertTrue([caps allowsSteamLibrary]);
    XCTAssertTrue([caps allowsSteamLaunch]);
}

- (void)testStatusSteamFields {
    GLHostStatus* status = Status(367520, @"Hollow Knight");
    XCTAssertEqual(status.steamAppId, 367520);
    XCTAssertTrue(status.steamRunning);
    XCTAssertFalse(status.bigPicture);
}

- (void)testLaunchAnswers {
    GLSteamLaunchAnswer* ok = [GLSteamLaunchAnswer answerFromHostAnswer:[GLHostAnswer answerFromXML:XML(
        @"<root status_code=\"200\"><action>steam_launch</action><result>started</result>"
        @"<steam_app_id>367520</steam_app_id><game_name>Hollow Knight</game_name></root>")]];
    XCTAssertEqualObjects(ok.result, @"started");
    XCTAssertEqual(ok.appId, 367520);
    XCTAssertFalse(ok.anotherGameRunning);

    GLSteamLaunchAnswer* busy = [GLSteamLaunchAnswer answerFromHostAnswer:[GLHostAnswer answerFromXML:XML(
        @"<root status_code=\"409\" status_message=\"Another game is running\">"
        @"<steam_app_id>3240220</steam_app_id><game_name>Grand Theft Auto V Enhanced</game_name></root>")]];
    XCTAssertTrue(busy.anotherGameRunning);
    XCTAssertEqualObjects(busy.result, @"");
    XCTAssertEqualObjects(busy.gameName, @"Grand Theft Auto V Enhanced");

    GLSteamLaunchAnswer* switching = [GLSteamLaunchAnswer answerFromHostAnswer:[GLHostAnswer answerFromXML:XML(
        @"<root status_code=\"409\" status_message=\"A quit is already running\"/>")]];
    XCTAssertFalse(switching.anotherGameRunning);
}

#pragma mark Snapshot

- (void)testLiveSnapshotPutsRunningGameFirst {
    NSArray* games = [GLSteamLibrary gamesFromXML:XML(kLibrary)];
    GLTopShelfSnapshot* snap = [GLTopShelfSnapshot liveWithCapabilities:Caps(@"actions,steam", @"all")
                                                                 status:Status(3240220, @"Grand Theft Auto V Enhanced")
                                                                  games:games];
    XCTAssertTrue(snap.live);
    XCTAssertNil(snap.missing);
    XCTAssertEqual(snap.runningAppId, 3240220);
    XCTAssertEqualObjects(snap.runningGame.name, @"Grand Theft Auto V Enhanced");
    XCTAssertEqualObjects(Ids(snap.games), (@[ @3240220, @367520, @105600, @1091500, @1817190 ]));
}

- (void)testLiveSnapshotStatusWinsOverLibraryFlag {
    // Status is newer than the library's running flag (GTA V quit meanwhile).
    NSArray* games = [GLSteamLibrary gamesFromXML:XML(kLibrary)];
    GLTopShelfSnapshot* snap = [GLTopShelfSnapshot liveWithCapabilities:Caps(@"actions,steam", @"all")
                                                                 status:Status(0, @"")
                                                                  games:games];
    XCTAssertEqual(snap.runningAppId, 0);
    XCTAssertNil(snap.runningGame);
    XCTAssertEqualObjects(snap.games.firstObject.name, @"Hollow Knight");
    XCTAssertFalse([[snap.games valueForKey:@"running"] containsObject:@YES]);
}

- (void)testLiveSnapshotWithoutStatusUsesLibraryFlag {
    NSArray* games = [GLSteamLibrary gamesFromXML:XML(kLibrary)];
    GLTopShelfSnapshot* snap = [GLTopShelfSnapshot liveWithCapabilities:Caps(@"actions,steam", @"steam_library")
                                                                 status:nil games:games];
    XCTAssertEqual(snap.runningAppId, 3240220);
}

- (void)testRunningGameNotInLibraryIsIgnored {
    NSArray* games = [GLSteamLibrary gamesFromXML:XML(kLibrary)];
    GLTopShelfSnapshot* snap = [GLTopShelfSnapshot liveWithCapabilities:Caps(@"actions,steam", @"all")
                                                                 status:Status(999, @"Something Else")
                                                                  games:games];
    XCTAssertEqual(snap.runningAppId, 0);
    XCTAssertEqualObjects(snap.games.firstObject.name, @"Hollow Knight");
}

- (void)testMissingFeatureOrPermission {
    GLTopShelfSnapshot* noSteam = [GLTopShelfSnapshot liveWithCapabilities:Caps(@"actions", @"all") status:nil games:@[]];
    XCTAssertEqualObjects(noSteam.missing, GLTopShelfMissingSteam);
    XCTAssertEqual(noSteam.games.count, 0u);
    GLTopShelfSnapshot* noPermission = [GLTopShelfSnapshot liveWithCapabilities:Caps(@"actions,steam", @"status")
                                                                         status:nil games:@[]];
    XCTAssertEqualObjects(noPermission.missing, GLTopShelfMissingPermission);
    XCTAssertNotNil([GLTopShelfLink explanationForMissing:GLTopShelfMissingSteam]);
    XCTAssertNotNil([GLTopShelfLink explanationForMissing:GLTopShelfMissingPermission]);
    XCTAssertNil([GLTopShelfLink explanationForMissing:nil]);
}

- (void)testCachedSnapshotKeepsLastRunningGame {
    NSArray* games = @[ Game(1, @"Was running", 100, NO), Game(2, @"Newer", 200, NO) ];
    GLTopShelfSnapshot* snap = [GLTopShelfSnapshot cachedWithGames:games runningAppId:1];
    XCTAssertFalse(snap.live);
    XCTAssertEqual(snap.runningAppId, 1);
    XCTAssertEqualObjects(snap.runningGame.name, @"Was running");
    XCTAssertEqualObjects(Ids(snap.games), (@[ @1, @2 ]));
    XCTAssertTrue(snap.games[0].running);
}

- (void)testCachedSnapshotWithoutRunningGame {
    NSArray* games = @[ Game(1, @"Old", 100, YES), Game(2, @"Newer", 200, NO) ];
    GLTopShelfSnapshot* none = [GLTopShelfSnapshot cachedWithGames:games runningAppId:0];
    XCTAssertEqual(none.runningAppId, 0);
    XCTAssertNil(none.runningGame);
    XCTAssertEqualObjects(Ids(none.games), (@[ @2, @1 ]));
    XCTAssertFalse(none.games[1].running, @"a stale flag in the cache does not count");
    GLTopShelfSnapshot* gone = [GLTopShelfSnapshot cachedWithGames:games runningAppId:999];
    XCTAssertEqual(gone.runningAppId, 0, @"a running game no longer in the library is dropped");
}

#pragma mark Shared container

- (void)testLibraryCacheRoundTrip {
    GLSharedContainer* c = [self container];
    XCTAssertEqualObjects(c.cachedLibrary, @[]);
    NSArray* games = [GLSteamLibrary gamesFromXML:XML(kLibrary)];
    NSDate* date = [NSDate dateWithTimeIntervalSince1970:1795853500];
    [c saveLibrary:games runningAppId:3240220 date:date];

    NSArray<GLSteamGame*>* cached = [self container].cachedLibrary;
    XCTAssertEqualObjects(Ids(cached), Ids(games));
    XCTAssertEqualObjects(cached[2].name, @"Terraria");
    XCTAssertTrue(cached[2].needsUpdate);
    XCTAssertEqualObjects(cached[0].artKinds, (@[ @"portrait", @"icon" ]));
    XCTAssertEqual(cached[0].lastPlayed, 1795853465);
    XCTAssertFalse(cached[1].running, @"the running game is kept apart, not as a flag");
    XCTAssertEqualObjects([self container].cachedLibraryDate, date);
    XCTAssertEqual([self container].cachedRunningAppId, 3240220);
    [c saveLibrary:games runningAppId:0 date:date];
    XCTAssertEqual([self container].cachedRunningAppId, 0);
}

- (void)testCacheIgnoresDamagedEntries {
    [_defaults setObject:@[ @"junk", @{ @"id": @"x" }, @{ @"id": @5, @"name": @"Fine" } ] forKey:@"TopShelf.Library"];
    XCTAssertEqualObjects(Ids([self container].cachedLibrary), @[ @5 ]);
}

- (void)testHostAndMissing {
    GLSharedContainer* c = [self container];
    XCTAssertFalse(c.hasHost);
    NSData* cert = XML(@"cert");
    [c saveHostAddress:@"192.168.1.20" httpsPort:47984 serverCert:cert];
    XCTAssertTrue(c.hasHost);
    XCTAssertEqualObjects(c.hostAddress, @"192.168.1.20");
    XCTAssertEqual(c.httpsPort, 47984);
    XCTAssertEqualObjects(c.serverCert, cert);

    [c saveLastMissing:GLTopShelfMissingPermission];
    XCTAssertEqualObjects(c.lastMissing, GLTopShelfMissingPermission);
    [c saveLastMissing:nil];
    XCTAssertNil(c.lastMissing);

    XCTAssertEqual(c.topShelfStyle, GLTopShelfStyleCarousel, @"carousel by default");
    c.topShelfStyle = GLTopShelfStylePosters;
    XCTAssertEqual([self container].topShelfStyle, GLTopShelfStylePosters);
    c.topShelfStyle = GLTopShelfStyleCarousel;
    XCTAssertEqual([self container].topShelfStyle, GLTopShelfStyleCarousel);

    XCTAssertNil(c.clientIdentityP12, @"no keychain without an access group");
    XCTAssertFalse([c saveClientIdentityP12:cert]);
}

- (void)testAnotherHostClearsCache {
    GLSharedContainer* c = [self container];
    [c saveHostAddress:@"10.0.0.2" httpsPort:47984 serverCert:XML(@"a")];
    [c saveLibrary:@[ Game(1, @"A", 1, NO) ] runningAppId:1 date:[NSDate date]];
    uint8_t jpeg[] = { 0xFF, 0xD8, 0xFF, 0xE0, 0 };
    XCTAssertTrue([c saveArt:[NSData dataWithBytes:jpeg length:sizeof(jpeg)] appId:1 kind:GLSteamArtPortrait]);

    [c saveHostAddress:@"10.0.0.2" httpsPort:47984 serverCert:XML(@"a")];
    XCTAssertEqual(c.cachedLibrary.count, 1u, @"same host keeps the cache");

    [c saveHostAddress:@"10.0.0.3" httpsPort:47984 serverCert:XML(@"b")];
    XCTAssertEqual(c.cachedLibrary.count, 0u);
    XCTAssertEqual(c.cachedRunningAppId, 0);
    XCTAssertFalse([c hasArtForAppId:1 kind:GLSteamArtPortrait]);
}

- (void)testArtCache {
    GLSharedContainer* c = [self container];
    uint8_t jpeg[] = { 0xFF, 0xD8, 0xFF, 0xE0, 1, 2 };
    uint8_t png[] = { 0x89, 'P', 'N', 'G', 0x0D, 0x0A };
    XCTAssertFalse([c hasArtForAppId:367520 kind:GLSteamArtPortrait]);
    XCTAssertFalse([c saveArt:XML(@"<root status_code=\"404\"/>") appId:367520 kind:GLSteamArtPortrait]);
    XCTAssertFalse([c saveArt:[NSData data] appId:367520 kind:GLSteamArtPortrait]);

    XCTAssertTrue([c saveArt:[NSData dataWithBytes:jpeg length:sizeof(jpeg)] appId:367520 kind:GLSteamArtPortrait]);
    XCTAssertTrue([c hasArtForAppId:367520 kind:GLSteamArtPortrait]);
    NSURL* url = [c artURLForAppId:367520 kind:GLSteamArtPortrait];
    XCTAssertTrue(url.isFileURL);
    XCTAssertEqualObjects(url.pathExtension, @"jpg");
    XCTAssertEqualObjects([NSData dataWithContentsOfURL:url], [NSData dataWithBytes:jpeg length:sizeof(jpeg)]);

    // The host now serves a PNG: it replaces the JPEG.
    XCTAssertTrue([c saveArt:[NSData dataWithBytes:png length:sizeof(png)] appId:367520 kind:GLSteamArtPortrait]);
    XCTAssertEqualObjects([c artURLForAppId:367520 kind:GLSteamArtPortrait].pathExtension, @"png");
    XCTAssertFalse([[NSFileManager defaultManager] fileExistsAtPath:url.path]);

    XCTAssertTrue([c saveArt:[NSData dataWithBytes:jpeg length:sizeof(jpeg)] appId:105600 kind:GLSteamArtHeader]);
    [c pruneArtKeepingAppIds:[NSSet setWithObject:@105600]];
    XCTAssertFalse([c hasArtForAppId:367520 kind:GLSteamArtPortrait]);
    XCTAssertTrue([c hasArtForAppId:105600 kind:GLSteamArtHeader]);

    NSURL* placeholder = [c placeholderURLForKey:@"v1-1817190-none-idle-Marvel’s Spider-Man"];
    XCTAssertTrue(placeholder.isFileURL);
    XCTAssertEqualObjects(placeholder.pathExtension, @"png");
    XCTAssertFalse([placeholder.lastPathComponent containsString:@"/"]);
}

#pragma mark Links

- (void)testGameLinkRoundTrip {
    NSURL* url = [GLTopShelfLink urlForGame:367520];
    XCTAssertEqualObjects(url.absoluteString, @"gamelink://game?appid=367520");
    GLTopShelfLink* link = [GLTopShelfLink linkFromURL:url];
    XCTAssertEqual(link.kind, GLTopShelfLinkGame);
    XCTAssertEqual(link.appId, 367520);
    XCTAssertEqual([GLTopShelfLink linkFromURL:[GLTopShelfLink urlForGame:4294967295]].appId, 4294967295);
}

- (void)testDetailsLinkRoundTrip {
    NSURL* url = [GLTopShelfLink urlForDetails:1091500];
    XCTAssertEqualObjects(url.absoluteString, @"gamelink://details?appid=1091500");
    GLTopShelfLink* link = [GLTopShelfLink linkFromURL:url];
    XCTAssertEqual(link.kind, GLTopShelfLinkDetails);
    XCTAssertEqual(link.appId, 1091500);
    XCTAssertNil([GLTopShelfLink linkFromURL:[NSURL URLWithString:@"gamelink://details?appid=0"]]);
}

- (void)testOpenLinkRoundTrip {
    XCTAssertEqualObjects([GLTopShelfLink urlForOpenWithMissing:nil].absoluteString, @"gamelink://open");
    GLTopShelfLink* plain = [GLTopShelfLink linkFromURL:[GLTopShelfLink urlForOpenWithMissing:nil]];
    XCTAssertEqual(plain.kind, GLTopShelfLinkOpen);
    XCTAssertNil(plain.missing);
    GLTopShelfLink* missing = [GLTopShelfLink linkFromURL:[GLTopShelfLink urlForOpenWithMissing:GLTopShelfMissingPermission]];
    XCTAssertEqual(missing.kind, GLTopShelfLinkOpen);
    XCTAssertEqualObjects(missing.missing, GLTopShelfMissingPermission);
}

- (void)testBadLinksAreRejected {
    for (NSString* bad in @[ @"https://game?appid=1", @"gamelink://game", @"gamelink://game?appid=",
                             @"gamelink://game?appid=0", @"gamelink://game?appid=-5", @"gamelink://game?appid=12abc",
                             @"gamelink://game?appid=4294967296", @"gamelink://game?appid=99999999999",
                             @"gamelink://launch?appid=1", @"gamelink://" ]) {
        XCTAssertNil([GLTopShelfLink linkFromURL:[NSURL URLWithString:bad]], @"%@", bad);
    }
    XCTAssertEqual([GLTopShelfLink linkFromURL:[NSURL URLWithString:@"GameLink://GAME?appid=7&appid=8"]].appId, 7);
}

@end
