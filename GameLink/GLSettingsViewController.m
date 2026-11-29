#import "GLSettingsViewController.h"
#import "GLConnectionSettingsViewController.h"
#import "GLControllerListViewController.h"
#import "GLAwayVPNViewController.h"
#import "GLStyle.h"

@implementation GLSettingsViewController {
    GLConnectionSettingsViewController *_connectionVC;
    GLControllerListViewController *_mappingVC;
    BOOL _dismissing;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.view.backgroundColor = [UIColor clearColor];

    self.navigationItem.title = @"Settings";

    // Settings are saved automatically on dismiss, so there's just a Done button.
#if !TARGET_OS_TV
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                             target:self
                             action:@selector(done)];
#endif

    // First tab: the streaming settings
    _connectionVC = [[GLConnectionSettingsViewController alloc] init];
    _connectionVC.title = @"General";
#if !TARGET_OS_TV // tvOS tabs show their titles only
    _connectionVC.tabBarItem = [[UITabBarItem alloc] initWithTitle:_connectionVC.title image:[UIImage systemImageNamed:@"gearshape"] selectedImage:[UIImage systemImageNamed:@"gearshape.fill"]];
#endif

    // Second tab: per-controller button mapping (the list titles itself "Controllers")
    _mappingVC = [[GLControllerListViewController alloc] init];
    _mappingVC.title = @"Controllers";
#if !TARGET_OS_TV // tvOS tabs show their titles only
    _mappingVC.tabBarItem = [[UITabBarItem alloc] initWithTitle:_mappingVC.title image:[UIImage systemImageNamed:@"gamecontroller"] selectedImage:[UIImage systemImageNamed:@"gamecontroller.fill"]];
#endif

#if TARGET_OS_TV
    self.viewControllers = @[ _connectionVC, _mappingVC ];
#else
    // Third tab: the away VPN (the Apple TV is always at home)
    GLAwayVPNViewController* awayVC = [[GLAwayVPNViewController alloc] init];
    awayVC.title = @"Away";
    awayVC.tabBarItem = [[UITabBarItem alloc] initWithTitle:awayVC.title image:[UIImage systemImageNamed:@"network.badge.shield.half.filled"] selectedImage:[UIImage systemImageNamed:@"network.badge.shield.half.filled"]];
    self.viewControllers = @[ _connectionVC, _mappingVC, awayVC ];
#endif
}

// One background for every Settings screen: the launch art, blurred and dark,
// behind the navigation controller so pushed screens show it too. Added here,
// not in viewDidLoad: a tab bar controller loads its view before it is put in
// the navigation controller.
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    UIView* container = self.navigationController.view;
    if (container != nil && ![container.subviews.firstObject isKindOfClass:GLBackdropView.class]) {
        GLBackdropView* backdrop = [[GLBackdropView alloc] initWithStyle:GLBackdropStyleBlurred];
        backdrop.frame = container.bounds;
        [container insertSubview:backdrop atIndex:0];
    }
}

#if !TARGET_OS_TV
// Escape and Command-W close Settings, like Done.
- (NSArray<UIKeyCommand*>*)keyCommands {
    UIKeyCommand* escape = [UIKeyCommand keyCommandWithInput:UIKeyInputEscape modifierFlags:0 action:@selector(done)];
    UIKeyCommand* close = [UIKeyCommand commandWithTitle:@"Close Settings" image:nil action:@selector(done)
                                                   input:@"w" modifierFlags:UIKeyModifierCommand propertyList:nil];
    return @[ escape, close ];
}
#endif

- (void)done {
    [self dismissViewControllerAnimated:YES completion:nil];
}

// Persist on any dismissal (Done button, or the tvOS Menu/Back button). We're
// presented as the root of a navigation controller, so on tvOS it's the nav
// controller that gets dismissed -- our own isBeingDismissed stays NO. Check both.
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (self.isBeingDismissed || self.navigationController.isBeingDismissed) {
        _dismissing = YES;
        [_connectionVC save];
    }
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (_dismissing) {
        _dismissing = NO;
        [self.delegate settingsDidSave];
    }
}

@end
