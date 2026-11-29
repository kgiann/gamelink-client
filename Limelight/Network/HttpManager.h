//
//  HttpManager.h
//  Moonlight
//
//  Created by Diego Waxemberg on 10/16/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "HttpResponse.h"
#import "HttpRequest.h"
#import "StreamConfiguration.h"
#import "TemporaryHost.h"

@interface HttpManager : NSObject <NSURLSessionDelegate>

- (id) initWithHost:(TemporaryHost*) host;
- (id) initWithAddress:(NSString*) hostAddressPortString httpsPort:(unsigned short) httpsPort serverCert:(NSData*) serverCert;
- (void) setServerCert:(NSData*) serverCert;
- (NSURLRequest*) newPairRequest:(NSData*)salt clientCert:(NSData*)clientCert;
- (NSURLRequest*) newUnpairRequest;
- (NSURLRequest*) newChallengeRequest:(NSData*)challenge;
- (NSURLRequest*) newChallengeRespRequest:(NSData*)challengeResp;
- (NSURLRequest*) newClientSecretRespRequest:(NSString*)clientPairSecret;
- (NSURLRequest*) newPairChallenge;
- (NSURLRequest*) newAppListRequest;
- (NSURLRequest*) newServerInfoRequest:(bool)fastFail;
- (NSURLRequest*) newHttpServerInfoRequest:(bool)fastFail;
- (NSURLRequest*) newHttpServerInfoRequest;
- (NSURLRequest*) newLaunchOrResumeRequest:(NSString*)verb config:(StreamConfiguration*)config;
- (NSURLRequest*) newQuitAppRequest;
- (NSURLRequest*) newAppAssetRequestWithAppId:(NSString*)appId;
// GameLink host actions API (paired HTTPS server, client certificate)
- (NSURLRequest*) newGameLinkStatusRequest;
- (NSURLRequest*) newGameLinkActionRequest:(NSString*)actionId;
// An action with a state argument (&state=..., e.g. pointer on/off).
- (NSURLRequest*) newGameLinkActionRequest:(NSString*)actionId state:(NSString*)state;
- (NSURLRequest*) newGameLinkSteamLaunchRequest:(NSInteger)steamAppId replace:(BOOL)replace;
- (NSURLRequest*) newGameLinkSteamOpenRequest:(NSInteger)steamAppId;
- (NSURLRequest*) newGameLinkPadsRequest:(NSString*)padsValue;
- (void) executeRequestSynchronously:(HttpRequest*)request;

@end


