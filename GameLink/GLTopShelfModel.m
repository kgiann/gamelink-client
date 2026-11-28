//
//  GLTopShelfModel.m
//  GameLink
//

#import "GLTopShelfModel.h"
#import "GLSteamLibrary.h"
#import "GLHostActions.h"

#import <Security/Security.h>

NSString* const GLAppGroupIdentifier = @"group.com.kgiann.GameLink";

const NSUInteger GLTopShelfCarouselCount = 8;

NSString* const GLTopShelfMissingSetup = @"setup";
NSString* const GLTopShelfMissingSteam = @"steam";
NSString* const GLTopShelfMissingPermission = @"steam_library";

static NSString* const kScheme = @"gamelink";
static const long long kMaxAppId = 4294967295LL;

#pragma mark - GLTopShelfLink

@implementation GLTopShelfLink

+ (NSURL*)urlForGame:(NSInteger)appId {
    return [self urlWithHost:@"game" appId:appId];
}

+ (NSURL*)urlForDetails:(NSInteger)appId {
    return [self urlWithHost:@"details" appId:appId];
}

+ (NSURL*)urlWithHost:(NSString*)host appId:(NSInteger)appId {
    NSURLComponents* c = [[NSURLComponents alloc] init];
    c.scheme = kScheme;
    c.host = host;
    c.queryItems = @[ [NSURLQueryItem queryItemWithName:@"appid" value:[NSString stringWithFormat:@"%ld", (long)appId]] ];
    return c.URL;
}

+ (NSURL*)urlForOpenWithMissing:(NSString*)missing {
    NSURLComponents* c = [[NSURLComponents alloc] init];
    c.scheme = kScheme;
    c.host = @"open";
    if (missing.length > 0) {
        c.queryItems = @[ [NSURLQueryItem queryItemWithName:@"missing" value:missing] ];
    }
    return c.URL;
}

+ (instancetype)linkFromURL:(NSURL*)url {
    NSURLComponents* c = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    if (c == nil || [c.scheme caseInsensitiveCompare:kScheme] != NSOrderedSame) {
        return nil;
    }
    NSMutableDictionary<NSString*, NSString*>* query = [NSMutableDictionary dictionary];
    for (NSURLQueryItem* item in c.queryItems) {
        if (item.value != nil && query[item.name] == nil) {
            query[item.name] = item.value;
        }
    }

    GLTopShelfLink* link = [[GLTopShelfLink alloc] init];
    NSString* host = c.host.lowercaseString;
    if ([host isEqualToString:@"game"] || [host isEqualToString:@"details"]) {
        NSString* appId = query[@"appid"];
        NSCharacterSet* nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
        if (appId.length == 0 || appId.length > 10 || [appId rangeOfCharacterFromSet:nonDigits].location != NSNotFound) {
            return nil;
        }
        long long value = appId.longLongValue;
        if (value <= 0 || value > kMaxAppId) {
            return nil;
        }
        link->_kind = [host isEqualToString:@"game"] ? GLTopShelfLinkGame : GLTopShelfLinkDetails;
        link->_appId = (NSInteger)value;
        return link;
    }
    if ([host isEqualToString:@"open"]) {
        link->_kind = GLTopShelfLinkOpen;
        NSString* missing = query[@"missing"];
        link->_missing = missing.length > 0 ? [missing copy] : nil;
        return link;
    }
    return nil;
}

+ (NSString*)explanationForMissing:(NSString*)missing {
    if ([missing isEqualToString:GLTopShelfMissingSetup]) {
        return @"GameLink has not connected yet. Once it has, Top Shelf shows your Steam games.";
    }
    if ([missing isEqualToString:GLTopShelfMissingSteam]) {
        return @"The host does not offer the Steam library, so Top Shelf cannot show your games. "
               @"Update the GameLink host so it offers the \"steam\" feature.";
    }
    if ([missing isEqualToString:GLTopShelfMissingPermission]) {
        return @"This device may not read the Steam library, so Top Shelf cannot show your games. "
               @"Give it steam_library (and steam_launch to start games) in gamelink_permissions.json on the host.";
    }
    return nil;
}

@end

#pragma mark - GLTopShelfSnapshot

@implementation GLTopShelfSnapshot

