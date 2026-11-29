//
//  GLNetworkPath.m
//  GameLink
//

#import "GLNetworkPath.h"

#import <arpa/inet.h>
#import <ifaddrs.h>
#import <net/if.h>
#import <netinet/in.h>
#import <sys/socket.h>
#import <unistd.h>

@implementation GLInterfaceAddress

+ (instancetype)name:(NSString*)name address:(NSString*)address netmask:(NSString*)netmask up:(BOOL)up {
    GLInterfaceAddress* a = [[GLInterfaceAddress alloc] init];
    a.name = name;
    a.address = [GLNetworkPath ipv4FromAddressString:address];
    a.netmask = [GLNetworkPath ipv4FromAddressString:netmask];
    a.up = up;
    return a;
}

@end

@interface GLNetworkPath ()
@property (nonatomic, readwrite) GLNetworkPathKind kind;
@property (nonatomic, readwrite, copy, nullable) NSString* interfaceName;
@property (nonatomic, readwrite) unsigned int interfaceIndex;
@end

static GLNetworkPath* currentPath;

@implementation GLNetworkPath

+ (GLNetworkPath*)kind:(GLNetworkPathKind)kind interface:(NSString*)name {
    GLNetworkPath* path = [[GLNetworkPath alloc] init];
    path.kind = kind;
    path.interfaceName = name;
    return path;
}

+ (GLNetworkPath*)pathOfKind:(GLNetworkPathKind)kind {
    return [self kind:kind interface:nil];
}

+ (BOOL)name:(NSString*)name hasPrefixIn:(NSArray<NSString*>*)prefixes {
    for (NSString* prefix in prefixes) {
        if ([name hasPrefix:prefix]) {
            return YES;
        }
    }
    return NO;
}

+ (BOOL)isLanInterfaceName:(NSString*)name {
    return [self name:name hasPrefixIn:@[ @"en", @"bridge" ]];
}

+ (BOOL)isTunnelInterfaceName:(NSString*)name {
    return [self name:name hasPrefixIn:@[ @"utun", @"ipsec", @"ppp", @"tun", @"tap" ]];
}

+ (uint32_t)ipv4FromAddressString:(NSString*)hostAddress {
    if (hostAddress.length == 0) {
        return 0;
    }
    NSString* address = hostAddress;
    NSArray<NSString*>* parts = [hostAddress componentsSeparatedByString:@":"];
    if (parts.count == 2) {
        address = parts[0]; // "a.b.c.d:port"
    } else if (parts.count > 2) {
        return 0; // IPv6
    }
    struct in_addr addr;
    if (inet_pton(AF_INET, address.UTF8String, &addr) != 1) {
        return 0;
    }
    return ntohl(addr.s_addr);
}

+ (GLNetworkPath*)pathToAddress:(uint32_t)address
                     interfaces:(NSArray<GLInterfaceAddress*>*)interfaces
                      routedVia:(NSString*)routeInterface {
    if (address == 0) {
        return [self kind:GLNetworkPathUnknown interface:nil];
    }

    // Home: Wi-Fi or Ethernet with an address on the host's subnet. Prefer the
    // one the kernel already routes through (a Mac on Wi-Fi and Ethernet).
    GLInterfaceAddress* lan = nil;
    for (GLInterfaceAddress* a in interfaces) {
        if (!a.up || a.address == 0 || a.netmask == 0 || ![self isLanInterfaceName:a.name]) {
            continue;
        }
        if ((a.address & a.netmask) != (address & a.netmask)) {
            continue;
        }
        if (lan == nil || [a.name isEqualToString:routeInterface]) {
            lan = a;
        }
    }
    if (lan != nil) {
        return [self kind:GLNetworkPathHome interface:lan.name];
    }

    // VPN: the route goes through a tunnel, or a tunnel holds an address on the
    // host's subnet (a VPN that hands out addresses from the home range).
    if (routeInterface != nil && [self isTunnelInterfaceName:routeInterface]) {
        return [self kind:GLNetworkPathVPN interface:routeInterface];
    }
    for (GLInterfaceAddress* a in interfaces) {
        if (a.up && a.address != 0 && a.netmask != 0 && [self isTunnelInterfaceName:a.name] &&
            (a.address & a.netmask) == (address & a.netmask)) {
            return [self kind:GLNetworkPathVPN interface:a.name];
        }
    }

    return [self kind:GLNetworkPathNone interface:routeInterface];
}

