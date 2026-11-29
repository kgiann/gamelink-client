//
//  GLAwayVPN.m
//  GameLink
//

#import "GLAwayVPN.h"
#import "Logger.h"

#if !TARGET_OS_TV
#import <NetworkExtension/NetworkExtension.h>
#import <Security/Security.h>
#endif

NSString* const kGLAwayBitrate = @"GLAwayBitrate";
const NSInteger kGLAwayBitrateDefault = 8000;
NSString* const GLAwayVPNDidChangeNotification = @"GLAwayVPNDidChange";


@implementation GLAwayVPN {
#if !TARGET_OS_TV
    NEVPNManager* _manager;
    BOOL _loaded;
    BOOL _hasConfig;
#endif
    BOOL _startedByUs;
    NSInteger _stopGeneration;
}

+ (GLAwayVPN*)shared {
    static GLAwayVPN* shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[GLAwayVPN alloc] init];
    });
    return shared;
}

+ (BOOL)isSupported {
#if TARGET_OS_TV
    return NO;
#else
    return YES;
#endif
}

- (BOOL)startedByUs {
    @synchronized (self) {
        return _startedByUs;
    }
}

- (void)setStartedByUs:(BOOL)value {
    @synchronized (self) {
        _startedByUs = value;
    }
}

- (void)notifyChanged {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:GLAwayVPNDidChangeNotification object:self];
    });
}

- (void)cancelPendingDisconnect {
    @synchronized (self) {
        _stopGeneration++;
    }
}

#if TARGET_OS_TV

- (GLAwayVPNState)state { return GLAwayVPNStateNotSetUp; }
- (GLVPNProfile*)profile { return nil; }
- (BOOL)hasCertificate { return NO; }
- (GLVPNProfile*)profileWithSecrets { return nil; }
- (void)loadAndStopLeftover {}
- (void)save:(GLVPNProfile*)profile completion:(void (^)(NSString*))completion { completion(@"Not available on Apple TV."); }
- (void)removeWithCompletion:(void (^)(void))completion { completion(); }
- (BOOL)connectAndWait:(NSTimeInterval)timeout error:(NSString**)error {
    if (error) *error = @"Not available on Apple TV.";
    return NO;
}
- (void)disconnect {}
- (void)disconnectSoon {}

#else

// How long a VPN GameLink started stays up after the stream ends.
static const NSTimeInterval kDisconnectGrace = 30;

- (instancetype)init {
    self = [super init];
    if (self) {
        _manager = [NEVPNManager sharedManager];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(statusChanged:)
                                                     name:NEVPNStatusDidChangeNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(statusChanged:)
                                                     name:NEVPNConfigurationChangeNotification object:nil];
    }
    return self;
}

- (void)statusChanged:(NSNotification*)note {
    if (_manager.connection.status == NEVPNStatusDisconnected || _manager.connection.status == NEVPNStatusInvalid) {
        self.startedByUs = NO;
    }
    [self notifyChanged];
}

#pragma mark Loading

// Blocking load; call off the main queue.
- (BOOL)loadAndWait {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block NSError* loadError = nil;
    [_manager loadFromPreferencesWithCompletionHandler:^(NSError* error) {
        loadError = error;
        dispatch_semaphore_signal(done);
    }];
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
    if (loadError != nil) {
        Log(LOG_W, @"Away VPN: loading the configuration failed: %@", loadError);
    }
    @synchronized (self) {
        _loaded = YES;
        _hasConfig = [_manager.protocolConfiguration isKindOfClass:NEVPNProtocolIKEv2.class];
    }
    return loadError == nil;
}

- (void)loadAndStopLeftover {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [self loadAndWait];
        NEVPNStatus status = self->_manager.connection.status;
        if (self->_hasConfig && (status == NEVPNStatusConnected || status == NEVPNStatusConnecting || status == NEVPNStatusReasserting)) {
            // GameLink never leaves its VPN up between runs; this one outlived
            // an app that was closed mid-stream.
            Log(LOG_I, @"Away VPN: stopping a VPN left up by an earlier run");
            [self->_manager.connection stopVPNTunnel];
        }
        [self notifyChanged];
    });
}

- (GLAwayVPNState)state {
    @synchronized (self) {
        if (!_loaded || !_hasConfig) {
            return GLAwayVPNStateNotSetUp;
        }
    }
    switch (_manager.connection.status) {
        case NEVPNStatusConnecting:
        case NEVPNStatusReasserting:
            return GLAwayVPNStateConnecting;
        case NEVPNStatusConnected:
            return GLAwayVPNStateConnected;
        case NEVPNStatusDisconnecting:
            return GLAwayVPNStateDisconnecting;
        default:
            return GLAwayVPNStateOff;
    }
}

#pragma mark Proposal names