- (instancetype)initWithGames:(NSArray<GLSteamGame*>*)games runningAppId:(NSInteger)runningAppId
                         live:(BOOL)live missing:(NSString*)missing {
    self = [super init];
    if (self) {
        _games = [games copy];
        _runningAppId = runningAppId;
        _live = live;
        _missing = [missing copy];
    }
    return self;
}

+ (instancetype)liveWithCapabilities:(GLHostCapabilities*)caps status:(GLHostStatus*)status games:(NSArray<GLSteamGame*>*)games {
    if (!caps.steamEnabled) {
        return [self openWithMissing:GLTopShelfMissingSteam];
    }
    if (![caps allowsSteamLibrary]) {
        return [self openWithMissing:GLTopShelfMissingPermission];
    }
    NSInteger running = status.steamAppId;
    if (status == nil) {
        for (GLSteamGame* game in games) {
            if (game.running) {
                running = game.appId;
                break;
            }
        }
    }
    // Only a game that is in the library counts: status may name a game Steam
    // reports that is not installed (or not a Steam game at all).
    BOOL inLibrary = NO;
    NSMutableArray* marked = [NSMutableArray arrayWithCapacity:games.count];
    for (GLSteamGame* game in games) {
        BOOL isRunning = running != 0 && game.appId == running;
        inLibrary = inLibrary || isRunning;
        [marked addObject:[game gameWithRunning:isRunning]];
    }
    if (!inLibrary) {
        running = 0;
    }
    return [[self alloc] initWithGames:[GLSteamLibrary orderedGames:marked runningAppId:running]
                          runningAppId:running live:YES missing:nil];
}

+ (instancetype)cachedWithGames:(NSArray<GLSteamGame*>*)games runningAppId:(NSInteger)runningAppId {
    BOOL inLibrary = NO;
    NSMutableArray* marked = [NSMutableArray arrayWithCapacity:games.count];
    for (GLSteamGame* game in games) {
        BOOL isRunning = runningAppId != 0 && game.appId == runningAppId;
        inLibrary = inLibrary || isRunning;
        [marked addObject:[game gameWithRunning:isRunning]];
    }
    NSInteger running = inLibrary ? runningAppId : 0;
    return [[self alloc] initWithGames:[GLSteamLibrary orderedGames:marked runningAppId:running]
                          runningAppId:running live:NO missing:nil];
}

+ (instancetype)openWithMissing:(NSString*)missing {
    return [[self alloc] initWithGames:@[] runningAppId:0 live:NO missing:missing];
}

- (GLSteamGame*)runningGame {
    if (_runningAppId == 0) {
        return nil;
    }
    for (GLSteamGame* game in _games) {
        if (game.appId == _runningAppId) {
            return game;
        }
    }
    return nil;
}

@end

#pragma mark - GLSharedContainer

static NSString* const kHostAddressKey = @"TopShelf.HostAddress";
static NSString* const kHttpsPortKey = @"TopShelf.HttpsPort";
static NSString* const kServerCertKey = @"TopShelf.ServerCert";
static NSString* const kLibraryKey = @"TopShelf.Library";
static NSString* const kLibraryDateKey = @"TopShelf.LibraryDate";
static NSString* const kRunningKey = @"TopShelf.RunningAppId";
static NSString* const kMissingKey = @"TopShelf.Missing";
static NSString* const kStyleKey = @"TopShelf.Style";

static NSString* const kIdentityService = @"com.kgiann.GameLink.client-identity";
static NSString* const kIdentityAccount = @"client.p12";

@implementation GLSharedContainer {
    NSUserDefaults* _defaults;
    NSURL* _cacheDirectory;
    NSString* _accessGroup;
}

+ (instancetype)sharedContainer {
    static GLSharedContainer* shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL* container = [[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:GLAppGroupIdentifier];
        NSUserDefaults* defaults = [[NSUserDefaults alloc] initWithSuiteName:GLAppGroupIdentifier];
        if (container == nil || defaults == nil) {
            return;
        }
        NSURL* caches = [[container URLByAppendingPathComponent:@"Library/Caches" isDirectory:YES]
                         URLByAppendingPathComponent:@"TopShelf" isDirectory:YES];
        shared = [[GLSharedContainer alloc] initWithDefaults:defaults cacheDirectory:caches keychainAccessGroup:GLAppGroupIdentifier];
    });
    return shared;
}

