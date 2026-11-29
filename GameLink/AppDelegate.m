//
//  AppDelegate.m
//  GameLink
//

#import "AppDelegate.h"

#if TARGET_OS_TV
#import "GLTopShelfModel.h"
#import "GLTopShelfBridge.h"
#endif
#import "GLControllerTracker.h"
#import "GLAwayVPN.h"
#import "GLAwayVPNViewController.h"

// Scene delegate for the single window scene. UIKit creates the window from
// UISceneStoryboardFile (Info.plist UIApplicationSceneManifest) and assigns it
// to `window` before scene:willConnectToSession:options: is called. It lives in
// this file so adding it needs no project file change.
@interface GLSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (strong, nonatomic) UIWindow *window;
@end

@implementation GLSceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
    self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
#if TARGET_OS_MACCATALYST
    // The Mac window: titled GameLink (Window menu, Mission Control) without a
    // title bar over the art, and no smaller than the screens still fit.
    UIWindowScene* windowScene = (UIWindowScene*)scene;
    windowScene.title = @"GameLink";
    windowScene.titlebar.titleVisibility = UITitlebarTitleVisibilityHidden;
    windowScene.titlebar.toolbar = nil;
    windowScene.sizeRestrictions.minimumSize = CGSizeMake(640, 420);
#endif

    // Shared Moonlight code still finds the window through the app delegate
    // (e.g. StreamFrameViewController's tvOS display-mode switching).
    AppDelegate* appDelegate = (AppDelegate*)UIApplication.sharedApplication.delegate;
    appDelegate.window = self.window;

    // Launched from a Top Shelf item.
    [self handleURLContexts:connectionOptions.URLContexts];
}

- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)URLContexts {
    // A Top Shelf item picked while the app was in the background.
    [self handleURLContexts:URLContexts];
}

- (void)handleURLContexts:(NSSet<UIOpenURLContext *> *)URLContexts {
#if TARGET_OS_TV
    for (UIOpenURLContext* context in URLContexts) {
        GLTopShelfLink* link = [GLTopShelfLink linkFromURL:context.URL];
        if (link == nil) {
            Log(LOG_W, @"Ignoring URL %@", context.URL);
            continue;
        }
        Log(LOG_I, @"Opened from Top Shelf: %@", context.URL);
        [GLTopShelfBridge setPendingLink:link];
        break;
    }
#else
    // An away VPN sent from GameLink on another device (AirDrop, Files).
    for (UIOpenURLContext* context in URLContexts) {
        if (context.URL.isFileURL && [context.URL.pathExtension.lowercaseString isEqualToString:@"gamelinkvpn"]) {
            NSURL* url = context.URL;
            dispatch_async(dispatch_get_main_queue(), ^{ // once the window is up
                [GLAwayVPNViewController offerImportOfFileAtURL:url over:self.window.rootViewController];
            });
            break;
        }
    }
#endif
}

- (void)sceneDidDisconnect:(UIScene *)scene {
    AppDelegate* appDelegate = (AppDelegate*)UIApplication.sharedApplication.delegate;
    if (appDelegate.window == self.window) {
        appDelegate.window = nil;
    }
}

- (void)sceneDidEnterBackground:(UIScene *)scene {
    // applicationWillTerminate: is not guaranteed to run once suspended, so
    // persist here too.
    [(AppDelegate*)UIApplication.sharedApplication.delegate saveContext];
}

@end

@implementation AppDelegate

@synthesize managedObjectContext = _managedObjectContext;
@synthesize managedObjectModel = _managedObjectModel;
@synthesize persistentStoreCoordinator = _persistentStoreCoordinator;

#if TARGET_OS_TV
static NSString* DB_NAME = @"GameLink_tvOS.bin";
#else
static NSString* DB_NAME = @"GameLink_iOS.sqlite";
#endif

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    // The window is created per scene by GLSceneDelegate (UIScene life cycle,
    // required for apps built with the iOS/tvOS 27 SDK).
    // Which saved controller each connected pad is, and their player lights.
    [[GLControllerTracker sharedTracker] start];
    // GameLink's away VPN: load it, and stop one an earlier run left up.
    [[GLAwayVPN shared] loadAndStopLeftover];
    return YES;
}

