//
//  ControllerButtonRemap.m
//  Moonlight
//

#import "ControllerButtonRemap.h"
#include "Limelight.h"

// NSUserDefaults key holding a dictionary of controllerKey -> (sourceFlagString -> targetFlagNumber)
static NSString* const kMappingsDefaultsKey = @"GLControllerMappings";

// NSUserDefaults key holding a dictionary of controllerKey -> LI_CTYPE_* override
static NSString* const kTypesDefaultsKey = @"GLControllerTypes";

const NSInteger GLControllerTypeAuto = -1;

// Maps GCController productCategory / vendorName substrings to the controller
// type we report to the host. Matching is case-insensitive and the first match
// wins, so put more specific strings first. To add a pad, check the
// "Controller detected" log line for its productCategory and vendorName and add
// an entry here, or pick its type in the GameLink controller settings.
typedef struct {
    const char* substring;
    uint8_t type;
} ControllerTypeMatch;

static const ControllerTypeMatch kControllerTypeTable[] = {
    // Nintendo: "Switch Pro Controller", "Nintendo Switch Joy-Con (L/R)",
    // Nintendo Switch Online pads, and third-party pads in Switch mode such as
    // the 8BitDo Ultimate, which present themselves as a "Pro Controller".
    { "Switch",         LI_CTYPE_NINTENDO },
    { "Joy-Con",        LI_CTYPE_NINTENDO },
    { "Nintendo",       LI_CTYPE_NINTENDO },
    { "Pro Controller", LI_CTYPE_NINTENDO },

    // PlayStation
    { "DualSense",      LI_CTYPE_PS },
    { "DualShock",      LI_CTYPE_PS },
    { "PlayStation",    LI_CTYPE_PS },

    // Xbox
    { "Xbox",           LI_CTYPE_XBOX },
};

static uint8_t controllerTypeForStrings(NSString* productCategory, NSString* vendorName)
{
    for (NSString* str in @[ productCategory ?: @"", vendorName ?: @"" ]) {
        for (size_t i = 0; i < sizeof(kControllerTypeTable) / sizeof(kControllerTypeTable[0]); i++) {
            NSString* needle = @(kControllerTypeTable[i].substring);
            if ([str rangeOfString:needle options:NSCaseInsensitiveSearch].location != NSNotFound) {
                return kControllerTypeTable[i].type;
            }
        }
    }
    return LI_CTYPE_UNKNOWN;
}

@implementation ControllerButtonRemap

+ (NSArray<NSDictionary *> *)remappableButtons {
    static NSArray* buttons;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        buttons = @[
            @{@"flag": @(A_FLAG),        @"name": @"A"},
            @{@"flag": @(B_FLAG),        @"name": @"B"},
            @{@"flag": @(X_FLAG),        @"name": @"X"},
            @{@"flag": @(Y_FLAG),        @"name": @"Y"},
            @{@"flag": @(UP_FLAG),       @"name": @"D-Pad Up"},
            @{@"flag": @(DOWN_FLAG),     @"name": @"D-Pad Down"},
            @{@"flag": @(LEFT_FLAG),     @"name": @"D-Pad Left"},
            @{@"flag": @(RIGHT_FLAG),    @"name": @"D-Pad Right"},
            @{@"flag": @(LB_FLAG),       @"name": @"Left Shoulder (LB)"},
            @{@"flag": @(RB_FLAG),       @"name": @"Right Shoulder (RB)"},
            @{@"flag": @(LS_CLK_FLAG),   @"name": @"Left Stick (L3)"},
            @{@"flag": @(RS_CLK_FLAG),   @"name": @"Right Stick (R3)"},
            @{@"flag": @(BACK_FLAG),     @"name": @"Back / Select"},
            @{@"flag": @(PLAY_FLAG),     @"name": @"Start"},
            @{@"flag": @(MISC_FLAG),     @"name": @"Guide / Home"},
            @{@"flag": @(SPECIAL_FLAG),  @"name": @"Share / Capture"},
            @{@"flag": @(PADDLE1_FLAG),  @"name": @"Paddle P1"},
            @{@"flag": @(PADDLE2_FLAG),  @"name": @"Paddle P2"},
            @{@"flag": @(PADDLE3_FLAG),  @"name": @"Paddle P3"},
            @{@"flag": @(PADDLE4_FLAG),  @"name": @"Paddle P4"},
            @{@"flag": @(TOUCHPAD_FLAG), @"name": @"Touchpad Button"},
        ];
    });
    return buttons;
}

+ (NSArray<NSDictionary *> *)targetButtons {
    static NSArray* targets;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray* t = [[self remappableButtons] mutableCopy];
        [t addObject:@{@"flag": @(0), @"name": @"None (disabled)"}];
        targets = t;
    });
    return targets;
}

+ (NSString *)nameForFlag:(int)flag {
    for (NSDictionary* b in [self targetButtons]) {
        if ([b[@"flag"] intValue] == flag) {
            return b[@"name"];
        }
    }
    return @"Unknown";
}

+ (NSString *)keyForGamepad:(GCController *)controller {
    NSString* vendor = controller.vendorName ?: @"Controller";
    NSString* category = @"";
    if (@available(iOS 14.0, tvOS 14.0, *)) {
        category = controller.productCategory ?: @"";
    }
    return [NSString stringWithFormat:@"%@|%@", vendor, category];
}