static NSDictionary<NSString*, NSNumber*>* encryptionMap(void) {
    return @{ @"AES-256": @(NEVPNIKEv2EncryptionAlgorithmAES256),
              @"AES-256-GCM": @(NEVPNIKEv2EncryptionAlgorithmAES256GCM),
              @"AES-128": @(NEVPNIKEv2EncryptionAlgorithmAES128),
              @"AES-128-GCM": @(NEVPNIKEv2EncryptionAlgorithmAES128GCM),
              @"ChaCha20Poly1305": @(NEVPNIKEv2EncryptionAlgorithmChaCha20Poly1305) };
}

static NSDictionary<NSString*, NSNumber*>* integrityMap(void) {
    return @{ @"SHA2-256": @(NEVPNIKEv2IntegrityAlgorithmSHA256),
              @"SHA2-384": @(NEVPNIKEv2IntegrityAlgorithmSHA384),
              @"SHA2-512": @(NEVPNIKEv2IntegrityAlgorithmSHA512),
              @"SHA1-96": @(NEVPNIKEv2IntegrityAlgorithmSHA96),
              @"SHA1-160": @(NEVPNIKEv2IntegrityAlgorithmSHA160) };
}

static NEVPNIKEv2DiffieHellmanGroup dhGroupFor(NSInteger group) {
    switch (group) {
        case 2: return NEVPNIKEv2DiffieHellmanGroup2;
        case 5: return NEVPNIKEv2DiffieHellmanGroup5;
        case 15: return NEVPNIKEv2DiffieHellmanGroup15;
        case 16: return NEVPNIKEv2DiffieHellmanGroup16;
        case 19: return NEVPNIKEv2DiffieHellmanGroup19;
        case 20: return NEVPNIKEv2DiffieHellmanGroup20;
        case 21: return NEVPNIKEv2DiffieHellmanGroup21;
        default: return NEVPNIKEv2DiffieHellmanGroup14;
    }
}

static NSString* nameFor(NSDictionary<NSString*, NSNumber*>* map, NSInteger value, NSString* fallback) {
    for (NSString* name in map) {
        if (map[name].integerValue == value) {
            return name;
        }
    }
    return fallback;
}

- (void)applyProposal:(GLVPNProfile*)profile to:(NEVPNIKEv2SecurityAssociationParameters*)sa {
    NSNumber* encryption = encryptionMap()[profile.encryption];
    NSNumber* integrity = integrityMap()[profile.integrity];
    sa.encryptionAlgorithm = encryption ? encryption.integerValue : NEVPNIKEv2EncryptionAlgorithmAES256;
    sa.integrityAlgorithm = integrity ? integrity.integerValue : NEVPNIKEv2IntegrityAlgorithmSHA256;
    sa.diffieHellmanGroup = dhGroupFor(profile.dhGroup);
}

#pragma mark Reading back

- (GLVPNProfile*)profile {
    @synchronized (self) {
        if (!_hasConfig) {
            return nil;
        }
    }
    NEVPNProtocolIKEv2* ike = (NEVPNProtocolIKEv2*)_manager.protocolConfiguration;
    GLVPNProfile* p = [GLVPNProfile defaultProfile];
    p.name = _manager.localizedDescription ?: p.name;
    p.server = ike.serverAddress ?: @"";
    p.remoteID = ike.remoteIdentifier ?: @"";
    p.localID = ike.localIdentifier ?: @"";
    if (ike.authenticationMethod == NEVPNIKEAuthenticationMethodCertificate && !ike.useExtendedAuthentication) {
        p.auth = GLVPNAuthCertificate;
    } else if (ike.authenticationMethod == NEVPNIKEAuthenticationMethodSharedSecret && !ike.useExtendedAuthentication) {
        p.auth = GLVPNAuthSharedSecret;
    } else {
        p.auth = GLVPNAuthUsername;
    }
    p.username = ike.username;
    p.encryption = nameFor(encryptionMap(), ike.IKESecurityAssociationParameters.encryptionAlgorithm, p.encryption);
    p.integrity = nameFor(integrityMap(), ike.IKESecurityAssociationParameters.integrityAlgorithm, p.integrity);
    for (NSNumber* group in [GLVPNProfile dhGroupChoices]) {
        if (dhGroupFor(group.integerValue) == ike.IKESecurityAssociationParameters.diffieHellmanGroup) {
            p.dhGroup = group.integerValue;
        }
    }
    return p;
}

- (BOOL)hasCertificate {
    NEVPNProtocolIKEv2* ike = (NEVPNProtocolIKEv2*)_manager.protocolConfiguration;
    return [ike isKindOfClass:NEVPNProtocolIKEv2.class] && ike.identityData.length > 0;
}

#pragma mark Keychain

static NSString* const kKeychainService = @"GameLink Away VPN";

