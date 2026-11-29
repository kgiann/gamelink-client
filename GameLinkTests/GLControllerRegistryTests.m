//
//  GLControllerRegistryTests.m
//  GameLinkTests
//

#import <XCTest/XCTest.h>
#import "GLControllerRegistry.h"

@interface GLControllerRegistryTests : XCTestCase
@end

@implementation GLControllerRegistryTests {
    NSString* _suite;
    NSUserDefaults* _defaults;
}

- (void)setUp {
    _suite = [NSString stringWithFormat:@"GLControllerRegistryTests.%@", [NSUUID UUID].UUIDString];
    _defaults = [[NSUserDefaults alloc] initWithSuiteName:_suite];
}

- (void)tearDown {
    [_defaults removePersistentDomainForName:_suite];
}

- (GLControllerRegistry*)registry {
    return [[GLControllerRegistry alloc] initWithDefaults:_defaults];
}

static GLControllerTraits* proPad(NSString* deviceID) {
    return [[GLControllerTraits alloc] initWithVendor:@"Pro Controller" category:@"Switch Pro Controller"
                                              profile:@"GCExtendedGamepad" fingerprint:@"motion,battery"
                                             deviceID:deviceID];
}

static GLControllerTraits* xboxPad(void) {
    return [[GLControllerTraits alloc] initWithVendor:@"Xbox Wireless Controller" category:@"Xbox One"
                                              profile:@"GCXboxGamepad" fingerprint:@"battery,share"
                                             deviceID:nil];
}

- (void)testNewControllerGetsRecordWithTvOSName {
    GLControllerRegistry* registry = [self registry];
    GLControllerMatch* match = [registry matchTraits:proPad(nil) excluding:[NSSet set]];
    XCTAssertEqual(match.kind, GLControllerMatchNew);
    XCTAssertEqualObjects(match.record.name, @"Pro Controller");
    XCTAssertFalse(match.record.hasCustomName);
    XCTAssertEqual(match.record.identifier.length, 36u);
    XCTAssertEqual(registry.records.count, 1u);
}

- (void)testSameModelAgainIsTheSameRecord {
    GLControllerRegistry* registry = [self registry];
    NSString* first = [registry matchTraits:proPad(nil) excluding:[NSSet set]].record.identifier;
    GLControllerMatch* again = [[self registry] matchTraits:proPad(nil) excluding:[NSSet set]];
    XCTAssertEqualObjects(again.record.identifier, first);
    XCTAssertEqual(again.kind, GLControllerMatchModel);
}

- (void)testSecondPadOfSameModelGetsNumberedName {
    GLControllerRegistry* registry = [self registry];
    GLControllerRecord* a = [registry matchTraits:proPad(nil) excluding:[NSSet set]].record;
    GLControllerMatch* b = [registry matchTraits:proPad(nil) excluding:[NSSet setWithObject:a.identifier]];
    XCTAssertEqual(b.kind, GLControllerMatchNew);
    XCTAssertEqualObjects(b.record.name, @"Pro Controller 2");
}

- (void)testIdenticalPadsAreGuessedInPlayerOrder {
    GLControllerRegistry* registry = [self registry];
    GLControllerRecord* a = [registry matchTraits:proPad(nil) excluding:[NSSet set]].record;
    GLControllerRecord* b = [registry matchTraits:proPad(nil) excluding:[NSSet setWithObject:a.identifier]].record;
    [registry moveRecord:b.identifier toIndex:0];

    // Next session: the first pad to connect gets player 1's record, as a guess.
    GLControllerRegistry* next = [self registry];
    GLControllerMatch* first = [next matchTraits:proPad(nil) excluding:[NSSet set]];
    XCTAssertEqualObjects(first.record.identifier, b.identifier);
    XCTAssertEqual(first.kind, GLControllerMatchGuess);
    GLControllerMatch* second = [next matchTraits:proPad(nil) excluding:[NSSet setWithObject:b.identifier]];
    XCTAssertEqualObjects(second.record.identifier, a.identifier);
    XCTAssertEqual(second.kind, GLControllerMatchGuess);
    XCTAssertEqual(next.records.count, 2u);
}

