//
//  GLTopShelfLoader.h
//  GameLink
//
//  Reads what Top Shelf shows from the host, without ever waking it: no
//  Wake-on-LAN, one /serverinfo probe with a short timeout, and only when
//  that answers the status, the library and missing artwork. Everything else
//  comes from the GLSharedContainer cache. Used by the Top Shelf extension
//  (each time tvOS asks for content, i.e. the row is shown) and by the app
//  right after a stream ends. Nothing polls: no timers, no other callers.
//
//  Talks HTTPS with NSURLSession directly (pinned server certificate, client
//  identity from the shared keychain item) instead of HttpManager, which needs
//  the app's Core Data, OpenSSL and logging stack.
//

#import <Foundation/Foundation.h>

@class GLSharedContainer, GLTopShelfSnapshot;

NS_ASSUME_NONNULL_BEGIN

@interface GLTopShelfLoader : NSObject

- (instancetype)initWithContainer:(GLSharedContainer*)container;

// Seconds the /serverinfo probe may take before the host counts as asleep.
@property (nonatomic) NSTimeInterval probeTimeout;   // default 1.5

// Calls completion exactly once, on a background queue, within `budget`
// seconds: the live snapshot when the host answered in time, else the cached
// one. Artwork still downloading at the deadline keeps going into the cache.
- (void)loadWithBudget:(NSTimeInterval)budget completion:(void (^)(GLTopShelfSnapshot* snapshot))completion;

@end

NS_ASSUME_NONNULL_END
