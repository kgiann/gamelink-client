//
//  GLStreamWatch.h
//  GameLink
//
//  Watches the network during a stream and asks for a reconnect when the way
//  to the host changed: Wi-Fi dropped at home (the stream is pinned to it, so
//  it reconnects over the away VPN), or the home network came back while
//  streaming over a VPN (it reconnects over Wi-Fi and the VPN goes off). Also
//  decides whether a stream that broke should reconnect instead of showing an
//  error. The host keeps the game running, so the reconnect resumes it.
//

#import <Foundation/Foundation.h>

@class GLNetworkPath;

NS_ASSUME_NONNULL_BEGIN

// Posted on the main queue when the stream should end and connect again.
extern NSString* const GLStreamWatchReconnectNotification;

@interface GLStreamWatch : NSObject

+ (GLStreamWatch*)shared;

// From the stream's start until it ends. `hostAddress` is the host's LAN
// address the path was decided for; `path` what the stream uses.
- (void)startWithHostAddress:(NSString*)hostAddress path:(GLNetworkPath*)path;
- (void)stop;

// Blocking (up to a couple of seconds, while the network settles); call off
// the main queue. For a started stream that broke: YES if the network changed
// and the stream should reconnect (then GLStreamWatchReconnectNotification
// follows), NO to report the error as usual.
- (BOOL)shouldReconnectAfterDrop;

// Set when a reconnect was asked for; the launch screen takes it (clears it)
// once the stream screen has gone.
- (BOOL)takeReconnectRequest;

@end

NS_ASSUME_NONNULL_END
