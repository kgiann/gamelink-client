//
//  GLNetworkPathTests.m
//  GameLink: home / VPN / none decisions from interfaces and the route.
//

#import <XCTest/XCTest.h>
#import "GLNetworkPath.h"

@interface GLNetworkPathTests : XCTestCase
@end

@implementation GLNetworkPathTests

static GLInterfaceAddress* iface(NSString* name, NSString* addr, NSString* mask) {
    return [GLInterfaceAddress name:name address:addr netmask:mask up:YES];
}

- (uint32_t)host {
    return [GLNetworkPath ipv4FromAddressString:@"192.168.0.35:47989"];
}

- (void)testParsesAddresses {
    XCTAssertEqual([GLNetworkPath ipv4FromAddressString:@"192.168.0.35"], 0xC0A80023u);
    XCTAssertEqual([GLNetworkPath ipv4FromAddressString:@"192.168.0.35:47989"], 0xC0A80023u);
    XCTAssertEqual([GLNetworkPath ipv4FromAddressString:@"g1.lan"], 0u);
    XCTAssertEqual([GLNetworkPath ipv4FromAddressString:@"[fe80::1]:47989"], 0u);
    XCTAssertEqual([GLNetworkPath ipv4FromAddressString:nil], 0u);
}

- (void)testHomeWiFiEvenWhenRoutedOverCellular {
    NSArray* list = @[ iface(@"pdp_ip0", @"10.20.30.40", @"255.255.255.255"),
                       iface(@"en0", @"192.168.0.12", @"255.255.255.0") ];
    GLNetworkPath* path = [GLNetworkPath pathToAddress:[self host] interfaces:list routedVia:@"pdp_ip0"];
    XCTAssertEqual(path.kind, GLNetworkPathHome);
    XCTAssertEqualObjects(path.interfaceName, @"en0");
}

- (void)testPrefersTheRoutedLanInterface {
    NSArray* list = @[ iface(@"en0", @"192.168.0.12", @"255.255.255.0"),
                       iface(@"en1", @"192.168.0.13", @"255.255.255.0") ];
    GLNetworkPath* path = [GLNetworkPath pathToAddress:[self host] interfaces:list routedVia:@"en1"];
    XCTAssertEqualObjects(path.interfaceName, @"en1");
}

- (void)testOtherWiFiIsNotHome {
    NSArray* list = @[ iface(@"en0", @"10.0.1.5", @"255.255.255.0") ];
    GLNetworkPath* path = [GLNetworkPath pathToAddress:[self host] interfaces:list routedVia:@"en0"];
    XCTAssertEqual(path.kind, GLNetworkPathNone);
}

- (void)testDownInterfaceIsNotHome {
    NSArray* list = @[ [GLInterfaceAddress name:@"en0" address:@"192.168.0.12" netmask:@"255.255.255.0" up:NO] ];
    XCTAssertEqual([GLNetworkPath pathToAddress:[self host] interfaces:list routedVia:nil].kind, GLNetworkPathNone);
}

- (void)testTunnelRouteIsVPN {
    NSArray* list = @[ iface(@"pdp_ip0", @"10.20.30.40", @"255.255.255.255"),
                       iface(@"ipsec0", @"192.168.88.20", @"255.255.255.255") ];
    GLNetworkPath* path = [GLNetworkPath pathToAddress:[self host] interfaces:list routedVia:@"ipsec0"];
    XCTAssertEqual(path.kind, GLNetworkPathVPN);
    XCTAssertEqual(path.interfaceIndex, 0u);
}

- (void)testTunnelOnHomeSubnetIsVPN {
    NSArray* list = @[ iface(@"utun4", @"192.168.0.200", @"255.255.255.0") ];
    XCTAssertEqual([GLNetworkPath pathToAddress:[self host] interfaces:list routedVia:nil].kind, GLNetworkPathVPN);
}

- (void)testCellularOnlyIsNone {
    NSArray* list = @[ iface(@"pdp_ip0", @"10.20.30.40", @"255.255.255.255") ];
    XCTAssertEqual([GLNetworkPath pathToAddress:[self host] interfaces:list routedVia:@"pdp_ip0"].kind, GLNetworkPathNone);
}

- (void)testNoAddressIsUnknown {
    XCTAssertEqual([GLNetworkPath pathToAddress:0 interfaces:@[] routedVia:nil].kind, GLNetworkPathUnknown);
    XCTAssertEqual([GLNetworkPath pathToHost:@"g1.lan"].kind, GLNetworkPathUnknown);
}

- (void)testInterfaceNames {
    XCTAssertTrue([GLNetworkPath isLanInterfaceName:@"en0"]);
    XCTAssertTrue([GLNetworkPath isLanInterfaceName:@"bridge100"]);
    XCTAssertFalse([GLNetworkPath isLanInterfaceName:@"pdp_ip0"]);
    XCTAssertTrue([GLNetworkPath isTunnelInterfaceName:@"utun2"]);
    XCTAssertTrue([GLNetworkPath isTunnelInterfaceName:@"ipsec1"]);
    XCTAssertFalse([GLNetworkPath isTunnelInterfaceName:@"en0"]);
}

@end
