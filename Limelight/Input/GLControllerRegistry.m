//
//  GLControllerRegistry.m
//  GameLink
//

#import "GLControllerRegistry.h"

NSString* const GLControllerMappingsDefaultsKey = @"GLControllerMappings";
NSString* const GLControllerTypesDefaultsKey = @"GLControllerTypes";
NSNotificationName const GLControllerRegistryDidChangeNotification = @"GLControllerRegistryDidChange";

static NSString* const kRecordsDefaultsKey = @"GLControllerRecords";
static const NSUInteger kMaxNameLength = 40;

@implementation GLControllerTraits

- (instancetype)initWithVendor:(NSString*)vendor category:(NSString*)category profile:(NSString*)profile
                   fingerprint:(NSString*)fingerprint deviceID:(NSString*)deviceID {
    self = [super init];
    if (self) {
        _vendorName = [vendor copy] ?: @"";
        _productCategory = [category copy] ?: @"";
        _profile = [profile copy] ?: @"";
        _fingerprint = [fingerprint copy] ?: @"";
        _deviceID = [deviceID copy] ?: @"";
    }
    return self;
}

- (NSString*)signature {
    return [NSString stringWithFormat:@"%@|%@|%@|%@", _vendorName, _productCategory, _profile, _fingerprint];
}

- (NSString*)modelKey {
    // Matches ControllerButtonRemap's old keyForGamepad: (vendor name or "Controller").
    return [NSString stringWithFormat:@"%@|%@", _vendorName.length > 0 ? _vendorName : @"Controller", _productCategory];
}

@end

@interface GLControllerRecord ()
@property (nonatomic, readwrite, copy) NSString* identifier;
@property (nonatomic, readwrite, copy) NSString* customName;
@property (nonatomic, readwrite, copy) NSString* defaultName;
@property (nonatomic, readwrite, copy) NSString* vendorName;
@property (nonatomic, readwrite, copy) NSString* productCategory;
@property (nonatomic, readwrite, copy) NSString* signature;
@property (nonatomic, readwrite, copy) NSString* deviceID;
@property (nonatomic, readwrite, nullable) NSDate* lastSeen;
@end

@implementation GLControllerRecord

- (NSString*)name {
    return _customName.length > 0 ? _customName : _defaultName;
}

- (BOOL)hasCustomName {
    return _customName.length > 0;
}

+ (nullable instancetype)recordFromDictionary:(NSDictionary*)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSString* (^string)(NSString*) = ^NSString*(NSString* key) {
        id value = dict[key];
        return [value isKindOfClass:[NSString class]] ? value : @"";
    };
    GLControllerRecord* record = [[GLControllerRecord alloc] init];
    record.identifier = string(@"id");
    if (record.identifier.length == 0) {
        return nil;
    }
    record.customName = string(@"name");
    record.defaultName = string(@"defaultName");
    record.vendorName = string(@"vendor");
    record.productCategory = string(@"category");
    record.signature = string(@"signature");
    record.deviceID = string(@"deviceID");
    id seen = dict[@"lastSeen"];
    record.lastSeen = [seen isKindOfClass:[NSDate class]] ? seen : nil;
    if (record.defaultName.length == 0) {
        record.defaultName = record.vendorName.length > 0 ? record.vendorName : @"Controller";
    }
    return record;
}

- (NSDictionary*)dictionary {
    NSMutableDictionary* dict = [@{
        @"id": _identifier,
        @"name": _customName ?: @"",
        @"defaultName": _defaultName ?: @"",
        @"vendor": _vendorName ?: @"",
        @"category": _productCategory ?: @"",
        @"signature": _signature ?: @"",
        @"deviceID": _deviceID ?: @"",
    } mutableCopy];
    if (_lastSeen != nil) {
        dict[@"lastSeen"] = _lastSeen;
    }
    return dict;
}

@end

@interface GLControllerMatch ()
@property (nonatomic, readwrite) GLControllerRecord* record;
@property (nonatomic, readwrite) GLControllerMatchKind kind;
@end

@implementation GLControllerMatch
@end

@implementation GLControllerRegistry {
    NSUserDefaults* _defaults;
    NSMutableArray<GLControllerRecord*>* _records;
}

+ (instancetype)sharedRegistry {
    static GLControllerRegistry* shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[GLControllerRegistry alloc] initWithDefaults:[NSUserDefaults standardUserDefaults]];
    });
    return shared;
}

- (instancetype)initWithDefaults:(NSUserDefaults*)defaults {
    self = [super init];
    if (self) {
        _defaults = defaults;
        _records = [NSMutableArray array];
        for (id dict in [defaults arrayForKey:kRecordsDefaultsKey] ?: @[]) {
            GLControllerRecord* record = [GLControllerRecord recordFromDictionary:dict];
            if (record != nil && [self recordWithIdentifier:record.identifier] == nil) {
                [_records addObject:record];
            }
        }
    }
    return self;
}

