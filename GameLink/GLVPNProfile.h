//
//  GLVPNProfile.h
//  GameLink
//
//  The IKEv2 settings GameLink's away VPN needs, and reading them from an iOS
//  configuration profile (.mobileconfig, signed or not) so they needn't be
//  typed. Foundation only; unit-tested on the Mac.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, GLVPNAuth) {
    GLVPNAuthUsername = 0,    // EAP user name and password
    GLVPNAuthCertificate,     // client certificate (.p12)
    GLVPNAuthSharedSecret,    // pre-shared key
};

@interface GLVPNProfile : NSObject <NSCopying>
@property (nonatomic, copy) NSString* name;          // shown in iOS Settings → VPN
@property (nonatomic, copy) NSString* server;
@property (nonatomic, copy) NSString* remoteID;
@property (nonatomic, copy) NSString* localID;
@property (nonatomic) GLVPNAuth auth;
@property (nonatomic, copy, nullable) NSString* username;
@property (nonatomic, copy, nullable) NSString* password;      // nil: keep the saved one
@property (nonatomic, copy, nullable) NSString* sharedSecret;  // nil: keep the saved one
@property (nonatomic, copy, nullable) NSData* certificate;     // PKCS#12; nil: keep the saved one
@property (nonatomic, copy, nullable) NSString* certificatePassword;
// IKE and child SA proposal, as the profile names them ("AES-256", "SHA2-256", 14).
// Must match the router's proposal.
@property (nonatomic, copy) NSString* encryption;
@property (nonatomic, copy) NSString* integrity;
@property (nonatomic) NSInteger dhGroup;

+ (instancetype)defaultProfile;

// Reads the first IKEv2 VPN payload (and its PKCS#12 certificate, if any) from
// a configuration profile. Nil with an error message if there is none.
+ (nullable instancetype)profileFromMobileConfig:(NSData*)data error:(NSString* _Nullable * _Nullable)error;

// This profile as an unsigned configuration profile, secrets and certificate
// included: GameLink on another device imports it (iOS Settings can install
// it too). The file then holds the password, so it is for the user's own
// devices only.
- (NSData*)mobileConfigData;

+ (NSArray<NSString*>*)encryptionChoices;
+ (NSArray<NSString*>*)integrityChoices;
+ (NSArray<NSNumber*>*)dhGroupChoices;
@end

NS_ASSUME_NONNULL_END
