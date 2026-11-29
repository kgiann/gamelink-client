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

#pragma mark - Reconnecting during a stream

- (BOOL)reconnectFrom:(NSArray*)before to:(NSArray*)after routedVia:(NSString*)route awayVPN:(BOOL)vpn {
    GLNetworkPath* from = [GLNetworkPath pathToAddress:[self host] interfaces:before routedVia:nil];
    GLNetworkPath* to = [GLNetworkPath pathToAddress:[self host] interfaces:after routedVia:route];
    return [GLNetworkPath shouldReconnectFrom:from to:to interfaces:after hostAddress:[self host] awayVPN:vpn];
}

- (void)testHomeWiFiDroppedReconnectsOverTheVPN {
    NSArray* home = @[ iface(@"en0", @"192.168.0.12", @"255.255.255.0") ];
    NSArray* cellular = @[ iface(@"pdp_ip0", @"10.20.30.40", @"255.255.255.255") ];
    XCTAssertTrue([self reconnectFrom:home to:cellular routedVia:@"pdp_ip0" awayVPN:YES]);
    // No away VPN: nothing to reconnect over; the stream ends as before.
    XCTAssertFalse([self reconnectFrom:home to:cellular routedVia:@"pdp_ip0" awayVPN:NO]);
}

- (void)testHomeStaysWhileItsInterfaceDoes {
    NSArray* home = @[ iface(@"en0", @"192.168.0.12", @"255.255.255.0") ];
    NSArray* plusVPN = @[ iface(@"en0", @"192.168.0.12", @"255.255.255.0"), iface(@"utun4", @"192.168.0.200", @"255.255.255.0") ];
    XCTAssertFalse([self reconnectFrom:home to:home routedVia:@"en0" awayVPN:YES]);
    XCTAssertFalse([self reconnectFrom:home to:plusVPN routedVia:@"utun4" awayVPN:YES]);
    // A Mac plugging in Ethernet keeps streaming over Wi-Fi.
    NSArray* both = @[ iface(@"en0", @"192.168.0.20", @"255.255.255.0"), iface(@"en1", @"192.168.0.12", @"255.255.255.0") ];
    NSArray* wifi = @[ iface(@"en1", @"192.168.0.12", @"255.255.255.0") ];
    XCTAssertFalse([self reconnectFrom:wifi to:both routedVia:@"en0" awayVPN:NO]);
}

- (void)testHomeInterfaceSwapReconnects {
    NSArray* wifi = @[ iface(@"en1", @"192.168.0.12", @"255.255.255.0") ];
    NSArray* ethernet = @[ iface(@"en0", @"192.168.0.20", @"255.255.255.0") ];
    XCTAssertTrue([self reconnectFrom:wifi to:ethernet routedVia:@"en0" awayVPN:NO]);
}

- (void)testBackHomeLeavesTheVPN {
    NSArray* vpn = @[ iface(@"pdp_ip0", @"10.20.30.40", @"255.255.255.255"), iface(@"utun4", @"192.168.0.200", @"255.255.255.0") ];
    NSArray* home = @[ iface(@"en0", @"192.168.0.12", @"255.255.255.0"), iface(@"utun4", @"192.168.0.200", @"255.255.255.0") ];
    XCTAssertTrue([self reconnectFrom:vpn to:home routedVia:@"utun4" awayVPN:YES]);
    XCTAssertFalse([self reconnectFrom:vpn to:vpn routedVia:@"utun4" awayVPN:YES]);
    // Leaving one VPN network for another: the VPN follows by itself.
    NSArray* otherWiFi = @[ iface(@"en0", @"10.0.0.5", @"255.255.255.0"), iface(@"utun4", @"192.168.0.200", @"255.255.255.0") ];
    XCTAssertFalse([self reconnectFrom:vpn to:otherWiFi routedVia:@"utun4" awayVPN:YES]);
}

- (void)testUnknownHostNeverReconnects {
    NSArray* home = @[ iface(@"en0", @"192.168.0.12", @"255.255.255.0") ];
    GLNetworkPath* unknown = [GLNetworkPath pathOfKind:GLNetworkPathUnknown];
    XCTAssertFalse([GLNetworkPath shouldReconnectFrom:unknown to:unknown interfaces:home hostAddress:0 awayVPN:YES]);
}

@end
