//
//  GLHostActions.m
//  GameLink
//

#import "GLHostActions.h"

#include <libxml2/libxml/parser.h>
#include <libxml2/libxml/tree.h>

NSString* const GLHostActionStatus = @"status";
NSString* const GLHostActionSleep = @"sleep";
NSString* const GLHostActionCancelSleep = @"cancel_sleep";
NSString* const GLHostActionQuitGame = @"quit_game";
NSString* const GLHostActionFocusSteam = @"focus_steam";
NSString* const GLHostActionCloseWindow = @"close_window";
NSString* const GLHostActionSteamLibrary = @"steam_library";
NSString* const GLHostActionSteamLaunch = @"steam_launch";
NSString* const GLHostActionTakeOver = @"take_over";
NSString* const GLHostActionPointer = @"pointer";

static NSString* GLStringFromXml(const xmlChar* value) {
    if (value == NULL) {
        return nil;
    }
    return [NSString stringWithUTF8String:(const char*)value];
}

static NSSet<NSString*>* GLCommaList(NSString* list) {
    NSMutableSet* items = [NSMutableSet set];
    for (NSString* item in [list componentsSeparatedByString:@","]) {
        NSString* trimmed = [item stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length > 0) {
            [items addObject:trimmed];
        }
    }
    return items;
}

#pragma mark - GLHostAnswer

@interface GLHostAnswer ()
@property (nonatomic, readwrite) NSInteger statusCode;
@property (nonatomic, readwrite, nullable) NSString* statusMessage;
@property (nonatomic, readwrite) NSDictionary<NSString*, NSString*>* fields;
@property (nonatomic, readwrite) NSArray<NSString*>* clients;
@end

@implementation GLHostAnswer

+ (instancetype)answerFromXML:(NSData*)xml {
    GLHostAnswer* answer = [[GLHostAnswer alloc] init];
    answer.fields = @{};
    answer.clients = @[];
    if (xml.length == 0) {
        return answer;
    }

    xmlDocPtr doc = xmlReadMemory(xml.bytes, (int)xml.length, NULL, NULL, XML_PARSE_NONET | XML_PARSE_NOERROR | XML_PARSE_NOWARNING);
    if (doc == NULL) {
        return answer;
    }
    xmlNodePtr root = xmlDocGetRootElement(doc);
    if (root == NULL || xmlStrcmp(root->name, (const xmlChar*)"root") != 0) {
        xmlFreeDoc(doc);
        return answer;
    }

    xmlChar* code = xmlGetProp(root, (const xmlChar*)"status_code");
    if (code != NULL) {
        answer.statusCode = [GLStringFromXml(code) integerValue];
        xmlFree(code);
    }
    xmlChar* message = xmlGetProp(root, (const xmlChar*)"status_message");
    if (message != NULL) {
        answer.statusMessage = GLStringFromXml(message);
        xmlFree(message);
    }

    NSMutableDictionary* fields = [NSMutableDictionary dictionary];
    NSMutableArray* clients = [NSMutableArray array];
    for (xmlNodePtr node = root->children; node != NULL; node = node->next) {
        if (node->type != XML_ELEMENT_NODE) {
            continue;
        }
        NSString* name = GLStringFromXml(node->name);
        if ([name isEqualToString:@"clients"]) {
            for (xmlNodePtr client = node->children; client != NULL; client = client->next) {
                if (client->type == XML_ELEMENT_NODE && xmlStrcmp(client->name, (const xmlChar*)"client") == 0) {
                    xmlChar* text = xmlNodeGetContent(client);
                    NSString* clientName = GLStringFromXml(text);
                    if (clientName.length > 0) {
                        [clients addObject:clientName];
                    }
                    xmlFree(text);
                }
            }
            continue;
        }
        xmlChar* text = xmlNodeGetContent(node);
        fields[name] = GLStringFromXml(text) ?: @"";
        xmlFree(text);
    }
    xmlFreeDoc(doc);

    answer.fields = fields;
    answer.clients = clients;
    return answer;
}

- (BOOL)isOk {
    return self.statusCode == 200;
}

- (NSString*)failureDescriptionWithTransportCode:(NSInteger)transportCode transportMessage:(NSString*)transportMessage {
    if (self.isOk) {
        return nil;
    }
    switch (self.statusCode) {
        case 0:
            if (transportMessage.length > 0) {
                return [NSString stringWithFormat:@"The host did not answer: %@", transportMessage];
            }
            return @"The host did not answer.";
        case 401:
            return @"The host does not know this device. Pair it again.";
        case 403:
            return @"This device is not allowed to do that. Check gamelink_permissions.json on the host.";
        case 404:
            return @"The host does not offer that action. Is gamelink_actions enabled?";
        case 409:
            return self.statusMessage.length > 0
                ? [NSString stringWithFormat:@"Not now: %@", self.statusMessage]
                : @"The host cannot do that right now.";
        case 503:
            return @"The host does not support that action.";
        default:
            if (self.statusMessage.length > 0) {
                return [NSString stringWithFormat:@"The host refused (%ld): %@", (long)self.statusCode, self.statusMessage];
            }
            return [NSString stringWithFormat:@"The host refused (%ld).", (long)self.statusCode];
    }
}

@end

#pragma mark - GLHostCapabilities

