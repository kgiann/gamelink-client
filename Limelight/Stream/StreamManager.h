//
//  StreamManager.h
//  Moonlight
//
//  Created by Diego Waxemberg on 10/20/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "StreamConfiguration.h"
#import "Connection.h"

@interface StreamManager : NSOperation

- (id) initWithConfig:(StreamConfiguration*)config renderView:(UIView*)view connectionCallbacks:(id<ConnectionCallbacks>)callback;

- (void) stopStream;

// The stream was cancelled before it connected. The host may still hold the
// session that this attempt's launch/resume raised (Sunshine keeps a pending
// one for ping_timeout, 10 s, and ignores new ones meanwhile), encrypted with
// this attempt's key; the next attempt within 30 s reuses the key to match it.
- (void) rememberKeyForReconnect;

- (NSString*) getStatsOverlayText;

@end
