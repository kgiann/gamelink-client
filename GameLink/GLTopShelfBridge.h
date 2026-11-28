//
//  GLTopShelfBridge.h
//  GameLink
//
//  The TV app's side of the Top Shelf: hands the extension what it needs to
//  reach the host (address, pinned certificate, client identity), refreshes
//  the shared library cache while the host is known to be awake, and tells
//  tvOS the row changed. GameLink TV target only; the methods do nothing when
//  the App Group is not available (a build signed without it).
//

#import <Foundation/Foundation.h>
#import "GLTopShelfModel.h"

@class TemporaryHost, GLTopShelfLink;

NS_ASSUME_NONNULL_BEGIN

// Posted on the main thread when a Top Shelf item opened the app.
extern NSString* const GLTopShelfLinkNotification;

@interface GLTopShelfBridge : NSObject

// Copies the paired host and the client identity into the App Group and the
// shared keychain item (no network). Called after each successful connection,
// so an identity paired before Top Shelf existed is carried over without
// pairing again. Any thread.
+ (void)publishHost:(TemporaryHost*)host;

// A stream just ended, so the host is awake for a little longer: re-read
// status, library and new artwork into the cache, then ask tvOS to reload the
// row. The only time the app itself contacts the host for the Top Shelf;
// otherwise only the extension does, when tvOS asks it for content (the row is
// on screen). Any thread; returns at once.
+ (void)refreshAfterStreamEnded;

// The link a Top Shelf item opened the app with: stored by the scene
// delegate (which posts GLTopShelfLinkNotification), taken once by the
// launch screen. Main thread.
+ (void)setPendingLink:(GLTopShelfLink*)link;
+ (nullable GLTopShelfLink*)takePendingLink;

// The Top Shelf style setting (carousel or posters); changing it reloads the
// row. Carousel when the App Group is not available.
+ (GLTopShelfStyle)topShelfStyle;
+ (void)setTopShelfStyle:(GLTopShelfStyle)style;

// The name of a cached library game, for messages (nil when unknown).
+ (nullable NSString*)cachedNameForAppId:(NSInteger)appId;

@end

NS_ASSUME_NONNULL_END