// NEVPNProtocol takes secrets as persistent references to keychain items.
static NSData* storeSecret(NSString* account, NSString* secret) {
    NSDictionary* query = @{ (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
                             (__bridge id)kSecAttrService: kKeychainService,
                             (__bridge id)kSecAttrAccount: account };
    SecItemDelete((__bridge CFDictionaryRef)query);
    NSMutableDictionary* add = [query mutableCopy];
    add[(__bridge id)kSecValueData] = [secret dataUsingEncoding:NSUTF8StringEncoding];
    add[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlock;
    add[(__bridge id)kSecReturnPersistentRef] = @YES;
    CFTypeRef ref = NULL;
    OSStatus status = SecItemAdd((__bridge CFDictionaryRef)add, &ref);
    if (status != errSecSuccess) {
        Log(LOG_E, @"Away VPN: saving the %@ to the keychain failed: %d", account, (int)status);
        return nil;
    }
    return CFBridgingRelease(ref);
}

static NSData* secretReference(NSString* account) {
    NSDictionary* query = @{ (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
                             (__bridge id)kSecAttrService: kKeychainService,
                             (__bridge id)kSecAttrAccount: account,
                             (__bridge id)kSecReturnPersistentRef: @YES };
    CFTypeRef ref = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &ref) != errSecSuccess) {
        return nil;
    }
    return CFBridgingRelease(ref);
}

static NSString* secretValue(NSString* account) {
    NSDictionary* query = @{ (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
                             (__bridge id)kSecAttrService: kKeychainService,
                             (__bridge id)kSecAttrAccount: account,
                             (__bridge id)kSecReturnData: @YES };
    CFTypeRef data = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &data) != errSecSuccess) {
        return nil;
    }
    return [[NSString alloc] initWithData:CFBridgingRelease(data) encoding:NSUTF8StringEncoding];
}

- (GLVPNProfile*)profileWithSecrets {
    GLVPNProfile* p = self.profile;
    if (p == nil) {
        return nil;
    }
    NEVPNProtocolIKEv2* ike = (NEVPNProtocolIKEv2*)_manager.protocolConfiguration;
    switch (p.auth) {
        case GLVPNAuthUsername: p.password = secretValue(@"password"); break;
        case GLVPNAuthSharedSecret: p.sharedSecret = secretValue(@"secret"); break;
        case GLVPNAuthCertificate:
            p.certificate = ike.identityData;
            p.certificatePassword = ike.identityDataPassword;
            break;
    }
    return p;
}

static void deleteSecrets(void) {
    NSDictionary* query = @{ (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
                             (__bridge id)kSecAttrService: kKeychainService };
    SecItemDelete((__bridge CFDictionaryRef)query);
}

#pragma mark Saving

- (void)save:(GLVPNProfile*)profile completion:(void (^)(NSString*))completion {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString* error = [self saveAndWait:profile];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self notifyChanged];
            completion(error);
        });
    });
}

- (NSString*)saveAndWait:(GLVPNProfile*)profile {
    [self loadAndWait];
    NEVPNProtocolIKEv2* old = [_manager.protocolConfiguration isKindOfClass:NEVPNProtocolIKEv2.class] ? (NEVPNProtocolIKEv2*)_manager.protocolConfiguration : nil;
    NEVPNProtocolIKEv2* ike = [[NEVPNProtocolIKEv2 alloc] init];
    ike.serverAddress = profile.server;
    ike.remoteIdentifier = profile.remoteID.length ? profile.remoteID : profile.server;
    ike.localIdentifier = profile.localID.length ? profile.localID : nil;
    ike.disconnectOnSleep = YES;
    [self applyProposal:profile to:ike.IKESecurityAssociationParameters];
    [self applyProposal:profile to:ike.childSecurityAssociationParameters];

    switch (profile.auth) {
        case GLVPNAuthUsername: {
            if (profile.username.length == 0) {
                return @"Enter the VPN user name.";
            }
            ike.authenticationMethod = NEVPNIKEAuthenticationMethodNone;
            ike.useExtendedAuthentication = YES;
            ike.username = profile.username;
            ike.passwordReference = profile.password.length ? storeSecret(@"password", profile.password) : secretReference(@"password");
            if (ike.passwordReference == nil) {
                return @"Enter the VPN password.";
            }
            break;
        }
        case GLVPNAuthSharedSecret: {
            ike.authenticationMethod = NEVPNIKEAuthenticationMethodSharedSecret;
            ike.useExtendedAuthentication = NO;
            ike.sharedSecretReference = profile.sharedSecret.length ? storeSecret(@"secret", profile.sharedSecret) : secretReference(@"secret");
            if (ike.sharedSecretReference == nil) {
                return @"Enter the shared secret.";
            }
            break;
        }
        case GLVPNAuthCertificate: {
            ike.authenticationMethod = NEVPNIKEAuthenticationMethodCertificate;
            ike.useExtendedAuthentication = NO;
            if (profile.certificate.length) {
                ike.identityData = profile.certificate;
                ike.identityDataPassword = profile.certificatePassword;
            } else if (old.identityData.length) {
                ike.identityData = old.identityData;
                ike.identityDataPassword = old.identityDataPassword;
            } else {
                return @"Choose the VPN certificate (.p12).";
            }
            break;
        }
    }

    _manager.protocolConfiguration = ike;
    _manager.localizedDescription = profile.name.length ? profile.name : @"GameLink";
    _manager.enabled = YES;
    _manager.onDemandEnabled = NO; // GameLink starts and stops it itself

    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block NSError* saveError = nil;
    [_manager saveToPreferencesWithCompletionHandler:^(NSError* error) {
        saveError = error;
        dispatch_semaphore_signal(done);
    }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER); // waits for the user's answer the first time
    if (saveError != nil) {
        Log(LOG_E, @"Away VPN: saving failed: %@", saveError);
        if ([saveError.domain isEqualToString:NEVPNErrorDomain] && saveError.code == NEVPNErrorConfigurationReadWriteFailed) {
            return @"iOS didn't allow GameLink to add the VPN configuration.";
        }
        return saveError.localizedDescription;
    }
    // A configuration must be loaded again after saving before it can start.
    [self loadAndWait];
    return nil;
}

