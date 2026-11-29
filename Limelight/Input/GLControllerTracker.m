//
//  GLControllerTracker.m
//  GameLink
//

#import "GLControllerTracker.h"

@import CoreHaptics;

NSNotificationName const GLControllerTrackerDidChangeNotification = @"GLControllerTrackerDidChange";
NSNotificationName const GLControllerTrackerPadUsedNotification = @"GLControllerTrackerPadUsed";

// Apple's private per-device id on GCController. On the Apple TV (tvOS 26) it
// is "LOGICAL_DEVICE(<Bluetooth address>)" for a Bluetooth pad, so it tells two
// pads of the same model apart and survives reconnects. Read guarded: if a tvOS
// update drops it, matching falls back to the model.
static NSString* const kMatchingDeviceIDKey = @"persistentIdentifier";

@interface GLTrackedPad : NSObject
@property (nonatomic, copy) NSString* recordID;
@property (nonatomic) GLControllerMatchKind kind;
@end

@implementation GLTrackedPad
@end

@implementation GLControllerTracker {
    NSMapTable<GCController*, GLTrackedPad*>* _pads;
    BOOL _started;
    NSMutableArray<CHHapticEngine*>* _engines API_AVAILABLE(ios(14.0), tvos(14.0));
}

+ (instancetype)sharedTracker {
    static GLControllerTracker* shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[GLControllerTracker alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _pads = [NSMapTable weakToStrongObjectsMapTable];
        if (@available(iOS 14.0, tvOS 14.0, *)) {
            _engines = [NSMutableArray array];
        }
    }
    return self;
}

- (void)start {
    if (_started) {
        return;
    }
    _started = YES;
    NSNotificationCenter* center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(controllerConnected:) name:GCControllerDidConnectNotification object:nil];
    [center addObserver:self selector:@selector(controllerDisconnected:) name:GCControllerDidDisconnectNotification object:nil];
    [center addObserver:self selector:@selector(registryChanged:) name:GLControllerRegistryDidChangeNotification object:nil];
    if (@available(iOS 14.0, tvOS 14.0, *)) {
        [center addObserver:self selector:@selector(controllerBecameCurrent:) name:GCControllerDidBecomeCurrentNotification object:nil];
    }
    for (GCController* controller in [GCController controllers]) {
        [self recordForController:controller];
    }
    [self changed];
}

#pragma mark - Traits

- (NSString*)stringForKey:(NSString*)key of:(GCController*)controller {
    if (![controller respondsToSelector:NSSelectorFromString(key)]) {
        return @"";
    }
    @try {
        id value = [controller valueForKey:key];
        if ([value isKindOfClass:[NSString class]]) {
            return value;
        }
        if ([value isKindOfClass:[NSUUID class]]) {
            return [value UUIDString];
        }
        return [value description] ?: @"";
    } @catch (NSException* exception) {
        return @"";
    }
}

- (GLControllerTraits*)traitsForController:(GCController*)controller {
    NSString* category = @"";
    NSMutableArray<NSString*>* features = [NSMutableArray array];
    if (@available(iOS 14.0, tvOS 14.0, *)) {
        category = controller.productCategory ?: @"";
        GCPhysicalInputProfile* profile = controller.physicalInputProfile;
        [features addObjectsFromArray:profile.buttons.allKeys];
        [features addObjectsFromArray:profile.dpads.allKeys];
        [features sortUsingSelector:@selector(compare:)];
        if (controller.light != nil) [features addObject:@"light"];
        if (controller.motion != nil) [features addObject:@"motion"];
        if (controller.haptics != nil) [features addObject:@"haptics"];
    }
    NSString* profileClass = controller.extendedGamepad != nil ? NSStringFromClass([controller.extendedGamepad class]) : @"";
    NSString* deviceID = [self stringForKey:kMatchingDeviceIDKey of:controller];
    return [[GLControllerTraits alloc] initWithVendor:controller.vendorName ?: @""
                                             category:category
                                              profile:profileClass
                                          fingerprint:[features componentsJoinedByString:@","]
                                             deviceID:deviceID];
}

- (NSString*)deviceIDDiagnosticsForController:(GCController*)controller {
    return [GLControllerTracker describeDeviceID:[self stringForKey:kMatchingDeviceIDKey of:controller]];
}