+ (NSDictionary<NSNumber *, NSNumber *> *)mappingForControllerKey:(NSString *)key {
    if (key == nil) {
        return @{};
    }

    NSDictionary* all = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kMappingsDefaultsKey];
    NSDictionary* stored = all[key];
    if (![stored isKindOfClass:[NSDictionary class]]) {
        return @{};
    }

    NSMutableDictionary<NSNumber *, NSNumber *>* result = [NSMutableDictionary dictionary];
    for (NSString* srcStr in stored) {
        NSNumber* tgt = stored[srcStr];
        if (![tgt isKindOfClass:[NSNumber class]]) {
            continue;
        }
        result[@([srcStr intValue])] = @(tgt.intValue);
    }
    return result;
}

+ (void)saveMapping:(NSDictionary<NSNumber *, NSNumber *> *)mapping
   forControllerKey:(NSString *)key {
    if (key == nil) {
        return;
    }

    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary* all = [[defaults dictionaryForKey:kMappingsDefaultsKey] mutableCopy];
    if (all == nil) {
        all = [NSMutableDictionary dictionary];
    }

    // Strip identity entries; persist as string keys / number values for plist safety.
    NSMutableDictionary* stored = [NSMutableDictionary dictionary];
    for (NSNumber* src in mapping) {
        NSNumber* tgt = mapping[src];
        if (tgt.intValue == src.intValue) {
            continue; // identity, no need to store
        }
        stored[[src stringValue]] = @(tgt.intValue);
    }

    if (stored.count == 0) {
        [all removeObjectForKey:key];
    } else {
        all[key] = stored;
    }

    [defaults setObject:all forKey:kMappingsDefaultsKey];
}

+ (void)clearMappingForControllerKey:(NSString *)key {
    [self saveMapping:@{} forControllerKey:key];
}

+ (NSArray<NSString *> *)savedControllerKeys {
    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
    NSMutableOrderedSet<NSString *>* keys = [NSMutableOrderedSet orderedSet];
    [keys addObjectsFromArray:[defaults dictionaryForKey:kMappingsDefaultsKey].allKeys ?: @[]];
    [keys addObjectsFromArray:[defaults dictionaryForKey:kTypesDefaultsKey].allKeys ?: @[]];
    return keys.array;
}

#pragma mark - Controller type

+ (NSArray<NSDictionary *> *)typeChoices {
    static NSArray* choices;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        choices = @[
            @{@"type": @(GLControllerTypeAuto),  @"name": @"Automatic"},
            @{@"type": @(LI_CTYPE_NINTENDO),     @"name": @"Nintendo (Switch Pro)"},
            @{@"type": @(LI_CTYPE_PS),           @"name": @"PlayStation (DualSense)"},
            @{@"type": @(LI_CTYPE_XBOX),         @"name": @"Xbox"},
        ];
    });
    return choices;
}

+ (NSString *)nameForType:(NSInteger)type {
    for (NSDictionary* choice in [self typeChoices]) {
        if ([choice[@"type"] integerValue] == type) {
            return choice[@"name"];
        }
    }
    return @"Unknown";
}

+ (uint8_t)detectedTypeForGamepad:(GCController *)controller {
    if (@available(iOS 14.0, tvOS 14.0, *)) {
        // Profile classes are the most reliable signal for Xbox and PlayStation
        if ([controller.extendedGamepad isKindOfClass:[GCXboxGamepad class]]) {
            return LI_CTYPE_XBOX;
        }
        if ([controller.extendedGamepad isKindOfClass:[GCDualShockGamepad class]]) {
            return LI_CTYPE_PS;
        }
        if (@available(iOS 14.5, tvOS 14.5, *)) {
            if ([controller.extendedGamepad isKindOfClass:[GCDualSenseGamepad class]]) {
                return LI_CTYPE_PS;
            }
        }
        // There is no profile class for Nintendo pads, so fall back to the
        // product category and vendor name strings.
        return controllerTypeForStrings(controller.productCategory, controller.vendorName);
    }
    return LI_CTYPE_UNKNOWN;
}

+ (NSInteger)typeOverrideForControllerKey:(NSString *)key {
    if (key == nil) {
        return GLControllerTypeAuto;
    }
    NSNumber* stored = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kTypesDefaultsKey][key];
    if (![stored isKindOfClass:[NSNumber class]]) {
        return GLControllerTypeAuto;
    }
    return stored.integerValue;
}

+ (void)saveTypeOverride:(NSInteger)type forControllerKey:(NSString *)key {
    if (key == nil) {
        return;
    }
    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary* all = [[defaults dictionaryForKey:kTypesDefaultsKey] mutableCopy];
    if (all == nil) {
        all = [NSMutableDictionary dictionary];
    }
    if (type == GLControllerTypeAuto) {
        [all removeObjectForKey:key];
    } else {
        all[key] = @(type);
    }
    [defaults setObject:all forKey:kTypesDefaultsKey];
}

+ (uint8_t)reportedTypeForGamepad:(GCController *)controller {
    NSInteger override = [self typeOverrideForControllerKey:[self keyForGamepad:controller]];
    if (override != GLControllerTypeAuto) {
        return (uint8_t)override;
    }
    return [self detectedTypeForGamepad:controller];
}

@end
