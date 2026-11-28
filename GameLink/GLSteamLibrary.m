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
NSString* const GLSteamArtHero = @"hero";
NSString* const GLSteamArtLogo = @"logo";

static const long long GLMaxSteamAppId = 4294967295LL;

#pragma mark - GLSteamLogoPosition

// Space kept between the logo box and the hero's edges.
static const CGFloat kLogoInsetX = 0.03, kLogoInsetY = 0.06;

@implementation GLSteamLogoPosition

+ (instancetype)positionWithPinned:(NSString*)pinned widthPct:(double)widthPct heightPct:(double)heightPct {
    static NSSet* anchors;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        anchors = [NSSet setWithObjects:@"BottomLeft", @"UpperLeft", @"CenterCenter", @"UpperCenter", @"BottomCenter", nil];
    });
    if (![anchors containsObject:pinned] || !(widthPct > 0 && widthPct <= 100) || !(heightPct > 0 && heightPct <= 100)) {
        return nil;
    }
    GLSteamLogoPosition* position = [[GLSteamLogoPosition alloc] init];
    position->_pinned = [pinned copy];
    position->_widthPct = widthPct;
    position->_heightPct = heightPct;
    return position;
}

- (id)copyWithZone:(NSZone*)zone {
    return self; // immutable
}

static CGRect GLFitLogo(CGSize logo, CGRect box, CGFloat alignX, CGFloat alignY) {
    if (logo.width <= 0 || logo.height <= 0 || box.size.width <= 0 || box.size.height <= 0) {
        return CGRectZero;
    }
    CGFloat scale = MIN(box.size.width / logo.width, box.size.height / logo.height);
    CGSize drawn = CGSizeMake(logo.width * scale, logo.height * scale);
    return CGRectMake(box.origin.x + (box.size.width - drawn.width) * alignX,
                      box.origin.y + (box.size.height - drawn.height) * alignY, drawn.width, drawn.height);
}

- (CGRect)rectForLogoSize:(CGSize)logoSize inHero:(CGRect)hero {
    CGRect inner = CGRectInset(hero, hero.size.width * kLogoInsetX, hero.size.height * kLogoInsetY);
    CGFloat width = MIN(inner.size.width, hero.size.width * _widthPct / 100);
    CGFloat height = MIN(inner.size.height, hero.size.height * _heightPct / 100);
    // 0 = left/top, 0.5 = centre, 1 = right/bottom.
    CGFloat alignX = [_pinned hasSuffix:@"Left"] ? 0 : 0.5;
    CGFloat alignY = [_pinned hasPrefix:@"Upper"] ? 0 : ([_pinned hasPrefix:@"Bottom"] ? 1 : 0.5);
    CGRect box = CGRectMake(inner.origin.x + (inner.size.width - width) * alignX,
                            inner.origin.y + (inner.size.height - height) * alignY, width, height);
    return GLFitLogo(logoSize, box, alignX, alignY);
}

+ (CGRect)defaultRectForLogoSize:(CGSize)logoSize inHero:(CGRect)hero {
    CGRect box = CGRectMake(hero.origin.x + hero.size.width * 0.04, hero.origin.y + hero.size.height * 0.2,
                            hero.size.width * 0.40, hero.size.height * 0.6);
    return GLFitLogo(logoSize, box, 0, 0.5);
}

- (BOOL)isEqual:(id)other {
    if (![other isKindOfClass:[GLSteamLogoPosition class]]) {
        return NO;
    }
    GLSteamLogoPosition* o = other;
    return [_pinned isEqualToString:o.pinned] && _widthPct == o.widthPct && _heightPct == o.heightPct;
}

- (NSUInteger)hash {
    return _pinned.hash ^ (NSUInteger)(_widthPct * 1000) ^ ((NSUInteger)(_heightPct * 1000) << 16);
}

- (NSString*)description {
    return [NSString stringWithFormat:@"%@ %.1fx%.1f", _pinned, _widthPct, _heightPct];
}

@end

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
    GLSteamGame* copy = [[GLSteamGame alloc] initWithAppId:_appId name:_name lastPlayed:_lastPlayed
                                               needsUpdate:_needsUpdate running:running artKinds:_artKinds];
    copy.logoPosition = _logoPosition;
    return copy;
}

- (NSDictionary<NSString*, id>*)plist {
    NSMutableDictionary* plist = [@{
        @"id": @(_appId),
        @"name": _name,
        @"last_played": @(_lastPlayed),
        @"update": @(_needsUpdate),
        @"art": _artKinds,
    } mutableCopy];
    if (_logoPosition != nil) {
        plist[@"logo"] = @{ @"pinned": _logoPosition.pinned, @"w": @(_logoPosition.widthPct), @"h": @(_logoPosition.heightPct) };
    }
    return plist;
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
    GLSteamGame* game = [[GLSteamGame alloc] initWithAppId:[appId integerValue]
                                                      name:name
                                                lastPlayed:[lastPlayed isKindOfClass:[NSNumber class]] ? [lastPlayed longLongValue] : 0
                                               needsUpdate:[update isKindOfClass:[NSNumber class]] && [update boolValue]
                                                   running:NO
                                                  artKinds:kinds];
    id logo = d[@"logo"];
    if ([logo isKindOfClass:[NSDictionary class]]) {
        id pinned = logo[@"pinned"], w = logo[@"w"], h = logo[@"h"];
        if ([pinned isKindOfClass:[NSString class]] && [w isKindOfClass:[NSNumber class]] && [h isKindOfClass:[NSNumber class]]) {
            game.logoPosition = [GLSteamLogoPosition positionWithPinned:pinned widthPct:[w doubleValue] heightPct:[h doubleValue]];
        }
    }
    return game;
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
        GLSteamGame* game = [[GLSteamGame alloc] initWithAppId:(NSInteger)appId
                                                       name:name
                                                 lastPlayed:[GLChildText(node, "last_played") longLongValue]
                                                needsUpdate:[GLChildText(node, "state") isEqualToString:@"update"]
                                                    running:[GLChildText(node, "running") integerValue] != 0
                                                   artKinds:kinds];
        NSString* widthPct = GLChildText(node, "logo_width_pct"), *heightPct = GLChildText(node, "logo_height_pct");
        game.logoPosition = [GLSteamLogoPosition positionWithPinned:GLChildText(node, "logo_pinned")
                                                           widthPct:widthPct.length > 0 ? widthPct.doubleValue : 0
                                                          heightPct:heightPct.length > 0 ? heightPct.doubleValue : 0];
        [games addObject:game];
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
