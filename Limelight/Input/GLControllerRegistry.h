//
//  GLControllerRegistry.h
//  GameLink
//
//  The physical controllers the user has used, one saved record each: an id
//  made by the app, the user's name, what the controller looks like to
//  GameController (its traits) and the order the user wants them as players.
//  Matches a newly connected controller to its record. Foundation only, so the
//  matching and ordering can be unit tested (GLControllerTracker feeds it the
//  GameController side).
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// What a connected controller tells us about itself.
@interface GLControllerTraits : NSObject
@property (nonatomic, copy) NSString* vendorName;       // "Pro Controller"; the name tvOS shows
@property (nonatomic, copy) NSString* productCategory;  // "Switch Pro Controller"
@property (nonatomic, copy) NSString* profile;          // profile class, "GCExtendedGamepad"
@property (nonatomic, copy) NSString* fingerprint;      // inputs and features it has
@property (nonatomic, copy) NSString* deviceID;         // per-device id from GameController, "" if none
- (instancetype)initWithVendor:(NSString*)vendor category:(NSString*)category profile:(NSString*)profile
                   fingerprint:(NSString*)fingerprint deviceID:(nullable NSString*)deviceID;
// Same model: vendor, category, profile and fingerprint.
@property (nonatomic, readonly) NSString* signature;
// The per-model key the remap and type settings used before records ("vendor|category").
@property (nonatomic, readonly) NSString* modelKey;
@end

@interface GLControllerRecord : NSObject
@property (nonatomic, readonly, copy) NSString* identifier;   // UUID, never changes; sent to the host
@property (nonatomic, readonly, copy) NSString* name;         // the user's name, or the default
@property (nonatomic, readonly, copy) NSString* defaultName;  // vendor name, "Pro Controller 2" for a second one
@property (nonatomic, readonly) BOOL hasCustomName;
@property (nonatomic, readonly, copy) NSString* vendorName;
@property (nonatomic, readonly, copy) NSString* productCategory;
@property (nonatomic, readonly, copy) NSString* signature;
@property (nonatomic, readonly, copy) NSString* deviceID;     // "" when not known
@property (nonatomic, readonly, nullable) NSDate* lastSeen;
@end

// How sure a match is.
typedef NS_ENUM(NSInteger, GLControllerMatchKind) {
    GLControllerMatchNew,       // first time seen: a new record
    GLControllerMatchDevice,    // same per-device id: certain
    GLControllerMatchModel,     // the only record of that model: as good as certain
    GLControllerMatchGuess,     // one of several records of that model, picked by player order
};

@interface GLControllerMatch : NSObject
@property (nonatomic, readonly) GLControllerRecord* record;
@property (nonatomic, readonly) GLControllerMatchKind kind;
@end

// Defaults keys the remap and type settings live under (ControllerButtonRemap),
// keyed by record id; the registry copies per-model entries into new records and
// removes a forgotten record's.
extern NSString* const GLControllerMappingsDefaultsKey;
extern NSString* const GLControllerTypesDefaultsKey;

// Posted (on the calling thread) when records are added, renamed, reordered or removed.
extern NSNotificationName const GLControllerRegistryDidChangeNotification;

@interface GLControllerRegistry : NSObject

+ (instancetype)sharedRegistry;   // standard user defaults
- (instancetype)initWithDefaults:(NSUserDefaults*)defaults;

// In player order: the first is player 1 when connected.
@property (nonatomic, readonly) NSArray<GLControllerRecord*>* records;
- (nullable GLControllerRecord*)recordWithIdentifier:(NSString*)identifier;

// The record for a connected controller, leaving out records already taken by
// other connected controllers. Makes and saves a new record when none fits.
// Updates the record's last-seen date, and learns its device id.
- (GLControllerMatch*)matchTraits:(GLControllerTraits*)traits excluding:(NSSet<NSString*>*)takenIdentifiers;

// Other records of the same model as this one (candidates for "This is ...").
- (NSArray<GLControllerRecord*>*)recordsLike:(GLControllerRecord*)record;

// Empty or blank restores the default name.
- (void)renameRecord:(NSString*)identifier to:(nullable NSString*)name;
// Moves a record to a player position (0 = first).
- (void)moveRecord:(NSString*)identifier toIndex:(NSUInteger)index;
// Removes the record and its remap and type settings.
- (void)forgetRecord:(NSString*)identifier;
// The user said the controller matched to `from` is really `to` (same model):
// moves the device id to `to`, so the next match finds `to`. Without a device
// id there is nothing to learn (GLControllerTracker swaps the live match).
- (void)reassignDeviceID:(NSString*)deviceID fromRecord:(NSString*)from toRecord:(NSString*)to;

// The given record ids in player order (host slots 0, 1, ... at stream start).
- (NSArray<NSString*>*)playerOrderOf:(NSArray<NSString*>*)identifiers;

// The `pads` query value for the host's /gamelink/pads request: base64url JSON of
// [{"index":0,"id":"...","name":"...","type":3,"address":"02:1A:2B:3C:4D:5E"}, ...].
// Entries: @{@"index", @"id", @"name", @"type"} and optionally @"address" (left
// out of the JSON when missing).
+ (NSString*)padsQueryValueForEntries:(NSArray<NSDictionary*>*)entries;

// The Bluetooth address in a device id ("LOGICAL_DEVICE(02:1a:2b:3c:4d:5e)" ->
// "02:1A:2B:3C:4D:5E"), or nil.
+ (nullable NSString*)bluetoothAddressFromDeviceID:(NSString*)deviceID;

@end

NS_ASSUME_NONNULL_END