#if !TARGET_OS_TV
// The menu bar on the Mac (and the keyboard shortcuts on iPad and iPhone):
// Settings… in the app menu, and a Stream menu. The commands go to whichever
// screen handles them (GLLaunchViewController, StreamFrameViewController);
// elsewhere they are greyed out.
- (void)buildMenuWithBuilder:(id<UIMenuBuilder>)builder {
    [super buildMenuWithBuilder:builder];
    if (builder.system != UIMenuSystem.mainSystem) {
        return;
    }
    [builder removeMenuForIdentifier:UIMenuFormat];
    [builder removeMenuForIdentifier:UIMenuToolbar];
    if (@available(iOS 16.0, *)) {
        [builder removeMenuForIdentifier:UIMenuDocument];  // Duplicate, Move, Rename…, Export As…
        [builder removeMenuForIdentifier:UIMenuSidebar];
    }

    UIKeyCommand* settings = [UIKeyCommand commandWithTitle:@"Settings…" image:nil action:NSSelectorFromString(@"showSettings:")
                                                      input:@"," modifierFlags:UIKeyModifierCommand propertyList:nil];
    [builder insertChildMenu:[UIMenu menuWithTitle:@"" image:nil identifier:@"com.kgiann.GameLink.settings"
                                           options:UIMenuOptionsDisplayInline children:@[ settings ]]
           atStartOfMenuForIdentifier:UIMenuPreferences];

    UIKeyModifierFlags modifiers = UIKeyModifierControl | UIKeyModifierAlternate | UIKeyModifierShift;
    UIKeyCommand* menu = [UIKeyCommand commandWithTitle:@"Show Stream Menu" image:nil action:NSSelectorFromString(@"showStreamMenu:")
                                                  input:@"m" modifierFlags:modifiers propertyList:nil];
    UIKeyCommand* disconnect = [UIKeyCommand commandWithTitle:@"Disconnect" image:nil action:NSSelectorFromString(@"disconnectStream:")
                                                        input:@"q" modifierFlags:modifiers propertyList:nil];
    UIKeyCommand* mouse = [UIKeyCommand commandWithTitle:@"Mouse Mode" image:nil action:NSSelectorFromString(@"toggleMouseMode:")
                                                   input:@"z" modifierFlags:modifiers propertyList:nil];
    for (UIKeyCommand* command in @[ menu, mouse, disconnect ]) {
        if (@available(iOS 15.0, *)) {
            command.wantsPriorityOverSystemBehavior = YES;
        }
    }
    [builder insertSiblingMenu:[UIMenu menuWithTitle:@"Stream" image:nil identifier:@"com.kgiann.GameLink.stream"
                                             options:0 children:@[ menu, mouse, disconnect ]]
                afterMenuForIdentifier:UIMenuView];
}
#endif

- (void)applicationWillTerminate:(UIApplication *)application {
    [self saveContext];
}

- (void)saveContext {
    NSManagedObjectContext *managedObjectContext = [self managedObjectContext];
    if (managedObjectContext == nil) {
        return;
    }

    // Save synchronously so the tvOS NSUserDefaults backup below reflects the
    // committed store. (The Caches copy can be purged, so NSUserDefaults is the
    // only durable location on tvOS.)
    [managedObjectContext performBlockAndWait:^{
        if (![managedObjectContext hasChanges]) {
            return;
        }
        NSError *error = nil;
        if (![managedObjectContext save:&error]) {
            Log(LOG_E, @"Critical database error: %@, %@", error, [error userInfo]);
        }

#if TARGET_OS_TV
        NSData* dbData = [NSData dataWithContentsOfURL:[self getStoreURL]];
        if (dbData != nil) {
            [[NSUserDefaults standardUserDefaults] setObject:dbData forKey:DB_NAME];
            // Flush immediately; tvOS may suspend/kill us right after leaving a screen.
            [[NSUserDefaults standardUserDefaults] synchronize];
        }
#endif
    }];
}

- (NSManagedObjectContext *)managedObjectContext {
    if (_managedObjectContext != nil) {
        return _managedObjectContext;
    }
    NSPersistentStoreCoordinator *coordinator = [self persistentStoreCoordinator];
    if (coordinator != nil) {
        _managedObjectContext = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
        [_managedObjectContext setPersistentStoreCoordinator:coordinator];
    }
    return _managedObjectContext;
}

- (NSManagedObjectModel *)managedObjectModel {
    if (_managedObjectModel != nil) {
        return _managedObjectModel;
    }
    _managedObjectModel = [NSManagedObjectModel mergedModelFromBundles:nil];
    return _managedObjectModel;
}

- (NSPersistentStoreCoordinator *)persistentStoreCoordinator {
    if (_persistentStoreCoordinator != nil) {
        return _persistentStoreCoordinator;
    }
    NSError *error = nil;
    _persistentStoreCoordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:[self managedObjectModel]];
    NSDictionary *options = @{
        NSMigratePersistentStoresAutomaticallyOption: @YES,
        NSInferMappingModelAutomaticallyOption: @YES
    };

#if TARGET_OS_TV
    NSString* storeType = NSBinaryStoreType;
#else
    NSString* storeType = NSSQLiteStoreType;
#endif

    // Ensure the store is ready to open (tvOS may need to inflate it from NSUserDefaults)
    [self preparePersistentStore];

    if (![_persistentStoreCoordinator addPersistentStoreWithType:storeType
                                                   configuration:nil
                                                             URL:[self getStoreURL]
                                                         options:options
                                                           error:&error]) {
        Log(LOG_E, @"Critical database error: %@, %@", error, [error userInfo]);
        [self dropDatabase];
        return [self persistentStoreCoordinator];
    }
    return _persistentStoreCoordinator;
}

- (NSURL *)applicationDocumentsDirectory {
    return [[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] lastObject];
}

- (void)preparePersistentStore {
#if TARGET_OS_TV
    NSString* dbPath = [[self getStoreURL] path];
    if (![[NSFileManager defaultManager] fileExistsAtPath:dbPath]) {
        NSData* data = [[NSUserDefaults standardUserDefaults] dataForKey:DB_NAME];
        if (data != nil) {
            Log(LOG_I, @"Inflating database from NSUserDefaults");
            [data writeToFile:dbPath atomically:YES];
        }
    }
#endif
}

- (void)dropDatabase {
    [[NSFileManager defaultManager] removeItemAtURL:[self getStoreURL] error:nil];
#if TARGET_OS_TV
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:DB_NAME];
#endif
}

- (NSURL *)getStoreURL {
#if TARGET_OS_TV
    return [[[[NSFileManager defaultManager] URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask] lastObject] URLByAppendingPathComponent:DB_NAME];
#else
    return [[self applicationDocumentsDirectory] URLByAppendingPathComponent:DB_NAME];
#endif
}

@end
