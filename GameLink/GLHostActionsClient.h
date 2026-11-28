//
//  GLHostActionsClient.h
//  GameLink
//
//  Makes the host actions requests (GLHostActions.h) over the paired HTTPS
//  connection with the app's client certificate. Requests run one at a time off
//  the main thread; completions run on the main thread with either a result or
//  a sentence describing the failure.
//

#import <Foundation/Foundation.h>
#import "GLHostActions.h"

@class StreamConfiguration;

NS_ASSUME_NONNULL_BEGIN

@interface GLHostActionsClient : NSObject

- (instancetype)initWithStreamConfig:(StreamConfiguration*)config;

- (void)fetchCapabilities:(void (^)(GLHostCapabilities* _Nullable caps, NSString* _Nullable error))completion;
- (void)fetchStatus:(void (^)(GLHostStatus* _Nullable status, NSString* _Nullable error))completion;
- (void)runAction:(NSString*)action completion:(void (^)(GLHostActionResult* _Nullable result, NSString* _Nullable error))completion;

@end

NS_ASSUME_NONNULL_END