- (void)removeWithCompletion:(void (^)(void))completion {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [self loadAndWait];
        [self->_manager.connection stopVPNTunnel];
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        [self->_manager removeFromPreferencesWithCompletionHandler:^(NSError* error) {
            dispatch_semaphore_signal(done);
        }];
        dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
        deleteSecrets();
        [self loadAndWait];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self notifyChanged];
            completion();
        });
    });
}

#pragma mark Connecting

- (BOOL)connectAndWait:(NSTimeInterval)timeout error:(NSString**)error {
    @synchronized (self) {
        _stopGeneration++; // cancel a pending disconnectSoon
    }
    [self loadAndWait];
    if (!_hasConfig) {
        if (error) *error = @"The host isn't on this network. Set up the away VPN in Settings to reach it from anywhere.";
        return NO;
    }
    if (_manager.connection.status == NEVPNStatusConnected) {
        return YES;
    }
    if (!_manager.isEnabled) {
        // Another VPN configuration was picked in Settings since; GameLink's
        // must be the selected one to start.
        _manager.enabled = YES;
        dispatch_semaphore_t saved = dispatch_semaphore_create(0);
        [_manager saveToPreferencesWithCompletionHandler:^(NSError* e) { dispatch_semaphore_signal(saved); }];
        dispatch_semaphore_wait(saved, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
        [self loadAndWait];
    }

    NSError* startError = nil;
    if (_manager.connection.status != NEVPNStatusConnecting &&
        ![_manager.connection startVPNTunnelAndReturnError:&startError]) {
        Log(LOG_E, @"Away VPN: start failed: %@", startError);
        if (error) *error = [NSString stringWithFormat:@"The VPN didn't start: %@", startError.localizedDescription];
        return NO;
    }
    self.startedByUs = YES;
    Log(LOG_I, @"Away VPN: connecting");

    NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    BOOL seenConnecting = NO;
    while ([deadline timeIntervalSinceNow] > 0) {
        NEVPNStatus status = _manager.connection.status;
        if (status == NEVPNStatusConnected) {
            Log(LOG_I, @"Away VPN: connected");
            return YES;
        }
        if (status == NEVPNStatusConnecting || status == NEVPNStatusReasserting) {
            seenConnecting = YES;
        } else if (seenConnecting && (status == NEVPNStatusDisconnected || status == NEVPNStatusInvalid)) {
            break; // the router refused it
        }
        [NSThread sleepForTimeInterval:0.2];
    }
    [_manager.connection stopVPNTunnel];
    self.startedByUs = NO;
    if (error) *error = @"The VPN didn't connect. Check the away VPN settings and that the router can be reached.";
    return NO;
}

- (void)disconnect {
    @synchronized (self) {
        _stopGeneration++;
        if (!_startedByUs) {
            return;
        }
        _startedByUs = NO;
    }
    Log(LOG_I, @"Away VPN: disconnecting");
    [_manager.connection stopVPNTunnel];
}

- (void)disconnectSoon {
    NSInteger gen;
    @synchronized (self) {
        if (!_startedByUs) {
            return;
        }
        gen = ++_stopGeneration;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kDisconnectGrace * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        BOOL stillWanted;
        @synchronized (self) {
            stillWanted = gen == self->_stopGeneration;
        }
        if (stillWanted) {
            [self disconnect];
        }
    });
}

#endif

@end
