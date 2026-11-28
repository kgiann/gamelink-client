//
//  GLTopShelfLoader.m
//  GameLink
//

#import "GLTopShelfLoader.h"
#import "GLTopShelfModel.h"
#import "GLSteamLibrary.h"
#import "GLHostActions.h"

#import <Security/Security.h>

// Same fixed id as HttpManager (all Moonlight clients share it).
static NSString* const kUniqueId = @"0123456789ABCDEF";
static const NSTimeInterval kRequestTimeout = 3.0;
static const NSTimeInterval kArtTimeout = 4.0;

#pragma mark - Session delegate

// Pins the host certificate saved at pairing and answers the client
// certificate challenge with the paired identity, as HttpManager does.
@interface GLTopShelfSessionDelegate : NSObject <NSURLSessionDelegate>
- (instancetype)initWithServerCert:(NSData*)serverCert identityP12:(NSData*)p12;
@property (nonatomic, readonly) BOOL hasIdentity;
@end

@implementation GLTopShelfSessionDelegate {
    NSData* _serverCert;
    SecIdentityRef _identity;
}

- (instancetype)initWithServerCert:(NSData*)serverCert identityP12:(NSData*)p12 {
    self = [super init];
    if (self) {
        _serverCert = [serverCert copy];
        if (p12.length > 0) {
            NSDictionary* options = @{ (__bridge id)kSecImportExportPassphrase: @"limelight" };
            CFArrayRef items = NULL;
            if (SecPKCS12Import((__bridge CFDataRef)p12, (__bridge CFDictionaryRef)options, &items) == errSecSuccess &&
                items != NULL && CFArrayGetCount(items) > 0) {
                CFDictionaryRef first = CFArrayGetValueAtIndex(items, 0);
                SecIdentityRef identity = (SecIdentityRef)CFDictionaryGetValue(first, kSecImportItemIdentity);
                if (identity != NULL) {
                    _identity = (SecIdentityRef)CFRetain(identity);
                }
            }
            if (items != NULL) {
                CFRelease(items);
            }
        }
    }
    return self;
}

- (void)dealloc {
    if (_identity != NULL) {
        CFRelease(_identity);
    }
}

- (BOOL)hasIdentity {
    return _identity != NULL;
}

- (void)URLSession:(NSURLSession*)session didReceiveChallenge:(NSURLAuthenticationChallenge*)challenge
 completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential*))completionHandler {
    NSString* method = challenge.protectionSpace.authenticationMethod;
    if ([method isEqualToString:NSURLAuthenticationMethodServerTrust]) {
        SecTrustRef trust = challenge.protectionSpace.serverTrust;
        BOOL pinned = NO;
        if (trust != NULL && SecTrustGetCertificateCount(trust) == 1) {
            CFArrayRef chain = SecTrustCopyCertificateChain(trust);
            if (chain != NULL && CFArrayGetCount(chain) == 1) {
                SecCertificateRef cert = (SecCertificateRef)CFArrayGetValueAtIndex(chain, 0);
                NSData* der = (__bridge_transfer NSData*)SecCertificateCopyData(cert);
                pinned = [der isEqualToData:_serverCert];
            }
            if (chain != NULL) {
                CFRelease(chain);
            }
        }
        if (pinned) {
            completionHandler(NSURLSessionAuthChallengeUseCredential, [NSURLCredential credentialForTrust:trust]);
        } else {
            completionHandler(NSURLSessionAuthChallengeCancelAuthenticationChallenge, nil);
        }
    } else if ([method isEqualToString:NSURLAuthenticationMethodClientCertificate] && _identity != NULL) {
        SecCertificateRef cert = NULL;
        SecIdentityCopyCertificate(_identity, &cert);
        NSArray* certs = cert != NULL ? @[ (__bridge_transfer id)cert ] : @[];
        completionHandler(NSURLSessionAuthChallengeUseCredential,
                          [NSURLCredential credentialWithIdentity:_identity certificates:certs persistence:NSURLCredentialPersistenceForSession]);
    } else {
        completionHandler(NSURLSessionAuthChallengePerformDefaultHandling, nil);
    }
}

@end

#pragma mark - Loader

@implementation GLTopShelfLoader {
    GLSharedContainer* _container;
    dispatch_queue_t _queue;
}

