//
//  GLSteamLibrary.m
//  GameLink
//

#import "GLSteamLibrary.h"
#import "GLHostActions.h"

#include <libxml2/libxml/parser.h>
#include <libxml2/libxml/tree.h>

NSString* const GLSteamArtPortrait = @"portrait";
NSString* const GLSteamArtHeader = @"header";

static const long long GLMaxSteamAppId = 4294967295LL;

#pragma mark - GLSteamGame

@implementation GLSteamGame

- (instancetype)initWithAppId:(NSInteger)appId name:(NSString*)name lastPlayed:(int64_t)lastPlayed
                  needsUpdate:(BOOL)needsUpdate running:(BOOL)running artKinds:(NSArray<NSString*>*)artKinds {
    self = [super init];
    if (self) {
        _appId = appId;
        _name = [name copy];
        _lastPlayed = lastPlayed;
        _needsUpdate = needsUpdate;
        _running = running;
        _artKinds = [artKinds copy];
    }
    return self;
}

- (NSString*)posterArtKind {
    if ([_artKinds containsObject:GLSteamArtPortrait]) {
        return GLSteamArtPortrait;
    }
    if ([_artKinds containsObject:GLSteamArtHeader]) {
        return GLSteamArtHeader;
    }
    return nil;
}

- (GLSteamGame*)gameWithRunning:(BOOL)running {
    return [[GLSteamGame alloc] initWithAppId:_appId name:_name lastPlayed:_lastPlayed
                                  needsUpdate:_needsUpdate running:running artKinds:_artKinds];
}

- (NSDictionary<NSString*, id>*)plist {
    return @{
        @"id": @(_appId),
        @"name": _name,
        @"last_played": @(_lastPlayed),
        @"update": @(_needsUpdate),
        @"art": _artKinds,
    };
}

+ (instancetype)gameFromPlist:(id)plist {
    if (![plist isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSDictionary* d = plist;
    id appId = d[@"id"], name = d[@"name"], lastPlayed = d[@"last_played"], update = d[@"update"], art = d[@"art"];
    if (![appId isKindOfClass:[NSNumber class]] || ![name isKindOfClass:[NSString class]] ||
        [appId longLongValue] <= 0 || [name length] == 0) {
        return nil;
    }
    NSMutableArray* kinds = [NSMutableArray array];
    if ([art isKindOfClass:[NSArray class]]) {
        for (id kind in art) {
            if ([kind isKindOfClass:[NSString class]]) {
                [kinds addObject:kind];
            }
        }
    }
    return [[GLSteamGame alloc] initWithAppId:[appId integerValue]
                                         name:name
                                   lastPlayed:[lastPlayed isKindOfClass:[NSNumber class]] ? [lastPlayed longLongValue] : 0
                                  needsUpdate:[update isKindOfClass:[NSNumber class]] && [update boolValue]
                                      running:NO
                                     artKinds:kinds];
}

- (NSString*)description {
    return [NSString stringWithFormat:@"<GLSteamGame %ld %@%@>", (long)_appId, _name, _running ? @" running" : @""];
}

@end

#pragma mark - GLSteamLibrary

static NSString* GLChildText(xmlNodePtr parent, const char* name) {
    for (xmlNodePtr node = parent->children; node != NULL; node = node->next) {
        if (node->type == XML_ELEMENT_NODE && xmlStrcmp(node->name, (const xmlChar*)name) == 0) {
            xmlChar* text = xmlNodeGetContent(node);
            NSString* value = text != NULL ? [NSString stringWithUTF8String:(const char*)text] : nil;
            xmlFree(text);
            return [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
        }
    }
    return nil;
}

@implementation GLSteamLibrary

+ (NSArray<GLSteamGame*>*)gamesFromXML:(NSData*)xml {
    if (xml.length == 0) {
        return nil;
    }
    xmlDocPtr doc = xmlReadMemory(xml.bytes, (int)xml.length, NULL, NULL, XML_PARSE_NONET | XML_PARSE_NOERROR | XML_PARSE_NOWARNING);
    if (doc == NULL) {
        return nil;
    }
    xmlNodePtr root = xmlDocGetRootElement(doc);
    NSInteger statusCode = 0;
    if (root != NULL && xmlStrcmp(root->name, (const xmlChar*)"root") == 0) {
        xmlChar* code = xmlGetProp(root, (const xmlChar*)"status_code");
        if (code != NULL) {
            statusCode = atol((const char*)code);
            xmlFree(code);
        }
    }
    if (statusCode != 200) {
        xmlFreeDoc(doc);
        return nil;
    }

    NSMutableArray<GLSteamGame*>* games = [NSMutableArray array];
    for (xmlNodePtr node = root->children; node != NULL; node = node->next) {
        if (node->type != XML_ELEMENT_NODE || xmlStrcmp(node->name, (const xmlChar*)"app") != 0) {
            continue;
        }
        long long appId = [GLChildText(node, "id") longLongValue];
        NSString* name = GLChildText(node, "name");
        if (appId <= 0 || appId > GLMaxSteamAppId || name.length == 0) {
            continue;
        }
        NSMutableArray* kinds = [NSMutableArray array];
        for (NSString* kind in [GLChildText(node, "art") ?: @"" componentsSeparatedByString:@","]) {
            NSString* trimmed = [kind stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (trimmed.length > 0) {
                [kinds addObject:trimmed];
            }
        }
        [games addObject:[[GLSteamGame alloc] initWithAppId:(NSInteger)appId
                                                       name:name
                                                 lastPlayed:[GLChildText(node, "last_played") longLongValue]
                                                needsUpdate:[GLChildText(node, "state") isEqualToString:@"update"]
                                                    running:[GLChildText(node, "running") integerValue] != 0
                                                   artKinds:kinds]];
    }
    xmlFreeDoc(doc);
    return games;
}

+ (NSArray<GLSteamGame*>*)orderedGames:(NSArray<GLSteamGame*>*)games runningAppId:(NSInteger)runningAppId {
    return [games sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(GLSteamGame* a, GLSteamGame* b) {
        BOOL aRunning = runningAppId != 0 ? a.appId == runningAppId : a.running;
        BOOL bRunning = runningAppId != 0 ? b.appId == runningAppId : b.running;
        if (aRunning != bRunning) {
            return aRunning ? NSOrderedAscending : NSOrderedDescending;
        }
        if (a.lastPlayed != b.lastPlayed) {
            return a.lastPlayed > b.lastPlayed ? NSOrderedAscending : NSOrderedDescending;
        }
        return [a.name localizedStandardCompare:b.name];
    }];
}

@end

#pragma mark - GLSteamLaunchAnswer

@implementation GLSteamLaunchAnswer

+ (instancetype)answerFromHostAnswer:(GLHostAnswer*)answer {
    GLSteamLaunchAnswer* launch = [[GLSteamLaunchAnswer alloc] init];
    launch->_statusCode = answer.statusCode;
    launch->_result = answer.isOk ? (answer.fields[@"result"] ?: @"") : @"";
    launch->_appId = [answer.fields[@"steam_app_id"] integerValue];
    launch->_gameName = answer.fields[@"game_name"] ?: @"";
    return launch;
}

- (BOOL)anotherGameRunning {
    return _statusCode == 409 && (_appId != 0 || _gameName.length > 0);
}

@end