- (instancetype)initWithDefaults:(NSUserDefaults*)defaults cacheDirectory:(NSURL*)cacheDirectory keychainAccessGroup:(NSString*)accessGroup {
    self = [super init];
    if (self) {
        _defaults = defaults;
        _cacheDirectory = cacheDirectory;
        _accessGroup = [accessGroup copy];
    }
    return self;
}

#pragma mark Host

- (NSString*)hostAddress {
    return [_defaults stringForKey:kHostAddressKey];
}

- (unsigned short)httpsPort {
    NSInteger port = [_defaults integerForKey:kHttpsPortKey];
    return (port > 0 && port <= 65535) ? (unsigned short)port : 0;
}

- (NSData*)serverCert {
    return [_defaults dataForKey:kServerCertKey];
}

- (void)saveHostAddress:(NSString*)address httpsPort:(unsigned short)httpsPort serverCert:(NSData*)serverCert {
    if (![self.hostAddress isEqualToString:address]) {
        // Another PC: its library and artwork are not ours.
        [self saveLibrary:@[] runningAppId:0 date:[NSDate distantPast]];
        [self saveLastMissing:nil];
        [[NSFileManager defaultManager] removeItemAtURL:_cacheDirectory error:nil];
    }
    [_defaults setObject:address forKey:kHostAddressKey];
    [_defaults setInteger:httpsPort forKey:kHttpsPortKey];
    [_defaults setObject:serverCert forKey:kServerCertKey];
}

- (BOOL)hasHost {
    return self.hostAddress.length > 0 && self.httpsPort != 0 && self.serverCert.length > 0;
}

#pragma mark Identity

- (NSMutableDictionary*)identityQuery {
    return [@{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kIdentityService,
        (__bridge id)kSecAttrAccount: kIdentityAccount,
        (__bridge id)kSecAttrAccessGroup: _accessGroup,
        (__bridge id)kSecUseDataProtectionKeychain: @YES,
    } mutableCopy];
}

- (NSData*)clientIdentityP12 {
    if (_accessGroup == nil) {
        return nil;
    }
    NSMutableDictionary* query = [self identityQuery];
    query[(__bridge id)kSecReturnData] = @YES;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef result = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &result) != errSecSuccess) {
        return nil;
    }
    return (__bridge_transfer NSData*)result;
}

- (BOOL)saveClientIdentityP12:(NSData*)p12 {
    if (_accessGroup == nil || p12.length == 0) {
        return NO;
    }
    if ([self.clientIdentityP12 isEqualToData:p12]) {
        return YES;
    }
    NSMutableDictionary* query = [self identityQuery];
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query,
                                    (__bridge CFDictionaryRef)@{ (__bridge id)kSecValueData: p12 });
    if (status == errSecItemNotFound) {
        query[(__bridge id)kSecValueData] = p12;
        // The extension runs whenever the home screen wants it, never before
        // the first unlock after boot; the item stays on this device.
        query[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
        status = SecItemAdd((__bridge CFDictionaryRef)query, NULL);
    }
    return status == errSecSuccess;
}

#pragma mark Library

- (NSArray<GLSteamGame*>*)cachedLibrary {
    NSMutableArray* games = [NSMutableArray array];
    id stored = [_defaults objectForKey:kLibraryKey];
    if ([stored isKindOfClass:[NSArray class]]) {
        for (id item in stored) {
            GLSteamGame* game = [GLSteamGame gameFromPlist:item];
            if (game != nil) {
                [games addObject:game];
            }
        }
    }
    return games;
}

- (NSDate*)cachedLibraryDate {
    id date = [_defaults objectForKey:kLibraryDateKey];
    return [date isKindOfClass:[NSDate class]] ? date : nil;
}

- (NSInteger)cachedRunningAppId {
    return [_defaults integerForKey:kRunningKey];
}

- (void)saveLibrary:(NSArray<GLSteamGame*>*)games runningAppId:(NSInteger)runningAppId date:(NSDate*)date {
    [_defaults setInteger:runningAppId forKey:kRunningKey];
    NSMutableArray* plist = [NSMutableArray arrayWithCapacity:games.count];
    for (GLSteamGame* game in games) {
        [plist addObject:game.plist];
    }
    [_defaults setObject:plist forKey:kLibraryKey];
    [_defaults setObject:date forKey:kLibraryDateKey];
}