- (instancetype)initWithContainer:(GLSharedContainer*)container {
    self = [super init];
    if (self) {
        _container = container;
        _probeTimeout = 1.5;
        _queue = dispatch_queue_create("GameLink.TopShelfLoader", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (GLTopShelfSnapshot*)cachedSnapshot {
    // The host refused the library last time it answered: keep saying so.
    if (_container.lastMissing.length > 0) {
        return [GLTopShelfSnapshot openWithMissing:_container.lastMissing];
    }
    NSArray<GLSteamGame*>* games = _container.cachedLibrary;
    if (games.count > 0) {
        return [GLTopShelfSnapshot cachedWithGames:games runningAppId:_container.cachedRunningAppId];
    }
    return [GLTopShelfSnapshot openWithMissing:nil];
}

- (NSURL*)urlForPath:(NSString*)path query:(NSString*)query {
    NSString* address = _container.hostAddress;
    if ([address containsString:@":"]) {
        address = [NSString stringWithFormat:@"[%@]", address]; // IPv6 literal
    }
    return [NSURL URLWithString:[NSString stringWithFormat:@"https://%@:%u%@?uniqueid=%@%@",
                                 address, _container.httpsPort, path, kUniqueId, query ?: @""]];
}

- (void)get:(NSURL*)url session:(NSURLSession*)session timeout:(NSTimeInterval)timeout
 completion:(void (^)(NSData* _Nullable data))completion {
    NSMutableURLRequest* request = [NSMutableURLRequest requestWithURL:url
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:timeout];
    [[session dataTaskWithRequest:request completionHandler:^(NSData* data, NSURLResponse* response, NSError* error) {
        completion(error == nil ? data : nil);
    }] resume];
}

- (void)loadWithBudget:(NSTimeInterval)budget completion:(void (^)(GLTopShelfSnapshot*))completion {
    __block BOOL finished = NO;
    __block GLTopShelfSnapshot* best = nil;
    dispatch_queue_t queue = _queue;
    void (^finish)(GLTopShelfSnapshot*) = ^(GLTopShelfSnapshot* snapshot) {
        dispatch_async(queue, ^{
            if (!finished) {
                finished = YES;
                completion(snapshot);
            }
        });
    };

    GLSharedContainer* container = _container;
    if (!container.hasHost) {
        finish([GLTopShelfSnapshot openWithMissing:GLTopShelfMissingSetup]);
        return;
    }
    GLTopShelfSessionDelegate* delegate = [[GLTopShelfSessionDelegate alloc] initWithServerCert:container.serverCert
                                                                                    identityP12:container.clientIdentityP12];
    if (!delegate.hasIdentity) {
        finish([GLTopShelfSnapshot openWithMissing:GLTopShelfMissingSetup]);
        return;
    }

    best = [self cachedSnapshot];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(budget * NSEC_PER_SEC)), queue, ^{
        if (!finished) {
            finished = YES;
            completion(best);
        }
    });

    NSURLSessionConfiguration* config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.URLCache = nil;
    config.HTTPMaximumConnectionsPerHost = 4;
    config.waitsForConnectivity = NO;
    config.timeoutIntervalForResource = MAX(budget, kArtTimeout) + kArtTimeout;
    NSURLSession* session = [NSURLSession sessionWithConfiguration:config delegate:delegate delegateQueue:nil];

    // 1. Is the host awake? A short probe; a sleeping PC just times out.
    [self get:[self urlForPath:@"/serverinfo" query:nil] session:session timeout:_probeTimeout completion:^(NSData* data) {
        GLHostAnswer* answer = [GLHostAnswer answerFromXML:data];
        if (!answer.isOk) {
            [session invalidateAndCancel];
            finish(best);
            return;
        }
        GLHostCapabilities* caps = [GLHostCapabilities capabilitiesFromAnswer:answer];
        if (![caps allowsSteamLibrary]) {
            GLTopShelfSnapshot* open = [GLTopShelfSnapshot liveWithCapabilities:caps status:nil games:@[]];
            [container saveLastMissing:open.missing];
            [session invalidateAndCancel];
            finish(open);
            return;
        }

        // 2. Status (for the running game) and the library, together.
        __block GLHostStatus* status = nil;
        __block NSArray<GLSteamGame*>* games = nil;
        dispatch_group_t group = dispatch_group_create();
        if ([caps allows:GLHostActionStatus]) {
            dispatch_group_enter(group);
            [self get:[self urlForPath:@"/gamelink/status" query:nil] session:session timeout:kRequestTimeout completion:^(NSData* statusData) {
                status = [GLHostStatus statusFromAnswer:[GLHostAnswer answerFromXML:statusData]];
                dispatch_group_leave(group);
            }];
        }
        dispatch_group_enter(group);
        [self get:[self urlForPath:@"/gamelink/steam/library" query:nil] session:session timeout:kRequestTimeout completion:^(NSData* libraryData) {
            games = [GLSteamLibrary gamesFromXML:libraryData];
            dispatch_group_leave(group);
        }];

        dispatch_group_notify(group, queue, ^{
            if (games == nil) {
                [session invalidateAndCancel];
                finish(best);
                return;
            }
            GLTopShelfSnapshot* live = [GLTopShelfSnapshot liveWithCapabilities:caps status:status games:games];
            best = live;
            [container saveLibrary:live.games runningAppId:live.runningAppId date:[NSDate date]];
            [container saveLastMissing:nil];
            NSMutableSet* ids = [NSMutableSet set];
            for (GLSteamGame* game in live.games) {
                [ids addObject:@(game.appId)];
            }
            [container pruneArtKeepingAppIds:ids];

            // 3. Artwork not cached yet (it rarely changes).
            dispatch_group_t art = dispatch_group_create();
            [live.games enumerateObjectsUsingBlock:^(GLSteamGame* game, NSUInteger index, BOOL* stop) {
                NSMutableArray<NSString*>* kinds = [NSMutableArray array];
                if (game.posterArtKind != nil) {
                    [kinds addObject:game.posterArtKind];
                }
                // The carousel shows only the first few games, with wide art.
                if (container.topShelfStyle == GLTopShelfStyleCarousel && index < GLTopShelfCarouselCount) {
                    for (NSString* wide in @[ GLSteamArtHero, GLSteamArtLogo ]) {
                        if ([game.artKinds containsObject:wide]) {
                            [kinds addObject:wide];
                        }
                    }
                }
                for (NSString* kind in kinds) {
                    if ([container hasArtForAppId:game.appId kind:kind]) {
                        continue;
                    }
                    dispatch_group_enter(art);
                    NSString* query = [NSString stringWithFormat:@"&appid=%ld&kind=%@", (long)game.appId, kind];
                    [self get:[self urlForPath:@"/gamelink/steam/art" query:query] session:session timeout:kArtTimeout completion:^(NSData* image) {
                        [container saveArt:image appId:game.appId kind:kind];
                        dispatch_group_leave(art);
                    }];
                }
            }];
            dispatch_group_notify(art, queue, ^{
                [session finishTasksAndInvalidate];
                finish(live);
            });
        });
    }];
}

@end
