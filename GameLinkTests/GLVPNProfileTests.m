//
//  GLVPNProfileTests.m
//  GameLink: reading IKEv2 settings from a configuration profile.
//

#import <XCTest/XCTest.h>
#import "GLVPNProfile.h"

@interface GLVPNProfileTests : XCTestCase
@end

@implementation GLVPNProfileTests

- (NSData*)profileWith:(NSDictionary*)ike extra:(NSArray*)extra {
    NSMutableArray* payloads = [@[ @{ @"PayloadType": @"com.apple.vpn.managed", @"VPNType": @"IKEv2",
                                      @"UserDefinedName": @"Home", @"IKEv2": ike } ] mutableCopy];
    [payloads addObjectsFromArray:extra];
    NSDictionary* plist = @{ @"PayloadType": @"Configuration", @"PayloadContent": payloads };
    return [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
}

- (void)testCertificateProfile {
    NSData* p12 = [@"p12-bytes" dataUsingEncoding:NSUTF8StringEncoding];
    NSData* data = [self profileWith:@{ @"RemoteAddress": @"vpn.example.org", @"RemoteIdentifier": @"vpn.example.org",
                                        @"LocalIdentifier": @"phone", @"AuthenticationMethod": @"Certificate",
                                        @"PayloadCertificateUUID": @"CERT",
                                        @"IKESecurityAssociationParameters": @{ @"EncryptionAlgorithm": @"AES-256-GCM",
                                                                                @"IntegrityAlgorithm": @"SHA2-384",
                                                                                @"DiffieHellmanGroup": @19 } }
                                 extra:@[ @{ @"PayloadType": @"com.apple.security.pkcs12", @"PayloadUUID": @"OTHER",
                                             @"PayloadContent": [NSData data] },
                                          @{ @"PayloadType": @"com.apple.security.pkcs12", @"PayloadUUID": @"CERT",
                                             @"PayloadContent": p12, @"Password": @"pw" } ]];
    NSString* error = nil;
    GLVPNProfile* p = [GLVPNProfile profileFromMobileConfig:data error:&error];
    XCTAssertNil(error);
    XCTAssertEqualObjects(p.name, @"Home");
    XCTAssertEqualObjects(p.server, @"vpn.example.org");
    XCTAssertEqualObjects(p.localID, @"phone");
    XCTAssertEqual(p.auth, GLVPNAuthCertificate);
    XCTAssertEqualObjects(p.certificate, p12);
    XCTAssertEqualObjects(p.certificatePassword, @"pw");
    XCTAssertEqualObjects(p.encryption, @"AES-256-GCM");
    XCTAssertEqualObjects(p.integrity, @"SHA2-384");
    XCTAssertEqual(p.dhGroup, 19);
}

- (void)testUsernameProfileKeepsDefaults {
    NSData* data = [self profileWith:@{ @"RemoteAddress": @"1.2.3.4", @"AuthenticationMethod": @"None",
                                        @"ExtendedAuthEnabled": @1, @"AuthName": @"me" } extra:@[]];
    GLVPNProfile* p = [GLVPNProfile profileFromMobileConfig:data error:NULL];
    XCTAssertEqual(p.auth, GLVPNAuthUsername);
    XCTAssertEqualObjects(p.username, @"me");
    XCTAssertNil(p.password);
    XCTAssertEqualObjects(p.encryption, @"AES-256");
    XCTAssertEqual(p.dhGroup, 14);
}

- (void)testSharedSecret {
    NSData* data = [self profileWith:@{ @"RemoteAddress": @"1.2.3.4", @"AuthenticationMethod": @"SharedSecret",
                                        @"SharedSecret": @"s3cret" } extra:@[]];
    GLVPNProfile* p = [GLVPNProfile profileFromMobileConfig:data error:NULL];
    XCTAssertEqual(p.auth, GLVPNAuthSharedSecret);
    XCTAssertEqualObjects(p.sharedSecret, @"s3cret");
}

- (void)testSignedProfileWrapper {
    const unsigned char header[] = { 0x30, 0x80, 0x06, 0x09, 0x2a, 0x86, 0x48 }; // CMS-like bytes
    NSMutableData* signedData = [NSMutableData dataWithBytes:header length:sizeof(header)];
    [signedData appendData:[self profileWith:@{ @"RemoteAddress": @"1.2.3.4" } extra:@[]]];
    [signedData appendData:[@"trailing-signature" dataUsingEncoding:NSUTF8StringEncoding]];
    XCTAssertEqualObjects([GLVPNProfile profileFromMobileConfig:signedData error:NULL].server, @"1.2.3.4");
}

- (void)testRejectsOtherFiles {
    NSString* error = nil;
    XCTAssertNil([GLVPNProfile profileFromMobileConfig:[@"hello" dataUsingEncoding:NSUTF8StringEncoding] error:&error]);
    XCTAssertNotNil(error);
    NSDictionary* wifi = @{ @"PayloadContent": @[ @{ @"PayloadType": @"com.apple.wifi.managed" } ] };
    NSData* data = [NSPropertyListSerialization dataWithPropertyList:wifi format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
    XCTAssertNil([GLVPNProfile profileFromMobileConfig:data error:&error]);
    XCTAssertEqualObjects(error, @"The profile has no IKEv2 VPN.");
}

@end