- (GLTopShelfStyle)topShelfStyle {
    return [_defaults integerForKey:kStyleKey] == GLTopShelfStylePosters ? GLTopShelfStylePosters : GLTopShelfStyleCarousel;
}

- (void)setTopShelfStyle:(GLTopShelfStyle)style {
    [_defaults setInteger:style forKey:kStyleKey];
}

- (NSString*)lastMissing {
    return [_defaults stringForKey:kMissingKey];
}

- (void)saveLastMissing:(NSString*)missing {
    if (missing.length > 0) {
        [_defaults setObject:missing forKey:kMissingKey];
    } else {
        [_defaults removeObjectForKey:kMissingKey];
    }
}

#pragma mark Artwork

- (NSURL*)artDirectory {
    return [_cacheDirectory URLByAppendingPathComponent:@"art" isDirectory:YES];
}

- (NSURL*)artURLForAppId:(NSInteger)appId kind:(NSString*)kind extension:(NSString*)extension {
    NSString* safeKind = [[kind componentsSeparatedByCharactersInSet:[[NSCharacterSet alphanumericCharacterSet] invertedSet]]
                          componentsJoinedByString:@""];
    return [[self artDirectory] URLByAppendingPathComponent:
            [NSString stringWithFormat:@"%ld-%@.%@", (long)appId, safeKind, extension]];
}

// The host serves JPEG or PNG; the file keeps the matching extension.
- (NSURL*)artURLForAppId:(NSInteger)appId kind:(NSString*)kind {
    NSURL* png = [self artURLForAppId:appId kind:kind extension:@"png"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:png.path]) {
        return png;
    }
    return [self artURLForAppId:appId kind:kind extension:@"jpg"];
}

- (BOOL)hasArtForAppId:(NSInteger)appId kind:(NSString*)kind {
    return [[NSFileManager defaultManager] fileExistsAtPath:[self artURLForAppId:appId kind:kind].path];
}

- (BOOL)saveArt:(NSData*)data appId:(NSInteger)appId kind:(NSString*)kind {
    static const uint8_t pngMagic[] = { 0x89, 'P', 'N', 'G' };
    static const uint8_t jpegMagic[] = { 0xFF, 0xD8, 0xFF };
    BOOL isPng = data.length > sizeof(pngMagic) && memcmp(data.bytes, pngMagic, sizeof(pngMagic)) == 0;
    BOOL isJpeg = data.length > sizeof(jpegMagic) && memcmp(data.bytes, jpegMagic, sizeof(jpegMagic)) == 0;
    if (!isPng && !isJpeg) {
        return NO;
    }
    NSFileManager* fm = [NSFileManager defaultManager];
    [fm createDirectoryAtURL:[self artDirectory] withIntermediateDirectories:YES attributes:nil error:nil];
    [fm removeItemAtURL:[self artURLForAppId:appId kind:kind extension:isPng ? @"jpg" : @"png"] error:nil];
    return [data writeToURL:[self artURLForAppId:appId kind:kind extension:isPng ? @"png" : @"jpg"] atomically:YES];
}

- (void)pruneArtKeepingAppIds:(NSSet<NSNumber*>*)appIds {
    NSFileManager* fm = [NSFileManager defaultManager];
    for (NSURL* file in [fm contentsOfDirectoryAtURL:[self artDirectory] includingPropertiesForKeys:nil options:0 error:nil] ?: @[]) {
        NSInteger appId = [[file.lastPathComponent componentsSeparatedByString:@"-"].firstObject integerValue];
        if (![appIds containsObject:@(appId)]) {
            [fm removeItemAtURL:file error:nil];
        }
    }
}

- (NSURL*)placeholderURLForKey:(NSString*)key {
    NSURL* dir = [_cacheDirectory URLByAppendingPathComponent:@"placeholders" isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString* safe = [[key componentsSeparatedByCharactersInSet:[[NSCharacterSet alphanumericCharacterSet] invertedSet]]
                      componentsJoinedByString:@"_"];
    if (safe.length > 80) {
        safe = [NSString stringWithFormat:@"%@-%lx", [safe substringToIndex:60], (unsigned long)key.hash];
    }
    return [dir URLByAppendingPathComponent:[safe stringByAppendingPathExtension:@"png"]];
}

@end