- (NSArray<GLControllerRecord*>*)records {
    @synchronized (self) {
        return [_records copy];
    }
}

- (GLControllerRecord*)recordWithIdentifier:(NSString*)identifier {
    @synchronized (self) {
        for (GLControllerRecord* record in _records) {
            if ([record.identifier isEqualToString:identifier]) {
                return record;
            }
        }
        return nil;
    }
}

- (void)save {
    NSMutableArray* array = [NSMutableArray arrayWithCapacity:_records.count];
    for (GLControllerRecord* record in _records) {
        [array addObject:[record dictionary]];
    }
    [_defaults setObject:array forKey:kRecordsDefaultsKey];
}

- (void)changed {
    [[NSNotificationCenter defaultCenter] postNotificationName:GLControllerRegistryDidChangeNotification object:self];
}

#pragma mark - Matching

- (NSString*)defaultNameForVendor:(NSString*)vendor {
    NSString* base = vendor.length > 0 ? vendor : @"Controller";
    NSMutableSet<NSString*>* used = [NSMutableSet set];
    for (GLControllerRecord* record in _records) {
        [used addObject:record.defaultName];
    }
    if (![used containsObject:base]) {
        return base;
    }
    for (NSUInteger n = 2; ; n++) {
        NSString* candidate = [NSString stringWithFormat:@"%@ %lu", base, (unsigned long)n];
        if (![used containsObject:candidate]) {
            return candidate;
        }
    }
}

// New records start with the settings the model had before records existed.
- (void)copyModelSettings:(NSString*)modelKey toRecord:(NSString*)identifier {
    for (NSString* key in @[ GLControllerMappingsDefaultsKey, GLControllerTypesDefaultsKey ]) {
        NSDictionary* all = [_defaults dictionaryForKey:key];
        id value = all[modelKey];
        if (value != nil && all[identifier] == nil) {
            NSMutableDictionary* updated = [all mutableCopy];
            updated[identifier] = value;
            [_defaults setObject:updated forKey:key];
        }
    }
}

- (GLControllerMatch*)matchTraits:(GLControllerTraits*)traits excluding:(NSSet<NSString*>*)taken {
    GLControllerMatch* match = [[GLControllerMatch alloc] init];
    @synchronized (self) {
        NSString* signature = traits.signature;
        GLControllerRecord* found = nil;

        // 1. The same device id: certain.
        if (traits.deviceID.length > 0) {
            for (GLControllerRecord* record in _records) {
                if (![taken containsObject:record.identifier] && [record.deviceID isEqualToString:traits.deviceID]) {
                    found = record;
                    match.kind = GLControllerMatchDevice;
                    break;
                }
            }
        }

        // 2. The same model, first free one in player order. With a device id,
        // only records that have none yet (a record with another id is another
        // controller of this model).
        if (found == nil) {
            NSMutableArray<GLControllerRecord*>* candidates = [NSMutableArray array];
            NSUInteger sameModel = 0;
            for (GLControllerRecord* record in _records) {
                if (![record.signature isEqualToString:signature]) {
                    continue;
                }
                if (traits.deviceID.length > 0 && record.deviceID.length > 0) {
                    continue;
                }
                sameModel++;
                if (![taken containsObject:record.identifier]) {
                    [candidates addObject:record];
                }
            }
            if (candidates.count > 0) {
                found = candidates.firstObject;
                match.kind = sameModel == 1 ? GLControllerMatchModel : GLControllerMatchGuess;
            }
        }

        // 3. A new controller.
        if (found == nil) {
            found = [[GLControllerRecord alloc] init];
            found.identifier = [NSUUID UUID].UUIDString;
            found.customName = @"";
            found.defaultName = [self defaultNameForVendor:traits.vendorName];
            found.vendorName = traits.vendorName;
            found.productCategory = traits.productCategory;
            found.signature = signature;
            found.deviceID = @"";
            [_records addObject:found];
            [self copyModelSettings:traits.modelKey toRecord:found.identifier];
            match.kind = GLControllerMatchNew;
        }

        if (traits.deviceID.length > 0 && found.deviceID.length == 0) {
            found.deviceID = traits.deviceID;
        }
        found.lastSeen = [NSDate date];
        [self save];
        match.record = found;
    }
    if (match.kind == GLControllerMatchNew) {
        [self changed];
    }
    return match;
}

- (NSArray<GLControllerRecord*>*)recordsLike:(GLControllerRecord*)record {
    NSMutableArray* result = [NSMutableArray array];
    for (GLControllerRecord* other in self.records) {
        if (![other.identifier isEqualToString:record.identifier] && [other.signature isEqualToString:record.signature]) {
            [result addObject:other];
        }
    }
    return result;
}

