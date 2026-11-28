//
//  GLTopShelfBridge.m
//  GameLink
//

#import "GLTopShelfBridge.h"

#if TARGET_OS_TV

#import <TVServices/TVServices.h>

#import "GLTopShelfModel.h"
#import "GLTopShelfLoader.h"
#import "GLSteamLibrary.h"
#import "CryptoManager.h"
#import "TemporaryHost.h"
#import "Utils.h"

// The app is in no hurry (it is not holding up the home screen), so artwork
// gets more time than in the extension.
static const NSTimeInterval kAppRefreshBudget = 20.0;

NSString* const GLTopShelfLinkNotification = @"GLTopShelfLinkNotification";

static GLTopShelfLink* gPendingLink;

@implementation GLTopShelfBridge

+ (void)publishHost:(TemporaryHost*)host {
    GLSharedContainer* container = [GLSharedContainer sharedContainer];
    NSString* address = [Utils addressPortStringToAddress:host.activeAddress ?: host.address];
    if (container == nil || address.length == 0 || host.httpsPort == 0 || host.serverCert.length == 0) {
        return;
    }
    [container saveHostAddress:address httpsPort:host.httpsPort serverCert:host.serverCert];
    NSData* p12 = [CryptoManager readP12FromFile];
    if (p12.length > 0 && ![container saveClientIdentityP12:p12]) {
        Log(LOG_W, @"Top Shelf: could not store the client identity in the shared keychain");
    }
}

+ (void)refreshAfterStreamEnded {
    GLSharedContainer* container = [GLSharedContainer sharedContainer];
    if (container == nil) {
        return;
    }
    static GLTopShelfLoader* loader; // one refresh at a time is plenty
    static BOOL busy;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (busy) {
            return;
        }
        busy = YES;
        // Often called as the app goes to the background (Home pressed during
        // a stream): ask for the time to finish.
        __block UIBackgroundTaskIdentifier task = [UIApplication.sharedApplication
            beginBackgroundTaskWithName:@"GameLink Top Shelf" expirationHandler:^{
                [UIApplication.sharedApplication endBackgroundTask:task];
                task = UIBackgroundTaskInvalid;
            }];
        if (loader == nil) {
            loader = [[GLTopShelfLoader alloc] initWithContainer:container];
            loader.probeTimeout = 3.0;
        }
        [loader loadWithBudget:kAppRefreshBudget completion:^(GLTopShelfSnapshot* snapshot) {
            dispatch_async(dispatch_get_main_queue(), ^{
                busy = NO;
                Log(LOG_I, @"Top Shelf: %lu games (%@), running %ld",
                    (unsigned long)snapshot.games.count, snapshot.live ? @"live" : @"cached", (long)snapshot.runningAppId);
                [TVTopShelfContentProvider topShelfContentDidChange];
                if (task != UIBackgroundTaskInvalid) {
                    [UIApplication.sharedApplication endBackgroundTask:task];
                    task = UIBackgroundTaskInvalid;
                }
            });
        }];
    });
}

+ (void)setPendingLink:(GLTopShelfLink*)link {
    gPendingLink = link;
    [[NSNotificationCenter defaultCenter] postNotificationName:GLTopShelfLinkNotification object:nil];
}

+ (GLTopShelfLink*)takePendingLink {
    GLTopShelfLink* link = gPendingLink;
    gPendingLink = nil;
    return link;
}

+ (GLTopShelfStyle)topShelfStyle {
    GLSharedContainer* container = [GLSharedContainer sharedContainer];
    return container != nil ? container.topShelfStyle : GLTopShelfStyleCarousel;
}

+ (void)setTopShelfStyle:(GLTopShelfStyle)style {
    GLSharedContainer* container = [GLSharedContainer sharedContainer];
    if (container == nil || container.topShelfStyle == style) {
        return;
    }
    container.topShelfStyle = style;
    [TVTopShelfContentProvider topShelfContentDidChange];
}

+ (NSString*)cachedNameForAppId:(NSInteger)appId {
    for (GLSteamGame* game in [GLSharedContainer sharedContainer].cachedLibrary) {
        if (game.appId == appId) {
            return game.name;
        }
    }
    return nil;
}

@end

#endif
