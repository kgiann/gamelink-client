//
//  GLNetworkPath.h
//  GameLink
//
//  Which way the host is reached right now: over the home network (Wi-Fi or
//  Ethernet on the host's subnet), through a VPN, or not at all. Decided from
//  the device's interfaces and the kernel's route to the host's LAN address,
//  so it needs no entitlement, location permission or Wi-Fi name.
//
//  At home every connection is pinned to that interface (never cellular); over
//  a VPN the stream uses smaller packets and the away bitrate.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, GLNetworkPathKind) {
    GLNetworkPathUnknown = 0, // no LAN address for the host yet: behave as before
    GLNetworkPathHome,        // Wi-Fi/Ethernet on the host's subnet
    GLNetworkPathVPN,         // the route to the host goes through a tunnel
    GLNetworkPathNone,        // neither (cellular, or someone else's network)
};

// One network interface address, as getifaddrs reports it (IPv4 only).
@interface GLInterfaceAddress : NSObject
@property (nonatomic, copy) NSString* name;   // "en0", "utun3", "pdp_ip0"
@property (nonatomic) uint32_t address;       // host byte order
@property (nonatomic) uint32_t netmask;       // host byte order
@property (nonatomic) BOOL up;
+ (instancetype)name:(NSString*)name address:(NSString*)address netmask:(NSString*)netmask up:(BOOL)up;
@end

@interface GLNetworkPath : NSObject

@property (nonatomic, readonly) GLNetworkPathKind kind;
@property (nonatomic, readonly, copy, nullable) NSString* interfaceName;
@property (nonatomic, readonly) unsigned int interfaceIndex; // 0 unless kind is Home

// Decide the path to an IPv4 host address ("192.168.0.35" or "192.168.0.35:47989").
// A nil or non-IPv4 address gives Unknown.
+ (GLNetworkPath*)pathToHost:(nullable NSString*)hostAddress;

// The decision itself, from a list of interfaces and the name of the interface
// the kernel would route the host through (nil if none). Pure; unit-tested.
+ (GLNetworkPath*)pathToAddress:(uint32_t)address
                     interfaces:(NSArray<GLInterfaceAddress*>*)interfaces
                   routedVia:(nullable NSString*)routeInterface;

+ (BOOL)isLanInterfaceName:(NSString*)name;    // en*, bridge*
+ (BOOL)isTunnelInterfaceName:(NSString*)name; // utun*, ipsec*, ppp*, tun*, tap*

// While streaming over `from`, whether to end the stream and connect again
// now that the interfaces are these and the path is `to`. At home: only once
// the interface the stream is pinned to has left the host's subnet (Wi-Fi
// dropped). Away: once the home network is back. Never when there is nothing
// to connect over (no home network and no away VPN). Pure; unit-tested.
+ (BOOL)shouldReconnectFrom:(GLNetworkPath*)from
                         to:(GLNetworkPath*)to
                 interfaces:(NSArray<GLInterfaceAddress*>*)interfaces
                hostAddress:(uint32_t)address
                    awayVPN:(BOOL)awayVPN;

// The same, from the device's interfaces now.
+ (BOOL)shouldReconnectFrom:(GLNetworkPath*)from to:(GLNetworkPath*)to hostAddress:(uint32_t)address awayVPN:(BOOL)awayVPN;

// The IPv4 address in "a.b.c.d" or "a.b.c.d:port", or 0 if it isn't one.
+ (uint32_t)ipv4FromAddressString:(nullable NSString*)hostAddress;

// A path of this kind with no interface (a VPN whose routes don't show the host).
+ (GLNetworkPath*)pathOfKind:(GLNetworkPathKind)kind;

// What the current connection uses. Set once per connect attempt by the launch
// screen; read by HttpManager (no cellular at home), Wake-on-LAN and the stream.
+ (GLNetworkPath*)current;
+ (void)setCurrent:(nullable GLNetworkPath*)path;

@end

NS_ASSUME_NONNULL_END