- (void)testDeviceIDMatchesExactlyRegardlessOfOrder {
    GLControllerRegistry* registry = [self registry];
    GLControllerRecord* a = [registry matchTraits:proPad(@"dev-A") excluding:[NSSet set]].record;
    GLControllerRecord* b = [registry matchTraits:proPad(@"dev-B") excluding:[NSSet setWithObject:a.identifier]].record;
    XCTAssertNotEqualObjects(a.identifier, b.identifier);

    GLControllerRegistry* next = [self registry];
    GLControllerMatch* match = [next matchTraits:proPad(@"dev-B") excluding:[NSSet set]];
    XCTAssertEqualObjects(match.record.identifier, b.identifier);
    XCTAssertEqual(match.kind, GLControllerMatchDevice);
}

- (void)testDeviceIDIsLearnedByAnOlderRecord {
    GLControllerRegistry* registry = [self registry];
    GLControllerRecord* old = [registry matchTraits:proPad(nil) excluding:[NSSet set]].record;
    GLControllerMatch* match = [registry matchTraits:proPad(@"dev-A") excluding:[NSSet set]];
    XCTAssertEqualObjects(match.record.identifier, old.identifier);
    XCTAssertEqualObjects([[self registry] recordWithIdentifier:old.identifier].deviceID, @"dev-A");
}

- (void)testDifferentModelsAreDifferentRecords {
    GLControllerRegistry* registry = [self registry];
    GLControllerRecord* pro = [registry matchTraits:proPad(nil) excluding:[NSSet set]].record;
    GLControllerMatch* xbox = [registry matchTraits:xboxPad() excluding:[NSSet set]];
    XCTAssertEqual(xbox.kind, GLControllerMatchNew);
    XCTAssertNotEqualObjects(xbox.record.identifier, pro.identifier);
    XCTAssertEqualObjects(xbox.record.name, @"Xbox Wireless Controller");
}

- (void)testRenameTrimsAndBlankRestoresDefault {
    GLControllerRegistry* registry = [self registry];
    GLControllerRecord* a = [registry matchTraits:proPad(nil) excluding:[NSSet set]].record;
    [registry renameRecord:a.identifier to:@"  8BitDo \n"];
    XCTAssertEqualObjects([[self registry] recordWithIdentifier:a.identifier].name, @"8BitDo");
    [registry renameRecord:a.identifier to:@"   "];
    XCTAssertEqualObjects([[self registry] recordWithIdentifier:a.identifier].name, @"Pro Controller");
    [registry renameRecord:a.identifier to:[@"" stringByPaddingToLength:60 withString:@"x" startingAtIndex:0]];
    XCTAssertEqual([registry recordWithIdentifier:a.identifier].name.length, 40u);
}

- (void)testPlayerOrderFollowsRecordOrder {
    GLControllerRegistry* registry = [self registry];
    NSString* a = [registry matchTraits:proPad(nil) excluding:[NSSet set]].record.identifier;
    NSString* b = [registry matchTraits:xboxPad() excluding:[NSSet set]].record.identifier;
    XCTAssertEqualObjects(([registry playerOrderOf:@[ b, a ]]), (@[ a, b ]));
    [registry moveRecord:b toIndex:0];
    XCTAssertEqualObjects(([[self registry] playerOrderOf:@[ a, b ]]), (@[ b, a ]));
    // Only connected ones are numbered: one pad alone is player 1.
    XCTAssertEqualObjects(([registry playerOrderOf:@[ a ]]), (@[ a ]));
}

- (void)testForgetRemovesRecordAndItsSettings {
    GLControllerRegistry* registry = [self registry];
    NSString* a = [registry matchTraits:proPad(nil) excluding:[NSSet set]].record.identifier;
    [_defaults setObject:@{ a: @{ @"1": @2 } } forKey:GLControllerMappingsDefaultsKey];
    [_defaults setObject:@{ a: @3 } forKey:GLControllerTypesDefaultsKey];
    [registry forgetRecord:a];
    XCTAssertEqual([self registry].records.count, 0u);
    XCTAssertNil([_defaults dictionaryForKey:GLControllerMappingsDefaultsKey][a]);
    XCTAssertNil([_defaults dictionaryForKey:GLControllerTypesDefaultsKey][a]);
}

