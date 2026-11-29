//
//  GLAwayVPN.h
//  GameLink
//
//  GameLink's own IKEv2 VPN into the home network (Personal VPN, NEVPNManager).
//  Started only when a connection needs it (the host isn't on the local
//  network and no other VPN reaches it) and stopped again when the stream
//  ends, connecting fails or is cancelled, or the app leaves the foreground.
//  It never comes up on its own: no on-demand rules.
//
//  iPhone, iPad and Mac. On Apple TV (always at home) it is never configured.
//

#import <Foundation/Foundation.h>
#import "GLVPNProfile.h"

NS_ASSUME_NONNULL_BEGIN

// Bitrate cap in kbps while streaming over a VPN (GameLink's or any other).
extern NSString* const kGLAwayBitrate;
extern const NSInteger kGLAwayBitrateDefault;

// Posted on the main queue when the configuration or the VPN's status changes.
extern NSString* const GLAwayVPNDidChangeNotification;

typedef NS_ENUM(NSInteger, GLAwayVPNState) {
    GLAwayVPNStateNotSetUp = 0,
    GLAwayVPNStateOff,
    GLAwayVPNStateConnecting,
    GLAwayVPNStateConnected,
    GLAwayVPNStateDisconnecting,
};

@interface GLAwayVPN : NSObject

+ (GLAwayVPN*)shared;

+ (BOOL)isSupported; // NO on Apple TV

@property (nonatomic, readonly) GLAwayVPNState state;

// The saved settings, without secrets (password, shared secret and certificate
// are nil; they stay in the system's VPN store and keychain). Nil if not set up.
@property (nonatomic, readonly, nullable) GLVPNProfile* profile;
@property (nonatomic, readonly) BOOL hasCertificate;

// The saved settings with their secrets (password or shared secret from the
// keychain, the certificate and its password), to export. Nil if not set up.
- (nullable GLVPNProfile*)profileWithSecrets;

// Loads the saved configuration. Call once at launch; also stops a VPN left up
// by an earlier run (the app was closed mid-stream).
- (void)loadAndStopLeftover;

// Saves (the first time iOS asks to allow adding a VPN configuration). Secrets
// left nil in the profile keep their saved values.
- (void)save:(GLVPNProfile*)profile completion:(void (^)(NSString* _Nullable error))completion;
- (void)removeWithCompletion:(void (^)(void))completion;

// Blocking; call off the main queue. Starts the VPN and waits until it is
// connected. YES if connected, else NO with a message for the user.
- (BOOL)connectAndWait:(NSTimeInterval)timeout error:(NSString* _Nullable * _Nullable)error;

// Stops the VPN if GameLink started it: now, or after a short grace period so a
// quick reconnect doesn't have to bring it up again. A new connectAndWait
// cancels a pending stop.
- (void)disconnect;
- (void)disconnectSoon;
- (void)cancelPendingDisconnect;
@property (nonatomic, readonly) BOOL startedByUs;

@end

NS_ASSUME_NONNULL_END
