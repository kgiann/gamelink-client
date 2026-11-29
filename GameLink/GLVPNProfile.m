//
//  GLVPNProfile.m
//  GameLink
//

#import "GLVPNProfile.h"

@implementation GLVPNProfile

+ (instancetype)defaultProfile {
    GLVPNProfile* p = [[GLVPNProfile alloc] init];
    p.name = @"GameLink";
    p.server = @"";
    p.remoteID = @"";
    p.localID = @"";
    p.auth = GLVPNAuthUsername;
    // What iOS proposes first for a VPN typed into Settings, and what MikroTik
    // IKEv2 guides set on the router.
    p.encryption = @"AES-256";
    p.integrity = @"SHA2-256";
    p.dhGroup = 14;
    return p;
}

+ (NSArray<NSString*>*)encryptionChoices {
    return @[ @"AES-256", @"AES-256-GCM", @"AES-128", @"AES-128-GCM", @"ChaCha20Poly1305" ];
}

+ (NSArray<NSString*>*)integrityChoices {
    return @[ @"SHA2-256", @"SHA2-384", @"SHA2-512", @"SHA1-96", @"SHA1-160" ];
}

+ (NSArray<NSNumber*>*)dhGroupChoices {
    return @[ @14, @15, @16, @19, @20, @21, @2, @5 ];
}

- (id)copyWithZone:(NSZone*)zone {
    GLVPNProfile* p = [[GLVPNProfile alloc] init];
    p.name = self.name;
    p.server = self.server;
    p.remoteID = self.remoteID;
    p.localID = self.localID;
    p.auth = self.auth;
    p.username = self.username;
    p.password = self.password;
    p.sharedSecret = self.sharedSecret;
    p.certificate = self.certificate;
    p.certificatePassword = self.certificatePassword;
    p.encryption = self.encryption;
    p.integrity = self.integrity;
    p.dhGroup = self.dhGroup;
    return p;
}

// A signed profile is CMS around the plist; the plist itself is stored inside
// uncompressed, so take the XML part out.
+ (NSDictionary*)plistFromData:(NSData*)data {
    NSDictionary* plist = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
    if ([plist isKindOfClass:NSDictionary.class]) {
        return plist;
    }
    NSData* start = [@"<?xml" dataUsingEncoding:NSUTF8StringEncoding];
    NSData* end = [@"</plist>" dataUsingEncoding:NSUTF8StringEncoding];
    NSRange s = [data rangeOfData:start options:0 range:NSMakeRange(0, data.length)];
    if (s.location == NSNotFound) {
        return nil;
    }
    NSRange e = [data rangeOfData:end options:0 range:NSMakeRange(s.location, data.length - s.location)];
    if (e.location == NSNotFound) {
        return nil;
    }
    NSData* xml = [data subdataWithRange:NSMakeRange(s.location, NSMaxRange(e) - s.location)];
    plist = [NSPropertyListSerialization propertyListWithData:xml options:0 format:NULL error:NULL];
    return [plist isKindOfClass:NSDictionary.class] ? plist : nil;
}