@interface GLHostCapabilities ()
@property (nonatomic, readwrite) BOOL isGameLinkHost;
@property (nonatomic, readwrite) BOOL actionsEnabled;
@property (nonatomic, readwrite) BOOL steamEnabled;
@property (nonatomic, readwrite) NSSet<NSString*>* permittedActions;
@end

@implementation GLHostCapabilities

+ (instancetype)capabilitiesFromServerInfo:(NSData*)xml {
    return [self capabilitiesFromAnswer:[GLHostAnswer answerFromXML:xml]];
}

+ (instancetype)capabilitiesFromAnswer:(GLHostAnswer*)answer {
    GLHostCapabilities* caps = [[GLHostCapabilities alloc] init];
    caps.isGameLinkHost = answer.fields[@"GameLinkVersion"].length > 0;
    NSSet<NSString*>* features = GLCommaList(answer.fields[@"GameLinkFeatures"] ?: @"");
    caps.actionsEnabled = caps.isGameLinkHost && [features containsObject:@"actions"];
    caps.steamEnabled = caps.actionsEnabled && [features containsObject:@"steam"];

    NSSet<NSString*>* permitted = caps.actionsEnabled ? GLCommaList(answer.fields[@"GameLinkActions"] ?: @"") : [NSSet set];
    if ([permitted containsObject:@"all"]) {
        permitted = [NSSet setWithObjects:GLHostActionStatus, GLHostActionSleep, GLHostActionCancelSleep,
                     GLHostActionQuitGame, GLHostActionFocusSteam, GLHostActionCloseWindow,
                     GLHostActionSteamLibrary, GLHostActionSteamLaunch, nil];
    }
    caps.permittedActions = permitted;
    return caps;
}

- (BOOL)allows:(NSString*)action {
    return self.actionsEnabled && [self.permittedActions containsObject:action];
}

- (BOOL)allowsSteamLibrary {
    return self.steamEnabled && [self allows:GLHostActionSteamLibrary];
}

- (BOOL)allowsSteamLaunch {
    return self.steamEnabled && [self allows:GLHostActionSteamLaunch];
}

@end

#pragma mark - GLHostStatus

@interface GLHostStatus ()
@property (nonatomic, readwrite) BOOL gameRunning;
@property (nonatomic, readwrite) NSInteger steamAppId;
@property (nonatomic, readwrite, copy) NSString* gameName;
@property (nonatomic, readwrite, copy) NSString* foreground;
@property (nonatomic, readwrite, copy) NSString* foregroundProcess;
@property (nonatomic, readwrite) BOOL sleepPending;
@property (nonatomic, readwrite) NSInteger sleepIn;
@property (nonatomic, readwrite, copy) NSString* quitState;
@property (nonatomic, readwrite, copy) NSString* quitResult;
@property (nonatomic, readwrite) NSArray<NSString*>* clients;
@property (nonatomic, readwrite) NSInteger ownStreams;
@property (nonatomic, readwrite) BOOL steamRunning;
@property (nonatomic, readwrite) BOOL bigPicture;
@end

@implementation GLHostStatus

+ (instancetype)statusFromAnswer:(GLHostAnswer*)answer {
    if (!answer.isOk) {
        return nil;
    }
    NSDictionary<NSString*, NSString*>* f = answer.fields;
    GLHostStatus* status = [[GLHostStatus alloc] init];
    status.gameRunning = [f[@"game_running"] integerValue] != 0;
    status.steamAppId = [f[@"steam_app_id"] integerValue];
    status.gameName = f[@"game_name"] ?: @"";
    status.foreground = f[@"foreground"] ?: @"";
    status.foregroundProcess = f[@"foreground_process"] ?: @"";
    status.sleepPending = [f[@"sleep_pending"] integerValue] != 0;
    status.sleepIn = (status.sleepPending && f[@"sleep_in"] != nil) ? [f[@"sleep_in"] integerValue] : -1;
    status.quitState = f[@"quit_state"].length > 0 ? f[@"quit_state"] : @"idle";
    status.quitResult = f[@"quit_result"] ?: @"";
    status.clients = answer.clients;
    status.ownStreams = [f[@"own_stream"] integerValue];
    status.steamRunning = [f[@"steam_running"] integerValue] != 0;
    status.bigPicture = [f[@"big_picture"] integerValue] != 0;
    return status;
}

- (BOOL)quitInProgress {
    return ![self.quitState isEqualToString:@"idle"];
}

@end

#pragma mark - GLHostActionResult

@interface GLHostActionResult ()
@property (nonatomic, readwrite, copy) NSString* action;
@property (nonatomic, readwrite, copy) NSString* result;
@property (nonatomic, readwrite) NSInteger sleepIn;
@end

@implementation GLHostActionResult

+ (instancetype)resultFromAnswer:(GLHostAnswer*)answer {
    if (!answer.isOk) {
        return nil;
    }
    GLHostActionResult* result = [[GLHostActionResult alloc] init];
    result.action = answer.fields[@"action"] ?: @"";
    result.result = answer.fields[@"result"] ?: @"";
    result.sleepIn = answer.fields[@"sleep_in"] != nil ? [answer.fields[@"sleep_in"] integerValue] : -1;
    return result;
}

@end