- (void)testNewRecordInheritsPerModelSettings {
    [_defaults setObject:@{ @"Pro Controller|Switch Pro Controller": @{ @"4096": @8192 } } forKey:GLControllerMappingsDefaultsKey];
    [_defaults setObject:@{ @"Pro Controller|Switch Pro Controller": @2 } forKey:GLControllerTypesDefaultsKey];
    GLControllerRegistry* registry = [self registry];
    NSString* a = [registry matchTraits:proPad(nil) excluding:[NSSet set]].record.identifier;
    NSString* b = [registry matchTraits:proPad(nil) excluding:[NSSet setWithObject:a]].record.identifier;
    for (NSString* identifier in @[ a, b ]) {
        XCTAssertEqualObjects([_defaults dictionaryForKey:GLControllerMappingsDefaultsKey][identifier], (@{ @"4096": @8192 }));
        XCTAssertEqualObjects([_defaults dictionaryForKey:GLControllerTypesDefaultsKey][identifier], @2);
    }
}

- (void)testReassignDeviceIDSwapsIds {
    GLControllerRegistry* registry = [self registry];
    NSString* a = [registry matchTraits:proPad(@"dev-A") excluding:[NSSet set]].record.identifier;
    NSString* b = [registry matchTraits:proPad(@"dev-B") excluding:[NSSet setWithObject:a]].record.identifier;
    // The pad matched to a (dev-A) is really b.
    [registry reassignDeviceID:@"dev-A" fromRecord:a toRecord:b];
    GLControllerRegistry* next = [self registry];
    XCTAssertEqualObjects([next matchTraits:proPad(@"dev-A") excluding:[NSSet set]].record.identifier, b);
    XCTAssertEqualObjects([next matchTraits:proPad(@"dev-B") excluding:[NSSet set]].record.identifier, a);
}

- (void)testCorruptStorageIsIgnored {
    [_defaults setObject:@[ @"junk", @{ @"name": @"no id" }, @{ @"id": @"x", @"vendor": @"V" } ] forKey:@"GLControllerRecords"];
    GLControllerRegistry* registry = [self registry];
    XCTAssertEqual(registry.records.count, 1u);
    XCTAssertEqualObjects(registry.records.firstObject.name, @"V");
}

- (void)testBluetoothAddressFromDeviceID {
    XCTAssertEqualObjects([GLControllerRegistry bluetoothAddressFromDeviceID:@"LOGICAL_DEVICE(02:1a:2b:3c:4d:5e)"], @"02:1A:2B:3C:4D:5E");
    XCTAssertEqualObjects([GLControllerRegistry bluetoothAddressFromDeviceID:@"02:6F:7A:8B:9C:AD"], @"02:6F:7A:8B:9C:AD");
    XCTAssertNil([GLControllerRegistry bluetoothAddressFromDeviceID:@""]);
    XCTAssertNil([GLControllerRegistry bluetoothAddressFromDeviceID:@"6F1C2A44-UUID"]);
    XCTAssertNil([GLControllerRegistry bluetoothAddressFromDeviceID:@"00:11:22:33:44:55:66"]);   // not 6 bytes
}

- (void)testPadsQueryValueIsBase64URLJSON {
    NSString* value = [GLControllerRegistry padsQueryValueForEntries:@[
        @{ @"index": @0, @"id": @"ID-A", @"name": @"8BitDo ü?", @"type": @3, @"address": @"02:1A:2B:3C:4D:5E" },
        @{ @"index": @1, @"id": @"ID-B", @"name": @"GameSir", @"type": @3 },
    ]];
    XCTAssertEqual([value rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"+/="]].location, NSNotFound);
    NSString* padded = [[value stringByReplacingOccurrencesOfString:@"-" withString:@"+"] stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    while (padded.length % 4) padded = [padded stringByAppendingString:@"="];
    NSData* data = [[NSData alloc] initWithBase64EncodedString:padded options:0];
    NSArray* pads = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    XCTAssertEqual(pads.count, 2u);
    XCTAssertEqualObjects(pads[0][@"name"], @"8BitDo ü?");
    XCTAssertEqualObjects(pads[1][@"index"], @1);
    XCTAssertEqualObjects(pads[1][@"type"], @3);
    XCTAssertEqualObjects(pads[0][@"address"], @"02:1A:2B:3C:4D:5E");
    XCTAssertNil(pads[1][@"address"]);
}

@end