+ (NSString*)describeDeviceID:(NSString*)deviceID {
    if (deviceID.length == 0) {
        return @"No device ID: recognised by model only.";
    }
    NSString* address = [GLControllerRegistry bluetoothAddressFromDeviceID:deviceID];
    if (address != nil) {
        return [NSString stringWithFormat:@"Bluetooth address: %@", address];
    }
    return [NSString stringWithFormat:@"Device ID: %@", deviceID];
}

#pragma mark - Matching

- (NSSet<NSString*>*)takenRecordIDsExcept:(GCController*)controller {
    NSMutableSet* taken = [NSMutableSet set];
    NSArray<GCController*>* connected = [GCController controllers];
    for (GCController* other in _pads) {
        if (other != controller && [connected containsObject:other]) {
            [taken addObject:[_pads objectForKey:other].recordID];
        }
    }
    return taken;
}

- (GLTrackedPad*)padFor:(GCController*)controller {
    if (controller == nil || controller.extendedGamepad == nil) {
        return nil;
    }
    GLTrackedPad* pad;
    @synchronized (self) {
        pad = [_pads objectForKey:controller];
        if (pad != nil && [[GLControllerRegistry sharedRegistry] recordWithIdentifier:pad.recordID] == nil) {
            pad = nil;   // its record was forgotten: match again
        }
        if (pad == nil) {
            GLControllerTraits* traits = [self traitsForController:controller];
            GLControllerMatch* match = [[GLControllerRegistry sharedRegistry] matchTraits:traits
                                                                                excluding:[self takenRecordIDsExcept:controller]];
            pad = [[GLTrackedPad alloc] init];
            pad.recordID = match.record.identifier;
            pad.kind = match.kind;
            [_pads setObject:pad forKey:controller];
            NSLog(@"GameLink controller: \"%@\" (%@) matched to \"%@\" %@, kind %ld, device id %@",
                  traits.vendorName, traits.productCategory, match.record.name, match.record.identifier,
                  (long)match.kind, traits.deviceID.length > 0 ? @"yes" : @"no");
        }
    }
    return pad;
}

- (GLControllerRecord*)recordForController:(GCController*)controller {
    GLTrackedPad* pad = [self padFor:controller];
    return pad != nil ? [[GLControllerRegistry sharedRegistry] recordWithIdentifier:pad.recordID] : nil;
}

- (GLControllerMatchKind)matchKindForController:(GCController*)controller {
    GLTrackedPad* pad = [self padFor:controller];
    return pad != nil ? pad.kind : GLControllerMatchNew;
}

- (GCController*)controllerForRecord:(NSString*)identifier {
    for (GCController* controller in [GCController controllers]) {
        if ([[self padFor:controller].recordID isEqualToString:identifier]) {
            return controller;
        }
    }
    return nil;
}

- (NSArray<GCController*>*)connectedControllersInPlayerOrder {
    NSMutableArray<GCController*>* pads = [NSMutableArray array];
    NSMutableArray<NSString*>* ids = [NSMutableArray array];
    for (GCController* controller in [GCController controllers]) {
        GLTrackedPad* pad = [self padFor:controller];
        if (pad != nil) {
            [pads addObject:controller];
            [ids addObject:pad.recordID];
        }
    }
    NSArray<NSString*>* order = [[GLControllerRegistry sharedRegistry] playerOrderOf:ids];
    NSMutableArray<GCController*>* sorted = [NSMutableArray arrayWithCapacity:pads.count];
    for (NSString* identifier in order) {
        [sorted addObject:pads[[ids indexOfObject:identifier]]];
    }
    return sorted;
}

- (NSUInteger)playerNumberForRecord:(NSString*)identifier {
    NSArray<GCController*>* ordered = self.connectedControllersInPlayerOrder;
    for (NSUInteger i = 0; i < ordered.count; i++) {
        if ([[self padFor:ordered[i]].recordID isEqualToString:identifier]) {
            return i + 1;
        }
    }
    return 0;
}

- (void)setController:(GCController*)controller isRecord:(NSString*)identifier {
    GLTrackedPad* pad = [self padFor:controller];
    if (pad == nil || [pad.recordID isEqualToString:identifier]) {
        return;
    }
    NSString* previous = pad.recordID;
    GCController* holder = [self controllerForRecord:identifier];
    @synchronized (self) {
        if (holder != nil) {
            GLTrackedPad* other = [_pads objectForKey:holder];
            other.recordID = previous;
            other.kind = GLControllerMatchDevice;   // the user said so
        }
        pad.recordID = identifier;
        pad.kind = GLControllerMatchDevice;
    }
    NSString* deviceID = [self traitsForController:controller].deviceID;
    [[GLControllerRegistry sharedRegistry] reassignDeviceID:deviceID fromRecord:previous toRecord:identifier];
    [self changed];
}

