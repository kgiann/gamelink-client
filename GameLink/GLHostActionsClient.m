//
//  GLHostActionsClient.m
//  GameLink
//

#import "GLHostActionsClient.h"
#import "HttpManager.h"
#import "HttpRequest.h"
#import "HttpResponse.h"
#import "StreamConfiguration.h"

@implementation GLHostActionsClient {
    NSString* _host;
    unsigned short _httpsPort;
    NSData* _serverCert;
    dispatch_queue_t _queue;
}

- (instancetype)initWithStreamConfig:(StreamConfiguration*)config {
    self = [super init];
    if (self) {
        _host = [config.host copy];
        _httpsPort = config.httpsPort;
        _serverCert = [config.serverCert copy];
        _queue = dispatch_queue_create("GameLink.HostActions", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

// Runs the request built by makeRequest on the serial queue and hands the parsed
// answer (or the failure sentence) to completion on the main thread.
- (void)perform:(NSURLRequest* _Nullable (^)(HttpManager* manager))makeRequest
     completion:(void (^)(GLHostAnswer* answer, NSString* _Nullable error))completion {
    NSString* host = _host;
    unsigned short httpsPort = _httpsPort;
    NSData* serverCert = _serverCert;
    dispatch_async(_queue, ^{
        HttpManager* manager = [[HttpManager alloc] initWithAddress:host httpsPort:httpsPort serverCert:serverCert];
        HttpResponse* response = [[HttpResponse alloc] init];
        [manager executeRequestSynchronously:[HttpRequest requestForResponse:response withUrlRequest:makeRequest(manager)]];

        GLHostAnswer* answer = [GLHostAnswer answerFromXML:response.data];
        NSString* error = [answer failureDescriptionWithTransportCode:response.statusCode
                                                     transportMessage:answer.statusCode == 0 ? response.statusMessage : nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(answer, error);
        });
    });
}

- (void)fetchCapabilities:(void (^)(GLHostCapabilities*, NSString*))completion {
    [self perform:^NSURLRequest*(HttpManager* manager) {
        return [manager newServerInfoRequest:false];
    } completion:^(GLHostAnswer* answer, NSString* error) {
        if (error != nil) {
            completion(nil, error);
            return;
        }
        completion([GLHostCapabilities capabilitiesFromAnswer:answer], nil);
    }];
}

- (void)fetchStatus:(void (^)(GLHostStatus*, NSString*))completion {
    [self perform:^NSURLRequest*(HttpManager* manager) {
        return [manager newGameLinkStatusRequest];
    } completion:^(GLHostAnswer* answer, NSString* error) {
        GLHostStatus* status = error == nil ? [GLHostStatus statusFromAnswer:answer] : nil;
        completion(status, error);
    }];
}

- (void)runAction:(NSString*)action completion:(void (^)(GLHostActionResult*, NSString*))completion {
    [self runAction:action state:nil completion:completion];
}

- (void)runAction:(NSString*)action state:(NSString*)state completion:(void (^)(GLHostActionResult*, NSString*))completion {
    [self perform:^NSURLRequest*(HttpManager* manager) {
        return [manager newGameLinkActionRequest:action state:state];
    } completion:^(GLHostAnswer* answer, NSString* error) {
        GLHostActionResult* result = error == nil ? [GLHostActionResult resultFromAnswer:answer] : nil;
        completion(result, error);
    }];
}

- (void)launchSteamApp:(NSInteger)appId replace:(BOOL)replace completion:(void (^)(GLSteamLaunchAnswer*, NSString*))completion {
    [self perform:^NSURLRequest*(HttpManager* manager) {
        return [manager newGameLinkSteamLaunchRequest:appId replace:replace];
    } completion:^(GLHostAnswer* answer, NSString* error) {
        completion([GLSteamLaunchAnswer answerFromHostAnswer:answer], error);
    }];
}

- (void)openSteamPage:(NSInteger)appId completion:(void (^)(NSInteger, NSString*))completion {
    [self perform:^NSURLRequest*(HttpManager* manager) {
        return [manager newGameLinkSteamOpenRequest:appId];
    } completion:^(GLHostAnswer* answer, NSString* error) {
        completion(answer.statusCode, error);
    }];
}

- (void)sendPads:(NSString*)padsValue completion:(void (^)(NSInteger, NSString*))completion {
    [self perform:^NSURLRequest*(HttpManager* manager) {
        return [manager newGameLinkPadsRequest:padsValue];
    } completion:^(GLHostAnswer* answer, NSString* error) {
        completion(answer.statusCode, error);
    }];
}

@end