- (NSData*)mobileConfigData {
    NSString* certUUID = NSUUID.UUID.UUIDString;
    NSDictionary* proposal = @{ @"EncryptionAlgorithm": self.encryption ?: @"AES-256",
                                @"IntegrityAlgorithm": self.integrity ?: @"SHA2-256",
                                @"DiffieHellmanGroup": @(self.dhGroup) };
    NSMutableDictionary* ike = [@{ @"RemoteAddress": self.server ?: @"",
                                   @"RemoteIdentifier": self.remoteID.length ? self.remoteID : (self.server ?: @""),
                                   @"DisconnectOnSleep": @1,
                                   @"IKESecurityAssociationParameters": proposal,
                                   @"ChildSecurityAssociationParameters": proposal } mutableCopy];
    if (self.localID.length) ike[@"LocalIdentifier"] = self.localID;

    NSMutableArray* payloads = [NSMutableArray array];
    switch (self.auth) {
        case GLVPNAuthUsername:
            ike[@"AuthenticationMethod"] = @"None";
            ike[@"ExtendedAuthEnabled"] = @1;
            if (self.username.length) ike[@"AuthName"] = self.username;
            if (self.password.length) ike[@"AuthPassword"] = self.password;
            break;
        case GLVPNAuthSharedSecret:
            ike[@"AuthenticationMethod"] = @"SharedSecret";
            ike[@"ExtendedAuthEnabled"] = @0;
            if (self.sharedSecret.length) ike[@"SharedSecret"] = self.sharedSecret;
            break;
        case GLVPNAuthCertificate:
            ike[@"AuthenticationMethod"] = @"Certificate";
            ike[@"ExtendedAuthEnabled"] = @0;
            if (self.certificate.length) {
                ike[@"PayloadCertificateUUID"] = certUUID;
                NSMutableDictionary* cert = [@{ @"PayloadType": @"com.apple.security.pkcs12",
                                                @"PayloadVersion": @1,
                                                @"PayloadIdentifier": @"app.gamelink.awayvpn.certificate",
                                                @"PayloadUUID": certUUID,
                                                @"PayloadDisplayName": @"VPN Certificate",
                                                @"PayloadContent": self.certificate } mutableCopy];
                if (self.certificatePassword.length) cert[@"Password"] = self.certificatePassword;
                [payloads addObject:cert];
            }
            break;
    }
    NSString* name = self.name.length ? self.name : @"GameLink";
    [payloads insertObject:@{ @"PayloadType": @"com.apple.vpn.managed",
                              @"PayloadVersion": @1,
                              @"PayloadIdentifier": @"app.gamelink.awayvpn.vpn",
                              @"PayloadUUID": NSUUID.UUID.UUIDString,
                              @"PayloadDisplayName": name,
                              @"UserDefinedName": name,
                              @"VPNType": @"IKEv2",
                              @"IKEv2": ike } atIndex:0];
    NSDictionary* profile = @{ @"PayloadType": @"Configuration",
                               @"PayloadVersion": @1,
                               @"PayloadIdentifier": @"app.gamelink.awayvpn",
                               @"PayloadUUID": NSUUID.UUID.UUIDString,
                               @"PayloadDisplayName": [name stringByAppendingString:@" VPN"],
                               @"PayloadContent": payloads };
    return [NSPropertyListSerialization dataWithPropertyList:profile format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
}

static NSString* stringValue(id value) {
    return [value isKindOfClass:NSString.class] ? value : nil;
}

+ (instancetype)profileFromMobileConfig:(NSData*)data error:(NSString**)error {
    NSDictionary* plist = [self plistFromData:data];
    if (plist == nil) {
        if (error) *error = @"This file isn't a configuration profile.";
        return nil;
    }
    NSArray* payloads = [plist[@"PayloadContent"] isKindOfClass:NSArray.class] ? plist[@"PayloadContent"] : @[];

    NSDictionary* vpn = nil;
    for (NSDictionary* payload in payloads) {
        if (![payload isKindOfClass:NSDictionary.class]) continue;
        NSString* type = stringValue(payload[@"PayloadType"]);
        if (([type isEqualToString:@"com.apple.vpn.managed"] || [type isEqualToString:@"com.apple.vpn.managed.applayer"]) &&
            [stringValue(payload[@"VPNType"]) isEqualToString:@"IKEv2"] &&
            [payload[@"IKEv2"] isKindOfClass:NSDictionary.class]) {
            vpn = payload;
            break;
        }
    }
    if (vpn == nil) {
        if (error) *error = @"The profile has no IKEv2 VPN.";
        return nil;
    }

    NSDictionary* ike = vpn[@"IKEv2"];
    GLVPNProfile* p = [self defaultProfile];
    p.name = stringValue(vpn[@"UserDefinedName"]) ?: p.name;
    p.server = stringValue(ike[@"RemoteAddress"]) ?: @"";
    p.remoteID = stringValue(ike[@"RemoteIdentifier"]) ?: @"";
    p.localID = stringValue(ike[@"LocalIdentifier"]) ?: @"";

    NSString* method = stringValue(ike[@"AuthenticationMethod"]) ?: @"None";
    BOOL extended = [ike[@"ExtendedAuthEnabled"] boolValue];
    if ([method isEqualToString:@"Certificate"] && !extended) {
        p.auth = GLVPNAuthCertificate;
    } else if ([method isEqualToString:@"SharedSecret"] && !extended) {
        p.auth = GLVPNAuthSharedSecret;
        p.sharedSecret = stringValue(ike[@"SharedSecret"]);
    } else {
        p.auth = GLVPNAuthUsername;
    }
    p.username = stringValue(ike[@"AuthName"]);
    p.password = stringValue(ike[@"AuthPassword"]);

    // The client certificate: the PKCS#12 payload the VPN names, else the only one.
    NSString* certUUID = stringValue(ike[@"PayloadCertificateUUID"]);
    for (NSDictionary* payload in payloads) {
        if (![payload isKindOfClass:NSDictionary.class]) continue;
        if (![stringValue(payload[@"PayloadType"]) isEqualToString:@"com.apple.security.pkcs12"]) continue;
        if (certUUID != nil && ![stringValue(payload[@"PayloadUUID"]) isEqualToString:certUUID]) continue;
        if ([payload[@"PayloadContent"] isKindOfClass:NSData.class]) {
            p.certificate = payload[@"PayloadContent"];
            p.certificatePassword = stringValue(payload[@"Password"]);
            break;
        }
    }

    NSDictionary* sa = [ike[@"IKESecurityAssociationParameters"] isKindOfClass:NSDictionary.class] ? ike[@"IKESecurityAssociationParameters"] : nil;
    NSString* encryption = stringValue(sa[@"EncryptionAlgorithm"]);
    NSString* integrity = stringValue(sa[@"IntegrityAlgorithm"]);
    if ([[self encryptionChoices] containsObject:encryption]) p.encryption = encryption;
    if ([[self integrityChoices] containsObject:integrity]) p.integrity = integrity;
    if ([sa[@"DiffieHellmanGroup"] respondsToSelector:@selector(integerValue)] &&
        [[self dhGroupChoices] containsObject:@([sa[@"DiffieHellmanGroup"] integerValue])]) {
        p.dhGroup = [sa[@"DiffieHellmanGroup"] integerValue];
    }

    if (p.server.length == 0) {
        if (error) *error = @"The profile's VPN has no server address.";
        return nil;
    }
    return p;
}

@end