#pragma mark - Editing

- (void)renameRecord:(NSString*)identifier to:(NSString*)name {
    NSString* trimmed = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
    if (trimmed.length > kMaxNameLength) {
        trimmed = [trimmed substringToIndex:[trimmed rangeOfComposedCharacterSequenceAtIndex:kMaxNameLength].location];
    }
    @synchronized (self) {
        GLControllerRecord* record = [self recordWithIdentifier:identifier];
        if (record == nil) {
            return;
        }
        record.customName = trimmed;
        [self save];
    }
    [self changed];
}

- (void)moveRecord:(NSString*)identifier toIndex:(NSUInteger)index {
    @synchronized (self) {
        GLControllerRecord* record = [self recordWithIdentifier:identifier];
        if (record == nil) {
            return;
        }
        [_records removeObject:record];
        [_records insertObject:record atIndex:MIN(index, _records.count)];
        [self save];
    }
    [self changed];
}

- (void)forgetRecord:(NSString*)identifier {
    @synchronized (self) {
        GLControllerRecord* record = [self recordWithIdentifier:identifier];
        if (record == nil) {
            return;
        }
        [_records removeObject:record];
        [self save];
        for (NSString* key in @[ GLControllerMappingsDefaultsKey, GLControllerTypesDefaultsKey ]) {
            NSMutableDictionary* all = [[_defaults dictionaryForKey:key] mutableCopy];
            if (all[identifier] != nil) {
                [all removeObjectForKey:identifier];
                [_defaults setObject:all forKey:key];
            }
        }
    }
    [self changed];
}

- (void)reassignDeviceID:(NSString*)deviceID fromRecord:(NSString*)from toRecord:(NSString*)to {
    if (deviceID.length == 0) {
        return;
    }
    @synchronized (self) {
        GLControllerRecord* source = [self recordWithIdentifier:from];
        GLControllerRecord* target = [self recordWithIdentifier:to];
        if (source == nil || target == nil) {
            return;
        }
        // The target's old id (if any) was the other controller's: hand it over.
        NSString* targetOld = target.deviceID;
        target.deviceID = deviceID;
        source.deviceID = [targetOld isEqualToString:deviceID] ? @"" : (targetOld ?: @"");
        [self save];
    }
    [self changed];
}

- (NSArray<NSString*>*)playerOrderOf:(NSArray<NSString*>*)identifiers {
    NSArray<GLControllerRecord*>* records = self.records;
    return [identifiers sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSString* a, NSString* b) {
        NSUInteger ia = NSNotFound, ib = NSNotFound;
        for (NSUInteger i = 0; i < records.count; i++) {
            if ([records[i].identifier isEqualToString:a]) ia = i;
            if ([records[i].identifier isEqualToString:b]) ib = i;
        }
        return ia < ib ? NSOrderedAscending : (ia > ib ? NSOrderedDescending : NSOrderedSame);
    }];
}

#pragma mark - Host

+ (NSString*)padsQueryValueForEntries:(NSArray<NSDictionary*>*)entries {
    NSMutableArray* pads = [NSMutableArray arrayWithCapacity:entries.count];
    for (NSDictionary* entry in entries) {
        NSMutableDictionary* pad = [@{
            @"index": entry[@"index"] ?: @0,
            @"id": entry[@"id"] ?: @"",
            @"name": entry[@"name"] ?: @"",
            @"type": entry[@"type"] ?: @0,
        } mutableCopy];
        if ([entry[@"address"] length] > 0) {
            pad[@"address"] = entry[@"address"];
        }
        [pads addObject:pad];
    }
    NSData* json = [NSJSONSerialization dataWithJSONObject:pads options:NSJSONWritingSortedKeys error:nil] ?: [NSData data];
    NSString* base64 = [json base64EncodedStringWithOptions:0];
    base64 = [base64 stringByReplacingOccurrencesOfString:@"+" withString:@"-"];
    base64 = [base64 stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    return [base64 stringByReplacingOccurrencesOfString:@"=" withString:@""];
}

+ (NSString*)bluetoothAddressFromDeviceID:(NSString*)deviceID {
    if (deviceID.length == 0) {
        return nil;
    }
    NSRegularExpression* pattern = [NSRegularExpression regularExpressionWithPattern:@"(?<![0-9A-Fa-f:])[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}(?![0-9A-Fa-f:])"
                                                                             options:0 error:nil];
    NSTextCheckingResult* match = [pattern firstMatchInString:deviceID options:0 range:NSMakeRange(0, deviceID.length)];
    return match != nil ? [[deviceID substringWithRange:match.range] uppercaseString] : nil;
}

@end