#pragma mark - Events

- (void)controllerConnected:(NSNotification*)note {
    [self recordForController:note.object];
    [self changed];
}

- (void)controllerDisconnected:(NSNotification*)note {
    @synchronized (self) {
        [_pads removeObjectForKey:note.object];
    }
    [self changed];
}

- (void)registryChanged:(NSNotification*)note {
    [self changed];
}

- (void)controllerBecameCurrent:(NSNotification*)note {
    if ([note.object isKindOfClass:[GCController class]]) {
        [[NSNotificationCenter defaultCenter] postNotificationName:GLControllerTrackerPadUsedNotification object:note.object];
    }
}

- (void)setStreamActive:(BOOL)streamActive {
    _streamActive = streamActive;
    if (!streamActive) {
        [self changed];
    }
}

- (void)changed {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self changed];
        });
        return;
    }
    [self updatePlayerLights];
    [[NSNotificationCenter defaultCenter] postNotificationName:GLControllerTrackerDidChangeNotification object:self];
}

// Outside a stream, the pads' lights show the player each would be.
- (void)updatePlayerLights {
    if (_streamActive) {
        return;
    }
    NSArray<GCController*>* ordered = self.connectedControllersInPlayerOrder;
    for (NSUInteger i = 0; i < ordered.count; i++) {
        GCControllerPlayerIndex index = i < 4 ? (GCControllerPlayerIndex)i : GCControllerPlayerIndexUnset;
        if (ordered[i].playerIndex != index) {
            ordered[i].playerIndex = index;
        }
    }
}

#pragma mark - Identify

- (void)identifyController:(GCController*)controller {
    if (controller == nil) {
        return;
    }
    [self rumble:controller];

    // Blink the player lights (not during a stream: playerIndex is the
    // stream's lookup key) and the light bar.
    GCControllerPlayerIndex index = controller.playerIndex;
    GCColor* color = nil;
    if (@available(iOS 14.0, tvOS 14.0, *)) {
        color = controller.light.color;
    }
    for (int step = 0; step < 6; step++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(step * 0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            BOOL off = (step % 2) == 0;
            if (!self->_streamActive) {
                controller.playerIndex = off ? GCControllerPlayerIndexUnset : index;
            }
            if (@available(iOS 14.0, tvOS 14.0, *)) {
                if (controller.light != nil && color != nil) {
                    controller.light.color = off ? [[GCColor alloc] initWithRed:1 green:1 blue:1] : color;
                }
            }
        });
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!self->_streamActive) {
            controller.playerIndex = index;
        }
        [self updatePlayerLights];
    });
}

- (void)rumble:(GCController*)controller {
    if (@available(iOS 14.0, tvOS 14.0, *)) {
        if (controller.haptics == nil) {
            NSLog(@"GameLink identify: \"%@\" has no haptics", controller.vendorName);
            return;
        }
        CHHapticEngine* engine = [controller.haptics createEngineWithLocality:GCHapticsLocalityDefault];
        if (engine == nil) {
            NSLog(@"GameLink identify: \"%@\" gave no haptic engine", controller.vendorName);
            return;
        }
        NSError* error = nil;
        CHHapticEvent* event = [[CHHapticEvent alloc] initWithEventType:CHHapticEventTypeHapticContinuous
                                                             parameters:@[ [[CHHapticEventParameter alloc] initWithParameterID:CHHapticEventParameterIDHapticIntensity value:1.0] ]
                                                           relativeTime:0
                                                               duration:0.4];
        CHHapticPattern* pattern = [[CHHapticPattern alloc] initWithEvents:@[ event ] parameters:@[] error:&error];
        id<CHHapticPatternPlayer> player = pattern != nil ? [engine createPlayerWithPattern:pattern error:&error] : nil;
        if (player == nil || ![engine startAndReturnError:&error]) {
            NSLog(@"GameLink identify: \"%@\" haptics failed: %@", controller.vendorName, error);
            return;
        }
        if (![player startAtTime:CHHapticTimeImmediate error:&error]) {
            NSLog(@"GameLink identify: \"%@\" haptics failed: %@", controller.vendorName, error);
        }
        [_engines addObject:engine];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [engine stopWithCompletionHandler:nil];
            [self->_engines removeObject:engine];
        });
    }
}

@end
