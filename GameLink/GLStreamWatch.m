//
//  GLStreamWatch.m
//  GameLink
//

#import "GLStreamWatch.h"
#import "GLNetworkPath.h"
#import "GLAwayVPN.h"
#import "Logger.h"

#import <Network/Network.h>

NSString* const GLStreamWatchReconnectNotification = @"GLStreamWatchReconnect";

// The network settles (Wi-Fi leaving, the VPN's tunnel moving) before deciding.
static const NSTimeInterval kSettle = 2.0;
// A break this soon after a network change is put down to it.
static const NSTimeInterval kRecentChange = 15.0;
// Never more than this many reconnects in kReconnectWindow: a host or network
// problem that reconnecting doesn't fix shows its error instead.
static const NSUInteger kMaxReconnects = 3;
static const NSTimeInterval kReconnectWindow = 120.0;

@implementation GLStreamWatch {
    dispatch_queue_t _queue;          // everything below is used on it
    nw_path_monitor_t _monitor;
    NSString* _hostAddress;
    GLNetworkPath* _path;
    NSUInteger _watch;                // bumped by start/stop: stale checks do nothing
    BOOL _sawFirstUpdate;
    CFAbsoluteTime _lastChange;       // 0: none during this stream
    NSMutableArray<NSNumber*>* _reconnectTimes;
    BOOL _reconnectRequested;
}

+ (GLStreamWatch*)shared {
    static GLStreamWatch* shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[GLStreamWatch alloc] init];
    });
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        _queue = dispatch_queue_create("GameLink.StreamWatch", DISPATCH_QUEUE_SERIAL);
        _reconnectTimes = [NSMutableArray array];
    }
    return self;
}

static BOOL awayVPNAvailable(void) {
    return [GLAwayVPN isSupported] && [GLAwayVPN shared].state != GLAwayVPNStateNotSetUp;
}

- (void)startWithHostAddress:(NSString*)hostAddress path:(GLNetworkPath*)path {
    dispatch_sync(_queue, ^{
        [self stopOnQueue];
        self->_reconnectRequested = NO;
        if ([GLNetworkPath ipv4FromAddressString:hostAddress] == 0 || path.kind == GLNetworkPathUnknown) {
            return; // no LAN address: nothing to compare against
        }
        self->_hostAddress = [hostAddress copy];
        self->_path = path;
        self->_sawFirstUpdate = NO;
        self->_lastChange = 0;
        NSUInteger watch = self->_watch;

        nw_path_monitor_t monitor = nw_path_monitor_create();
        nw_path_monitor_set_queue(monitor, self->_queue);
        nw_path_monitor_set_update_handler(monitor, ^(nw_path_t update) {
            [self networkChangedForWatch:watch];
        });
        nw_path_monitor_start(monitor);
        self->_monitor = monitor;
    });
}

- (void)stop {
    dispatch_sync(_queue, ^{
        [self stopOnQueue];
    });
}

- (void)stopOnQueue {
    _watch++;
    if (_monitor != nil) {
        nw_path_monitor_cancel(_monitor);
        _monitor = nil;
    }
    _path = nil;
    _hostAddress = nil;
}

- (void)networkChangedForWatch:(NSUInteger)watch {
    if (watch != _watch) return;
    if (!_sawFirstUpdate) {
        _sawFirstUpdate = YES; // the monitor's report of how things are now
        return;
    }
    _lastChange = CFAbsoluteTimeGetCurrent();
    CFAbsoluteTime change = _lastChange;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kSettle * NSEC_PER_SEC)), _queue, ^{
        if (watch != self->_watch || change != self->_lastChange) return; // stopped, or still changing
        GLNetworkPath* now = [GLNetworkPath pathToHost:self->_hostAddress];
        uint32_t address = [GLNetworkPath ipv4FromAddressString:self->_hostAddress];
        if ([GLNetworkPath shouldReconnectFrom:self->_path to:now hostAddress:address awayVPN:awayVPNAvailable()]) {
            [self requestReconnectFrom:self->_path to:now why:@"network changed"];
        }
    });
}

- (BOOL)mayReconnect {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    NSIndexSet* old = [_reconnectTimes indexesOfObjectsPassingTest:^BOOL(NSNumber* t, NSUInteger i, BOOL* stop) {
        return now - t.doubleValue > kReconnectWindow;
    }];
    [_reconnectTimes removeObjectsAtIndexes:old];
    return _reconnectTimes.count < kMaxReconnects;
}

// On the queue.
- (BOOL)requestReconnectFrom:(GLNetworkPath*)from to:(GLNetworkPath*)to why:(NSString*)why {
    if (![self mayReconnect]) {
        Log(LOG_W, @"Stream watch: %@ (%@ -> %@), but reconnected %lu times lately: not again",
            why, from, to, (unsigned long)_reconnectTimes.count);
        return NO;
    }
    Log(LOG_I, @"Stream watch: %@ (%@ -> %@): reconnecting", why, from, to);
    [_reconnectTimes addObject:@(CFAbsoluteTimeGetCurrent())];
    _reconnectRequested = YES;
    [self stopOnQueue];
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:GLStreamWatchReconnectNotification object:self];
    });
    return YES;
}

- (BOOL)shouldReconnectAfterDrop {
    __block NSUInteger watch = 0;
    __block NSString* hostAddress = nil;
    __block GLNetworkPath* from = nil;
    __block BOOL alreadyRequested = NO;
    dispatch_sync(_queue, ^{
        watch = self->_watch;
        hostAddress = self->_hostAddress;
        from = self->_path;
        alreadyRequested = self->_reconnectRequested;
    });
    if (alreadyRequested) {
        return YES; // the network change got there first
    }
    if (from == nil) {
        return NO; // not watching (no LAN address)
    }

    uint32_t address = [GLNetworkPath ipv4FromAddressString:hostAddress];
    BOOL awayVPN = awayVPNAvailable();
    // The break usually comes first; the interfaces catch up within a moment.
    for (NSTimeInterval waited = 0; ; waited += 0.25) {
        GLNetworkPath* now = [GLNetworkPath pathToHost:hostAddress];
        BOOL usable = now.kind == GLNetworkPathHome || now.kind == GLNetworkPathVPN ||
                      (now.kind == GLNetworkPathNone && awayVPN);
        __block CFAbsoluteTime lastChange = 0;
        dispatch_sync(_queue, ^{
            lastChange = self->_lastChange;
        });
        BOOL changedLately = lastChange != 0 && CFAbsoluteTimeGetCurrent() - lastChange < kRecentChange;

        if ([GLNetworkPath shouldReconnectFrom:from to:now hostAddress:address awayVPN:awayVPN] ||
            (usable && (now.kind != from.kind || changedLately))) {
            __block BOOL requested = NO;
            dispatch_sync(_queue, ^{
                if (watch == self->_watch) {
                    requested = [self requestReconnectFrom:from to:now why:@"stream broke after a network change"];
                } else {
                    requested = self->_reconnectRequested;
                }
            });
            return requested;
        }
        if (waited >= kSettle) {
            __block BOOL requested = NO;
            dispatch_sync(_queue, ^{
                requested = self->_reconnectRequested;
            });
            return requested;
        }
        [NSThread sleepForTimeInterval:0.25];
    }
}

- (BOOL)takeReconnectRequest {
    __block BOOL requested = NO;
    dispatch_sync(_queue, ^{
        requested = self->_reconnectRequested;
        self->_reconnectRequested = NO;
    });
    return requested;
}

@end