// The device's IPv4 interface addresses.
+ (NSArray<GLInterfaceAddress*>*)systemInterfaces {
    NSMutableArray* list = [NSMutableArray array];
    struct ifaddrs* addrs = NULL;
    if (getifaddrs(&addrs) != 0) {
        return list;
    }
    for (struct ifaddrs* cur = addrs; cur != NULL; cur = cur->ifa_next) {
        if (cur->ifa_addr == NULL || cur->ifa_addr->sa_family != AF_INET || cur->ifa_name == NULL) {
            continue;
        }
        GLInterfaceAddress* a = [[GLInterfaceAddress alloc] init];
        a.name = [NSString stringWithUTF8String:cur->ifa_name];
        a.address = ntohl(((struct sockaddr_in*)cur->ifa_addr)->sin_addr.s_addr);
        a.netmask = cur->ifa_netmask ? ntohl(((struct sockaddr_in*)cur->ifa_netmask)->sin_addr.s_addr) : 0;
        a.up = (cur->ifa_flags & IFF_UP) && (cur->ifa_flags & IFF_RUNNING);
        [list addObject:a];
    }
    freeifaddrs(addrs);
    return list;
}

// The interface the kernel would send to this address from: connect a UDP
// socket (sends nothing) and see which local address it picked.
+ (NSString*)routeInterfaceTo:(uint32_t)address interfaces:(NSArray<GLInterfaceAddress*>*)interfaces {
    int s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (s < 0) {
        return nil;
    }
    struct sockaddr_in dst = { .sin_len = sizeof(dst), .sin_family = AF_INET, .sin_port = htons(9) };
    dst.sin_addr.s_addr = htonl(address);
    struct sockaddr_in local = { 0 };
    socklen_t len = sizeof(local);
    NSString* name = nil;
    if (connect(s, (struct sockaddr*)&dst, sizeof(dst)) == 0 &&
        getsockname(s, (struct sockaddr*)&local, &len) == 0) {
        uint32_t localAddr = ntohl(local.sin_addr.s_addr);
        for (GLInterfaceAddress* a in interfaces) {
            if (a.address == localAddr) {
                name = a.name;
                break;
            }
        }
    }
    close(s);
    return name;
}

+ (GLNetworkPath*)pathToHost:(NSString*)hostAddress {
    uint32_t address = [self ipv4FromAddressString:hostAddress];
    if (address == 0) {
        return [self kind:GLNetworkPathUnknown interface:nil];
    }
    NSArray* interfaces = [self systemInterfaces];
    GLNetworkPath* path = [self pathToAddress:address
                                   interfaces:interfaces
                                    routedVia:[self routeInterfaceTo:address interfaces:interfaces]];
    if (path.kind == GLNetworkPathHome) {
        path.interfaceIndex = if_nametoindex(path.interfaceName.UTF8String);
    }
    return path;
}

+ (BOOL)lanInterface:(NSString*)name reaches:(uint32_t)address in:(NSArray<GLInterfaceAddress*>*)interfaces {
    for (GLInterfaceAddress* a in interfaces) {
        if ([a.name isEqualToString:name] && a.up && a.address != 0 && a.netmask != 0 &&
            (a.address & a.netmask) == (address & a.netmask)) {
            return YES;
        }
    }
    return NO;
}

+ (BOOL)shouldReconnectFrom:(GLNetworkPath*)from
                         to:(GLNetworkPath*)to
                 interfaces:(NSArray<GLInterfaceAddress*>*)interfaces
                hostAddress:(uint32_t)address
                    awayVPN:(BOOL)awayVPN {
    if (address == 0 || to.kind == GLNetworkPathUnknown) {
        return NO;
    }
    if (to.kind == GLNetworkPathNone && !awayVPN) {
        return NO;
    }
    if (from.kind == GLNetworkPathHome) {
        return from.interfaceName == nil || ![self lanInterface:from.interfaceName reaches:address in:interfaces];
    }
    return to.kind == GLNetworkPathHome;
}

+ (BOOL)shouldReconnectFrom:(GLNetworkPath*)from to:(GLNetworkPath*)to hostAddress:(uint32_t)address awayVPN:(BOOL)awayVPN {
    return [self shouldReconnectFrom:from to:to interfaces:[self systemInterfaces] hostAddress:address awayVPN:awayVPN];
}

+ (GLNetworkPath*)current {
    @synchronized (self) {
        return currentPath ?: [self kind:GLNetworkPathUnknown interface:nil];
    }
}

+ (void)setCurrent:(GLNetworkPath*)path {
    @synchronized (self) {
        currentPath = path;
    }
}

- (NSString*)description {
    NSArray* names = @[ @"unknown", @"home", @"vpn", @"none" ];
    return [NSString stringWithFormat:@"%@ via %@ (index %u)", names[self.kind], self.interfaceName ?: @"-", self.interfaceIndex];
}

@end
