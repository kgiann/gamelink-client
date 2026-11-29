//
//  GLLaunchViewController.m
//  GameLink
//

@import ImageIO;

#import "GLLaunchViewController.h"
#import "GLSettingsViewController.h"
#import "StreamFrameViewController.h"
#import "CryptoManager.h"
#import "IdManager.h"
#import "DataManager.h"
#import "TemporarySettings.h"
#import "TemporaryHost.h"
#import "TemporaryApp.h"
#import "HttpManager.h"
#import "HttpRequest.h"
#import "HttpResponse.h"
#import "ServerInfoResponse.h"
#import "AppListResponse.h"
#import "ConnectionHelper.h"
#import "DiscoveryWorker.h"
#import "GLNetworkPath.h"
#import "GLAwayVPN.h"
#import "GLResolution.h"
#import "GLStreamWatch.h"
#import "WakeOnLanManager.h"
#import "ControllerSupport.h"
#import "GLHostActionsClient.h"
#import "GLStreamMenuOverlay.h"
#import "GLStyle.h"

#if TARGET_OS_TV
#import "GLTopShelfModel.h"
#import "GLTopShelfBridge.h"
#endif

#import <VideoToolbox/VideoToolbox.h>
#import <AVFoundation/AVFoundation.h>
#if TARGET_OS_TV
#import <AVFoundation/AVDisplayCriteria.h>
#import <AVKit/AVDisplayManager.h>
#import <AVKit/UIWindow.h>

@interface AVDisplayCriteria()
- (id)initWithRefreshRate:(float)arg1 videoDynamicRange:(int)arg2;
@end
#endif

// Written by StreamFrameViewController when the host reports its HDR state
NSString* const kGLLastStreamHdr = @"GLLastStreamHdr";

extern NSString* const kGLHostAddress;
extern NSString* const kGLAppName;
extern NSString* const kGLWidth;
extern NSString* const kGLHeight;
extern NSString* const kGLFramerate;
extern NSString* const kGLBitrate;
extern NSString* const kGLAudioConfig;
extern NSString* const kGLOnscreenControls;
extern NSString* const kGLOptimizeGames;
extern NSString* const kGLMultiController;
extern NSString* const kGLSwapABXY;
extern NSString* const kGLPlayAudioOnPC;
extern NSString* const kGLPreferredCodec;
extern NSString* const kGLUseFramePacing;
extern NSString* const kGLEnableHdr;
extern NSString* const kGLBtMouse;
extern NSString* const kGLAbsoluteTouch;
extern NSString* const kGLStatsOverlay;

typedef NS_ENUM(NSInteger, GLConnectionState) {
    GLStateUnconfigured,
    GLStateConnecting,
    GLStateError,
    GLStateStreamEnded,
};

typedef NS_ENUM(NSInteger, GLStreamingState) {
    GLStreamingStateSuspended = 0,  ///< Needs reactivation on resume
    GLStreamingStateInactive,       ///< Should not auto reactivate
    GLStreamingStateActive,         ///< Is currently active
};

#pragma mark - Early display mode switch

// Switching the TV into HDR (or another refresh rate) renegotiates HDMI, and the TV mutes
// its audio outputs for a second or two. StreamFrameViewController switches when the host
// reports its HDR state, right as the stream's first sound (Big Picture's intro) plays.
// Ask for the same mode (its refresh rate, last stream's HDR state) as soon as we start
// connecting, so the switch is over before the stream starts and matches it.
static void GLPreSwitchDisplayMode(void) {
#if TARGET_OS_TV
    TemporarySettings* settings = [[[DataManager alloc] init] getSettings];
    BOOL hdr = [[NSUserDefaults standardUserDefaults] boolForKey:kGLLastStreamHdr];
    UIWindow* window = [[[UIApplication sharedApplication] delegate] window];
    window.avDisplayManager.preferredDisplayCriteria =
        [[AVDisplayCriteria alloc] initWithRefreshRate:[settings.framerate floatValue]
                                     videoDynamicRange:hdr ? 2 : 0]; // HDR10 : SDR
    Log(LOG_I, @"Display mode requested early: %d fps, %s", [settings.framerate intValue], hdr ? "HDR" : "SDR");
#endif
}

static void GLResetDisplayMode(void) {
#if TARGET_OS_TV
    UIWindow* window = [[[UIApplication sharedApplication] delegate] window];
    window.avDisplayManager.preferredDisplayCriteria = nil;
#endif
}

// "Tap" on touch screens, "Click" on the Mac, "Press" with the Siri Remote or a controller.
#if TARGET_OS_TV
#define GL_PRESS @"Press"
#elif TARGET_OS_MACCATALYST
#define GL_PRESS @"Click"
#else
#define GL_PRESS @"Tap"
#endif

// Pairing: GameLink's panel with the PIN large enough to read across the room
// (from the sofa on tvOS). Menu/Back on tvOS and Escape on a keyboard cancel,
// like the Cancel row.
@interface GLPairingViewController : UIViewController
- (instancetype)initWithPIN:(NSString*)pin onCancel:(void (^)(void))onCancel;
@end

@implementation GLPairingViewController {
    NSString* _pin;
    void (^_onCancel)(void);
    GLRowButton* _cancelRow;
}

- (instancetype)initWithPIN:(NSString*)pin onCancel:(void (^)(void))onCancel {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _pin = [pin copy];
        _onCancel = [onCancel copy];
        self.modalPresentationStyle = UIModalPresentationOverFullScreen;
        self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];

    BOOL tv = GLStyleIsTV();
    UIView* panel = [[UIView alloc] init];
    panel.translatesAutoresizingMaskIntoConstraints = NO;
    panel.layer.cornerRadius = GLMetricPanelRadius();
    panel.clipsToBounds = YES;
    UIVisualEffectView* blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
    blur.translatesAutoresizingMaskIntoConstraints = NO;
    [panel addSubview:blur];

    UILabel* brand = [[UILabel alloc] init];
    brand.text = @"GAMELINK";
    brand.font = GLFontEyebrow();
    brand.textColor = GLColorTertiaryText();

    UILabel* title = [[UILabel alloc] init];
    title.text = @"Pair with Your Host";
    title.font = GLFontTitle();
    title.textColor = GLColorText();

    UILabel* body = [[UILabel alloc] init];
    body.text = @"Enter this PIN on the host. For Sunshine, use its web UI.";
    body.font = GLFontBody();
    body.textColor = GLColorSecondaryText();
    body.numberOfLines = 0;

    UILabel* pin = [[UILabel alloc] init];
    UIFont* pinFont = [UIFont monospacedDigitSystemFontOfSize:GLStyleFont(UIFontTextStyleTitle1, UIFontWeightBold).pointSize * 1.4 weight:UIFontWeightBold];
    pin.attributedText = [[NSAttributedString alloc] initWithString:_pin attributes:@{
        NSFontAttributeName: pinFont,
        NSKernAttributeName: @(pinFont.pointSize * 0.25),
        NSForegroundColorAttributeName: GLColorText(),
    }];
    pin.accessibilityLabel = [NSString stringWithFormat:@"PIN %@", _pin];

    _cancelRow = [[GLRowButton alloc] init];
    [_cancelRow setTitle:@"Cancel" detail:nil];
    [_cancelRow addTarget:self action:@selector(cancel) forControlEvents:UIControlEventPrimaryActionTriggered];

    UIStackView* stack = [[UIStackView alloc] initWithArrangedSubviews:@[ brand, title, body, pin, _cancelRow ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = tv ? 8 : 4;
    [stack setCustomSpacing:(tv ? 16 : 8) afterView:title];
    [stack setCustomSpacing:(tv ? 28 : 16) afterView:body];
    [stack setCustomSpacing:(tv ? 40 : 20) afterView:pin];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    // The panel scrolls when it is taller than the screen (iPhone in landscape
    // with large text).
    UIScrollView* scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.alwaysBounceVertical = NO;
    [scroll addSubview:stack];
    [panel addSubview:scroll];
    [self.view addSubview:panel];

    CGFloat pad = tv ? 56 : 28;
    NSLayoutConstraint* width = [panel.widthAnchor constraintEqualToConstant:(tv ? 900 : 420)];
    width.priority = UILayoutPriorityDefaultHigh;
    UILayoutGuide* safe = self.view.safeAreaLayoutGuide;
    // As tall as the content, unless the screen is shorter.
    NSLayoutConstraint* fit = [scroll.heightAnchor constraintEqualToAnchor:stack.heightAnchor constant:pad * 2];
    fit.priority = UILayoutPriorityDefaultHigh - 1;
    [NSLayoutConstraint activateConstraints:@[
        [panel.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [panel.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        width,
        [panel.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:16],
        [panel.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-16],
        [blur.topAnchor constraintEqualToAnchor:panel.topAnchor],
        [blur.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor],
        [blur.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor],
        [blur.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor],
        [panel.topAnchor constraintGreaterThanOrEqualToAnchor:safe.topAnchor constant:12],
        [panel.bottomAnchor constraintLessThanOrEqualToAnchor:safe.bottomAnchor constant:-12],
        [scroll.topAnchor constraintEqualToAnchor:panel.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor],
        fit,
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:pad],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-pad],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor constant:pad],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor constant:-pad],
    ]];
}

- (NSArray<id<UIFocusEnvironment>>*)preferredFocusEnvironments {
    return _cancelRow ? @[ _cancelRow ] : @[];
}

- (void)cancel {
    void (^onCancel)(void) = _onCancel;
    _onCancel = nil;
    [self dismissViewControllerAnimated:YES completion:nil];
    if (onCancel) {
        onCancel();
    }
}

#if TARGET_OS_TV
- (void)pressesBegan:(NSSet<UIPress*>*)presses withEvent:(UIPressesEvent*)event {
    for (UIPress* press in presses) {
        if (press.type == UIPressTypeMenu) {
            [self cancel];
            return;
        }
    }
    [super pressesBegan:presses withEvent:event];
}
#else
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self becomeFirstResponder];
}

- (BOOL)canBecomeFirstResponder {
    return YES;
}

- (NSArray<UIKeyCommand*>*)keyCommands {
    UIKeyCommand* escape = [UIKeyCommand keyCommandWithInput:UIKeyInputEscape modifierFlags:0 action:@selector(cancel)];
    UIKeyCommand* cmdPeriod = [UIKeyCommand keyCommandWithInput:@"." modifierFlags:UIKeyModifierCommand action:@selector(cancel)];
    return @[ escape, cmdPeriod ];
}
#endif

@end

@implementation GLLaunchViewController {
    // UI elements (built in code)
    UIView*                   _overlayView;
    UIActivityIndicatorView*  _spinner;
    UILabel*                  _statusLabel;
    UILabel*                  _detailLabel;
    UIButton*                 _connectButton;
    UIButton*                 _cancelButton;
    // Settings sits next to the action buttons (no navigation bar), and a
    // labelled Settings capsule takes Connect's place while nothing is set up.
    UIButton*                 _settingsButton;
    UIView*                   _content;     // hidden until the first state, so launch shows no lone gear
    UIButton*                 _setupButton;
#if TARGET_OS_TV
    BOOL                      _menuPressConsumed;
#endif
    BOOL                      _streamCancelled; // Back pressed on the stream's connecting screen
    BOOL                      _streamTakenOver; // another device took the stream over
    NSString*                 _pathHostAddress; // the host's LAN address the path was decided for
    BOOL                      _networkReconnect; // this attempt reconnects after a network change

    // Connection state
    TemporaryHost*            _selectedHost;
    NSOperationQueue*         _opQueue;
    BOOL                      _hasAppeared;
    StreamConfiguration*      _streamConfig;
    NSData*                   _clientCert;
    NSString*                 _uniqueId;
    UIViewController*         _pairAlert;   // GLPairingViewController
    GLConnectionState         _state;
    GLStreamingState          _streamingState;

    // Cancellation: each connection attempt bumps the generation. In-flight
    // background work bails out if the generation changes underneath it.
    BOOL                      _connecting;
    NSInteger                 _connectGeneration;
    NSInteger                 _pendingPairGen;

    // A question asked before streaming (another device streams, a Top Shelf
    // pick); dismissed if the connection is cancelled.
    UIAlertController*        _choiceAlert;
#if TARGET_OS_TV
    // A Top Shelf pick waiting for the connection.
    GLTopShelfLink*           _pendingLink;
#endif
}

#pragma mark - View Lifecycle

- (void)viewDidLoad {
    [super viewDidLoad];
//    self.view.backgroundColor = [UIColor blackColor];

    [CryptoManager generateKeyPairUsingSSL];
    _uniqueId = [IdManager getUniqueId];
    _clientCert = [CryptoManager readCertFromFile];

    _opQueue = [[NSOperationQueue alloc] init];

    [self buildOverlayUI];
    [self.navigationController setNavigationBarHidden:YES animated:NO];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(streamTakenOver:)
                                                 name:@"GameLinkStreamTakenOver"
                                               object:nil];

    // Back on the stream's connecting screen (StreamFrameViewController).
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(streamCancelled:)
                                                 name:@"GameLinkStreamCancelled"
                                               object:nil];

    // Connect to host when GameLink becomes active.
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(applicationDidBecomeActive:)
                                                 name: UIApplicationDidBecomeActiveNotification
                                               object: nil];
    
    // Track backgrounding so the stream reconnects (resumes) on return. The host
    // app is deliberately left running: the host decides what to do with an
    // abandoned session (GameLink Plan v2, phase 0).
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(applicationDidEnterBackground:)
                                                 name: UIApplicationDidEnterBackgroundNotification
                                               object: nil];

#if TARGET_OS_TV
    // Opened from a Top Shelf item (now, or while the view was loading).
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(takeTopShelfLink)
                                                 name: GLTopShelfLinkNotification
                                               object: nil];
    [self takeTopShelfLink];
#endif
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)streamCancelled:(NSNotification*)notification {
    _streamCancelled = YES;
}

- (void)streamTakenOver:(NSNotification*)notification {
    _streamTakenOver = YES;
}

#if TARGET_OS_TV
// Back (Menu on the Siri Remote, B on a controller) while connecting cancels,
// like the Cancel button; otherwise it leaves the app as usual. A press is
// consumed whole (began and ended), or tvOS leaves the app on its release.
- (void)pressesBegan:(NSSet<UIPress*>*)presses withEvent:(UIPressesEvent*)event {
    for (UIPress* press in presses) {
        if (press.type == UIPressTypeMenu && _connecting) {
            _menuPressConsumed = YES;
            [self cancelTapped];
            return;
        }
    }
    [super pressesBegan:presses withEvent:event];
}

- (void)pressesEnded:(NSSet<UIPress*>*)presses withEvent:(UIPressesEvent*)event {
    if (_menuPressConsumed) {
        for (UIPress* press in presses) {
            if (press.type == UIPressTypeMenu) {
                _menuPressConsumed = NO;
                return;
            }
        }
    }
    [super pressesEnded:presses withEvent:event];
}

- (void)pressesCancelled:(NSSet<UIPress*>*)presses withEvent:(UIPressesEvent*)event {
    _menuPressConsumed = NO;
    [super pressesCancelled:presses withEvent:event];
}
#endif

- (void)viewWillAppear:(BOOL)animated {
    Log(LOG_I, @"viewWillAppear");
    [super viewWillAppear:animated];
    [self.navigationController setNavigationBarHidden:YES animated:animated];

    // Returning from stream or settings is handled by viewWillAppear/settingsDidSave.
    // The host app keeps running; Connect resumes it.
    if (_streamingState == GLStreamingStateActive) {
        _streamingState = GLStreamingStateInactive;
        BOOL reconnect = [[GLStreamWatch shared] takeReconnectRequest];
        [[GLStreamWatch shared] stop];
        [[GLAwayVPN shared] disconnectSoon];
        if (reconnect && !_streamCancelled && !_streamTakenOver) {
            // The network changed under the stream: connect again over the new
            // one. The host kept the game running, so this resumes it.
            [self startConnectionAfterNetworkChange:YES];
            [self updateUI:GLStateConnecting status:@"Reconnecting…" detail:@"The network changed."];
        } else if (_streamCancelled) {
            _streamCancelled = NO;
            [self updateUI:GLStateError status:@"Connection Cancelled" detail:GL_PRESS @" Connect to try again."];
        } else if (_streamTakenOver) {
            _streamTakenOver = NO;
            [self updateUI:GLStateStreamEnded status:@"Taken Over"
                    detail:@"Another device is streaming now. " GL_PRESS @" Connect to stream here again."];
        } else {
            [self showStreamEndedState];
        }
#if TARGET_OS_TV
        // The host is still awake (it sleeps a while after the last client
        // leaves): show what is running now on the Top Shelf.
        [GLTopShelfBridge refreshAfterStreamEnded];
#endif
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    // The first connection starts when the app becomes active, but on the Mac
    // that can happen before this view exists: start it here then.
    if (!_hasAppeared) {
        _hasAppeared = YES;
        if (_streamingState == GLStreamingStateSuspended &&
            UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
            _streamingState = GLStreamingStateInactive;
            [self startConnection];
        }
    }
#if !TARGET_OS_TV
    [self becomeFirstResponder];
#endif

    // Ensure focus lands on the visible action button after the view appears.
    [self refreshPreferredFocus];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
}

#pragma mark - UI Construction

- (void)buildOverlayUI {
    _overlayView = [[UIView alloc] initWithFrame:self.view.bounds];
    _overlayView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_overlayView];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    _spinner.color = [UIColor whiteColor];
    _spinner.translatesAutoresizingMaskIntoConstraints = NO;

    _statusLabel = [[UILabel alloc] init];
    _statusLabel.textColor = GLColorText();
    _statusLabel.translatesAutoresizingMaskIntoConstraints = NO;

    _detailLabel = [[UILabel alloc] init];
    _detailLabel.textColor = GLColorSecondaryText();
    _detailLabel.font = GLFontBody();
    _detailLabel.numberOfLines = 3;
    _detailLabel.translatesAutoresizingMaskIntoConstraints = NO;

    [self buildCenteredOverlay];

    [_connectButton addTarget:self action:@selector(connectTapped) forControlEvents:UIControlEventPrimaryActionTriggered];
    [_cancelButton addTarget:self action:@selector(cancelTapped) forControlEvents:UIControlEventPrimaryActionTriggered];
    _connectButton.hidden = YES;
    _cancelButton.hidden = YES;
}

// The art, darkened; then GAMELINK, the state, what to do, and the buttons, all
// centred. Connect (or Cancel, or Settings while nothing is set up) and the
// round Settings button sit side by side.
- (void)buildCenteredOverlay {
    BOOL tv = GLStyleIsTV();
    GLBackdropView* backdrop = [[GLBackdropView alloc] initWithStyle:GLBackdropStyleDimmed];
    backdrop.frame = _overlayView.bounds;
    [_overlayView addSubview:backdrop];

    UILabel* brand = [[UILabel alloc] init];
    brand.text = @"GAMELINK";
    brand.font = GLFontEyebrow();
    brand.textColor = GLColorTertiaryText();

    _spinner.hidesWhenStopped = YES;
    _statusLabel.font = GLFontHero();
    _statusLabel.numberOfLines = 2;
    _statusLabel.textAlignment = NSTextAlignmentCenter;
    _detailLabel.textAlignment = NSTextAlignmentCenter;

    _connectButton = [GLButton pillWithTitle:@"Connect" symbol:@"play.fill"];
    _cancelButton = [GLButton pillWithTitle:@"Cancel" symbol:nil];
    _setupButton = [GLButton pillWithTitle:@"Settings" symbol:@"gearshape.fill"];
    _settingsButton = [GLButton circleWithSymbol:@"gearshape.fill" label:@"Settings"];
    _setupButton.hidden = YES;
    [_setupButton addTarget:self action:@selector(settingsTapped) forControlEvents:UIControlEventPrimaryActionTriggered];
    [_settingsButton addTarget:self action:@selector(settingsTapped) forControlEvents:UIControlEventPrimaryActionTriggered];

    UIStackView* buttons = [[UIStackView alloc] initWithArrangedSubviews:@[ _connectButton, _cancelButton, _setupButton, _settingsButton ]];
    buttons.spacing = tv ? 40 : 16;
    buttons.alignment = UIStackViewAlignmentCenter;

    UIStackView* content = [[UIStackView alloc] initWithArrangedSubviews:@[ brand, _spinner, _statusLabel, _detailLabel, buttons ]];
    content.axis = UILayoutConstraintAxisVertical;
    content.alignment = UIStackViewAlignmentCenter;
    content.spacing = tv ? 12 : 8;
    [content setCustomSpacing:(tv ? 20 : 12) afterView:brand];
    [content setCustomSpacing:(tv ? 28 : 16) afterView:_spinner];
    [content setCustomSpacing:(tv ? 60 : 28) afterView:_detailLabel];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    content.alpha = 0;
    _content = content;
    [_overlayView addSubview:content];

    UILayoutGuide* safe = _overlayView.safeAreaLayoutGuide;
    CGFloat margin = tv ? 0 : 20;
    [NSLayoutConstraint activateConstraints:@[
        [content.centerXAnchor constraintEqualToAnchor:_overlayView.centerXAnchor],
        [content.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        [content.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:margin],
        [content.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-margin],
        [content.topAnchor constraintGreaterThanOrEqualToAnchor:safe.topAnchor constant:margin],
        [_detailLabel.widthAnchor constraintLessThanOrEqualToConstant:(tv ? 1200 : 520)],
    ]];
}

- (void)updateUI:(GLConnectionState)state status:(NSString*)status detail:(NSString*)detail {
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_state = state;
        self->_statusLabel.text = status;
        self->_detailLabel.text = detail ?: @"";

        BOOL isConnecting = (state == GLStateConnecting);
        BOOL isError = (state == GLStateError);
        BOOL isUnconfigured = (state == GLStateUnconfigured);
        BOOL isStreamEnded = (state == GLStateStreamEnded);

        if (isConnecting) {
            [self->_spinner startAnimating];
        } else {
            [self->_spinner stopAnimating];
        }

        self->_cancelButton.hidden = !isConnecting;
        self->_connectButton.hidden = !(isError || isStreamEnded);
        // The labelled capsule only while host or app is missing.
        NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
        BOOL needsSetup = isUnconfigured && ([defaults stringForKey:kGLHostAddress].length == 0 ||
                                             [defaults stringForKey:kGLAppName].length == 0);
        self->_setupButton.hidden = !needsSetup;
        self->_settingsButton.hidden = needsSetup;

        if (self->_content.alpha == 0) {
            [UIView animateWithDuration:0.2 animations:^{ self->_content.alpha = 1; }];
        }
        [self refreshPreferredFocus];
    });
}

// Request the focus update from the navigation controller rather than self:
// -setNeedsFocusUpdate only works from the environment that currently holds focus.
- (void)refreshPreferredFocus {
    UIViewController* env = self.navigationController ?: self;
    [env setNeedsFocusUpdate];
    [env updateFocusIfNeeded];
}

- (NSArray<id<UIFocusEnvironment>> *)preferredFocusEnvironments {
    // Prefer the visible action button: Connect (error/ended) or Cancel (connecting),
    // falling back to the gear so focus is never left on nothing.
    if (!_connectButton.hidden) return @[ _connectButton ];
    if (!_cancelButton.hidden)  return @[ _cancelButton ];
    return @[ _setupButton.hidden ? _settingsButton : _setupButton ];
}

#if !TARGET_OS_TV
#pragma mark - Keyboard and menu bar (iPhone, iPad, Mac)

- (BOOL)canBecomeFirstResponder {
    return YES;
}

// Return connects, Escape (or Command-period) cancels connecting. Settings is
// Command-comma from the main menu (AppDelegate: the Mac's menu bar, the iPad's
// keyboard shortcuts), which calls showSettings:.
- (NSArray<UIKeyCommand*>*)keyCommands {
    NSMutableArray* commands = [NSMutableArray array];
    if (!_connectButton.hidden) {
        [commands addObject:[UIKeyCommand keyCommandWithInput:@"\r" modifierFlags:0 action:@selector(connectTapped)]];
    }
    if (_connecting) {
        [commands addObject:[UIKeyCommand keyCommandWithInput:UIKeyInputEscape modifierFlags:0 action:@selector(cancelTapped)]];
        [commands addObject:[UIKeyCommand keyCommandWithInput:@"." modifierFlags:UIKeyModifierCommand action:@selector(cancelTapped)]];
    }
    return commands;
}

- (void)showSettings:(id)sender {
    if (self.presentedViewController == nil && self.navigationController.topViewController == self) {
        [self settingsTapped];
    }
}

- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
    if (action == @selector(showSettings:)) {
        return self.presentedViewController == nil && self.navigationController.topViewController == self;
    }
    return [super canPerformAction:action withSender:sender];
}
#endif

- (void)showStreamEndedState {
    [self updateUI:GLStateStreamEnded status:@"Stream Ended" detail:GL_PRESS @" Connect to reconnect."];
}

#pragma mark - Connection Entry Point

- (void)startConnection {
    [self startConnectionAfterNetworkChange:NO];
}

- (void)startConnectionAfterNetworkChange:(BOOL)networkReconnect {
    // Invalidate any in-flight attempt and start a fresh generation.
    _connectGeneration++;
    NSInteger gen = _connectGeneration;
    _networkReconnect = networkReconnect;

    NSString* hostAddress = [[NSUserDefaults standardUserDefaults] stringForKey:kGLHostAddress];
    NSString* appName = [[NSUserDefaults standardUserDefaults] stringForKey:kGLAppName];

    if (hostAddress.length == 0 || appName.length == 0) {
        _connecting = NO;
        [self updateUI:GLStateUnconfigured status:@"Not Configured" detail:GL_PRESS @" Settings to set your host and app."];
        return;
    }

    _connecting = YES;
    [self updateUI:GLStateConnecting status:@"Connecting…" detail:hostAddress];
#if !TARGET_OS_TV
    // The Native size, for prepareStreamConfigForApp (off the main thread).
    GLNativeStreamSizeForWindow(self.view.window);
#endif
    GLPreSwitchDisplayMode();

    // A game launch left over from an attempt that never streamed must not
    // fire on this stream; a Top Shelf pick sets a new one below.
    [GLStreamMenuOverlay setPendingSteamLaunch:0 name:nil replace:NO];
    [GLStreamMenuOverlay setPendingSteamPage:0];

    // Find an existing saved host so we can reuse its certificate/MAC, or create a fresh one
    DataManager* dataMan = [[DataManager alloc] init];
    NSArray* savedHosts = [dataMan getHosts];
    TemporaryHost* host = nil;

    for (TemporaryHost* h in savedHosts) {
        if ([h.address isEqualToString:hostAddress] ||
            [h.localAddress isEqualToString:hostAddress] ||
            [h.externalAddress isEqualToString:hostAddress]) {
            host = h;
            break;
        }
    }

    if (host == nil) {
        host = [[TemporaryHost alloc] init];
        host.address = hostAddress;
    }

    host.activeAddress = hostAddress;
    _selectedHost = host;

    [self performConnectionSequence:host generation:gen];
}

- (void)performConnectionSequence:(TemporaryHost*)host generation:(NSInteger)gen {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        if (gen != self->_connectGeneration) return; // cancelled

        dispatch_async(dispatch_get_main_queue(), ^{
            if (gen == self->_connectGeneration) {
                self->_statusLabel.text = @"Connecting to server…";
            }
        });

        // Home network, VPN, or GameLink's own VPN first.
        NSString* pathError = nil;
        if (![self choosePathForHost:host generation:gen error:&pathError]) {
            if (pathError != nil) {
                [self showError:@"VPN Failed" detail:pathError generation:gen];
            }
            return;
        }

        BOOL didSendWOL = false;
        NSString* error = @"";
        DiscoveryWorker* worker = [[DiscoveryWorker alloc] initWithHost:host uniqueId:@"main"];

        if (host.mac != nil && ![host.mac isEqualToString:@"00:00:00:00:00:00"]) {
            [WakeOnLanManager wakeHost:host];
            didSendWOL = true;
        }

        for (int i = 0, count = didSendWOL ? 30 : 1; i < count; i++) {
            if (gen != self->_connectGeneration) return; // cancelled
            if ([worker discoverHostWithError:&error]) break;
            sleep(1);
        }

        if (gen != self->_connectGeneration) return; // cancelled

        if (host.state != StateOnline) {
            [self showError:@"Connection Failed" detail:error generation:gen];
            return;
        }

        if (host.pairState == PairStatePaired) {
            [self fetchAppListAndLaunch:host generation:gen];
        } else {
            HttpManager* hMan = [[HttpManager alloc] initWithHost:host];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (gen != self->_connectGeneration) return; // cancelled before pairing
                self->_pendingPairGen = gen;
                PairManager* pMan = [[PairManager alloc] initWithManager:hMan clientCert:self->_clientCert callback:self];
                [self->_opQueue addOperation:pMan];
            });
        }
    });
}

// Decides how this connection reaches the host and records it for every layer
// (GLNetworkPath current): at home only over Wi-Fi/Ethernet; away over a VPN
// already up, or over GameLink's own VPN, started here. Runs on the connect
// queue. NO (with an error, or none when cancelled) stops the attempt.
- (BOOL)choosePathForHost:(TemporaryHost*)host generation:(NSInteger)gen error:(NSString**)error {
    NSString* lanAddress = host.localAddress;
    if ([GLNetworkPath ipv4FromAddressString:lanAddress] == 0) {
        lanAddress = host.address; // typed as an IP address, or not known yet
    }

    GLNetworkPath* path = [GLNetworkPath pathToHost:lanAddress];
    // Just unlocked or woken: Wi-Fi may still be joining. Give it a moment
    // before deciding we're away.
    for (int i = 0; i < 6 && path.kind == GLNetworkPathNone; i++) {
        [NSThread sleepForTimeInterval:0.5];
        if (gen != _connectGeneration) return NO;
        path = [GLNetworkPath pathToHost:lanAddress];
    }

    if (path.kind == GLNetworkPathVPN) {
        // Possibly GameLink's own, still up from the last stream: keep it.
        [[GLAwayVPN shared] cancelPendingDisconnect];
    }
    else if (path.kind == GLNetworkPathNone && [GLAwayVPN isSupported]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gen == self->_connectGeneration) {
                self->_statusLabel.text = @"Connecting VPN…";
            }
        });
        NSString* vpnError = nil;
        BOOL connected = [[GLAwayVPN shared] connectAndWait:20 error:&vpnError];
        if (gen != _connectGeneration) {
            [[GLAwayVPN shared] disconnectSoon];
            return NO;
        }
        if (!connected) {
            if ([GLAwayVPN shared].state == GLAwayVPNStateNotSetUp) {
                // No away VPN: try anyway, as before (the error says why if it fails).
                Log(LOG_I, @"Network path: not on the home network and no away VPN set up");
                [GLNetworkPath setCurrent:path];
                return YES;
            }
            if (error) *error = vpnError;
            return NO;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gen == self->_connectGeneration) {
                self->_statusLabel.text = @"Connecting to server…";
            }
        });
        path = [GLNetworkPath pathToHost:lanAddress];
        if (path.kind != GLNetworkPathVPN) {
            // Up, though its routes don't name the host's subnet (a full
            // tunnel): still a VPN for packet size and bitrate.
            path = [GLNetworkPath pathOfKind:GLNetworkPathVPN];
        }
    }

    if (path.kind == GLNetworkPathHome && [GLAwayVPN shared].startedByUs) {
        // Back home: GameLink's VPN isn't needed any more.
        [[GLAwayVPN shared] disconnect];
    }

    Log(LOG_I, @"Network path to %@: %@", lanAddress, path);
    [GLNetworkPath setCurrent:path];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gen == self->_connectGeneration) {
            self->_pathHostAddress = lanAddress;
        }
    });
    return YES;
}

- (void)fetchAppListAndLaunch:(TemporaryHost*)host generation:(NSInteger)gen {
    if (gen != _connectGeneration) return; // cancelled

    dispatch_async(dispatch_get_main_queue(), ^{
        if (gen == self->_connectGeneration) {
            self->_statusLabel.text = @"Loading app list…";
        }
    });

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        if (gen != self->_connectGeneration) return; // cancelled

        AppListResponse* appListResp = [ConnectionHelper getAppListForHost:host];

        if (gen != self->_connectGeneration) return; // cancelled during fetch

        if (![appListResp isStatusOk] || [appListResp getAppList] == nil) {
            [self showError:@"App List Failed" detail:appListResp.statusMessage generation:gen];
            return;
        }

        NSString* targetName = [[NSUserDefaults standardUserDefaults] stringForKey:kGLAppName];
        TemporaryApp* targetApp = nil;
        TemporaryApp* runningApp = nil;

        for (TemporaryApp* app in [appListResp getAppList]) {
            app.host = host;
            if ([app.id isEqualToString:host.currentGame]) {
                runningApp = app;
            }
            if ([app.name caseInsensitiveCompare:targetName] == NSOrderedSame) {
                targetApp = app;
            }
        }

        if (targetApp == nil) {
            [self showError:@"App Not Found"
                     detail:[NSString stringWithFormat:@"Could not find \"%@\" on the host. Check the app name in Settings.", targetName]
                 generation:gen];
            return;
        }

        // Resume target app if it's running; otherwise launch fresh
        TemporaryApp* appToStream = (runningApp != nil && [runningApp.id isEqualToString:targetApp.id]) ? runningApp : targetApp;

        [self prepareStreamConfigForApp:appToStream];

#if TARGET_OS_TV
        // Keep the Top Shelf extension able to reach this host.
        [GLTopShelfBridge publishHost:host];
#endif

        dispatch_async(dispatch_get_main_queue(), ^{
            if (gen != self->_connectGeneration) return; // cancelled just before launch
            void (^startStream)(void) = ^{
                if (gen != self->_connectGeneration) return; // cancelled while asking
                self->_connecting = NO;
                self->_streamingState = GLStreamingStateActive;
                [[GLStreamWatch shared] startWithHostAddress:self->_pathHostAddress path:[GLNetworkPath current]];
                [self performSegueWithIdentifier:@"createStreamFrame" sender:nil];
            };
#if TARGET_OS_TV
            GLTopShelfLink* link = self->_pendingLink;
            self->_pendingLink = nil;
            [self checkOtherStreamsWithGeneration:gen then:^{
                [self resolveTopShelfLink:link generation:gen then:startStream];
            }];
#else
            [self checkOtherStreamsWithGeneration:gen then:startStream];
#endif
        });
    });
}

#pragma mark - Stream Configuration

- (void)prepareStreamConfigForApp:(TemporaryApp*)app {
    _streamConfig = [[StreamConfiguration alloc] init];
    _streamConfig.host = app.host.activeAddress;
    _streamConfig.httpsPort = app.host.httpsPort;
    _streamConfig.appID = app.id;
    _streamConfig.appName = app.name;
    _streamConfig.serverCert = app.host.serverCert;
    // Back after a network change: the host is mid-session, so it must not
    // restart Big Picture (and play its startup movie) for the new stream.
    _streamConfig.gameLinkDirectLaunch = _networkReconnect;

    DataManager* dataMan = [[DataManager alloc] init];
    TemporarySettings* settings = [dataMan getSettings];

    // User-facing values come from NSUserDefaults (durable on tvOS); the rest use
    // the Core Data defaults.
    NSUserDefaults* d = [NSUserDefaults standardUserDefaults];
    NSInteger savedWidth  = [d integerForKey:kGLWidth]  ?: [settings.width intValue];
    NSInteger savedHeight = [d integerForKey:kGLHeight] ?: [settings.height intValue];
#if TARGET_OS_TV
    CGSize native = CGSizeZero;
#else
    CGSize native = GLLastNativeStreamSize();
#endif
    CGSize size = GLResolutionStreamSize([d stringForKey:kGLResolution], savedWidth, savedHeight, native);
    NSInteger width  = (NSInteger)size.width;
    NSInteger height = (NSInteger)size.height;
    NSInteger fps    = [d integerForKey:kGLFramerate] ?: [settings.framerate intValue];
    NSInteger bitrate = [d integerForKey:kGLBitrate]  ?: [settings.bitrate intValue];
    if (fps == 0)     fps = 60;
    if (bitrate == 0) bitrate = 10000;

    _streamConfig.frameRate = (int)fps;
    if (_streamConfig.frameRate > (int)[UIScreen mainScreen].maximumFramesPerSecond) {
        _streamConfig.frameRate = (int)[UIScreen mainScreen].maximumFramesPerSecond;
    }
    _streamConfig.height = (int)height;
    _streamConfig.width = (int)width;
    _streamConfig.bitRate = (int)bitrate;
    Log(LOG_I, @"Stream size %ldx%ld (%@), %ld kbps", (long)width, (long)height, [d stringForKey:kGLResolution] ?: @"saved size", (long)bitrate);
    if ([GLNetworkPath current].kind == GLNetworkPathVPN) {
        NSInteger away = [d integerForKey:kGLAwayBitrate] ?: kGLAwayBitrateDefault;
        _streamConfig.bitRate = (int)MIN(bitrate, away);
    }

    // Remaining settings come from NSUserDefaults (durable on tvOS), falling back
    // to the Core Data defaults.
    NSInteger audioConfig = [d objectForKey:kGLAudioConfig] ? [d integerForKey:kGLAudioConfig] : [settings.audioConfig integerValue];
    if (audioConfig == 0) audioConfig = 2;
    NSInteger preferredCodec = [d objectForKey:kGLPreferredCodec] ? [d integerForKey:kGLPreferredCodec] : settings.preferredCodec;
    BOOL enableHdr = [d objectForKey:kGLEnableHdr] ? [d boolForKey:kGLEnableHdr] : settings.enableHdr;

    _streamConfig.optimizeGameSettings = [d objectForKey:kGLOptimizeGames] ? [d boolForKey:kGLOptimizeGames] : settings.optimizeGames;
    _streamConfig.playAudioOnPC = [d objectForKey:kGLPlayAudioOnPC] ? [d boolForKey:kGLPlayAudioOnPC] : settings.playAudioOnPC;
    _streamConfig.useFramePacing = [d objectForKey:kGLUseFramePacing] ? [d boolForKey:kGLUseFramePacing] : settings.useFramePacing;
    _streamConfig.swapABXYButtons = [d objectForKey:kGLSwapABXY] ? [d boolForKey:kGLSwapABXY] : settings.swapABXYButtons;
    _streamConfig.multiController = [d objectForKey:kGLMultiController] ? [d boolForKey:kGLMultiController] : YES;
    _streamConfig.gamepadMask = [ControllerSupport getConnectedGamepadMask:_streamConfig];

    int physicalChannels = (int)[AVAudioSession sharedInstance].maximumOutputNumberOfChannels;
    int channels = MIN((int)audioConfig, physicalChannels);
    if (channels >= 8) {
        _streamConfig.audioConfiguration = AUDIO_CONFIGURATION_71_SURROUND;
    } else if (channels >= 6) {
        _streamConfig.audioConfiguration = AUDIO_CONFIGURATION_51_SURROUND;
    } else {
        _streamConfig.audioConfiguration = AUDIO_CONFIGURATION_STEREO;
    }

    _streamConfig.serverCodecModeSupport = app.host.serverCodecModeSupport;

    switch (preferredCodec) {
        case CODEC_PREF_AV1:
#if defined(__IPHONE_16_0)
            if (VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)) {
                _streamConfig.supportedVideoFormats |= VIDEO_FORMAT_AV1_MAIN8;
            }
#endif
            // Fall-through
        case CODEC_PREF_AUTO:
        case CODEC_PREF_HEVC:
            if (VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)) {
                _streamConfig.supportedVideoFormats |= VIDEO_FORMAT_H265;
            }
            // Fall-through
        case CODEC_PREF_H264:
            _streamConfig.supportedVideoFormats |= VIDEO_FORMAT_H264;
            break;
    }

    if (VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC) &&
        (_streamConfig.width > 4096 || _streamConfig.height > 4096 || enableHdr)) {
        _streamConfig.supportedVideoFormats |= VIDEO_FORMAT_H265;
        if (enableHdr && (AVPlayer.availableHDRModes & AVPlayerHDRModeHDR10)) {
            _streamConfig.supportedVideoFormats |= VIDEO_FORMAT_H265_MAIN10;
        }
    }
}

#pragma mark - Segue

- (void)prepareForSegue:(UIStoryboardSegue*)segue sender:(id)sender {
    if ([segue.destinationViewController isKindOfClass:[StreamFrameViewController class]]) {
        StreamFrameViewController* streamVC = segue.destinationViewController;
        streamVC.streamConfig = _streamConfig;
    }
}

#pragma mark - Backgrounding

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    if (_streamingState != GLStreamingStateSuspended) return;
    // Once per return: on the Mac the app becomes active every time its window
    // is clicked, which must not restart the connection.
    _streamingState = GLStreamingStateInactive;

    Log(LOG_I, @"GameLink activating -- starting connection");
    [self startConnection];
}

// This fires when the home button is pressed. The stream view controller tears
// the stream down itself; here we only remember to reconnect on return. The host
// app is left running, so the reconnect resumes it instead of relaunching.
- (void)applicationDidEnterBackground:(NSNotification *)notification {
    // Leaving the app ends the stream: GameLink's VPN goes with it (it comes
    // back with the reconnect on return, if still needed).
    [[GLStreamWatch shared] stop];
    [[GLAwayVPN shared] disconnect];

    // If we're mid-connect (not yet streaming), cancel it and reconnect when we
    // come back to the foreground.
    if (_connecting) {
        Log(LOG_I, @"GameLink backgrounded while connecting -- cancelling");
        [self cancelInFlightConnection];
        _streamingState = GLStreamingStateSuspended; // applicationDidBecomeActive re-connects
        return;
    }

    if (_streamingState != GLStreamingStateActive || _streamConfig == nil) {
        return;
    }

    Log(LOG_I, @"GameLink backgrounded -- leaving host app running, will resume on return");
    _streamingState = GLStreamingStateSuspended;
#if TARGET_OS_TV
    // Home pressed mid-game ends the stream, and the home screen with this
    // app's Top Shelf row is next. The host is awake for a little longer.
    [GLTopShelfBridge refreshAfterStreamEnded];
#endif
}

#pragma mark - Questions before streaming

- (void)showChoice:(UIAlertController*)alert {
    _choiceAlert = alert;
    [self presentViewController:alert animated:YES completion:nil];
}

- (UIAlertAction*)choiceAction:(NSString*)title style:(UIAlertActionStyle)style handler:(void (^)(void))handler {
    return [UIAlertAction actionWithTitle:title style:style handler:^(UIAlertAction* action) {
        self->_choiceAlert = nil;
        handler();
    }];
}

- (void)streamDeclinedWithGeneration:(NSInteger)gen {
    if (gen != _connectGeneration) return;
    _connecting = NO;
    GLResetDisplayMode();
    [self updateUI:GLStateStreamEnded status:@"Not Started" detail:GL_PRESS @" Connect to stream."];
}

// Another device already streaming from the host: a second stream joins it
// (the host's one display, at the first device's resolution and HDR) and the
// two devices' controllers get in each other's way. Ask first: Take Over (the
// host ends the other stream; the game stays open and the display follows this
// device), Stream Here Too, or Cancel. Hosts that do not say who streams (no
// status permission, older host, no answer) just stream.
- (void)checkOtherStreamsWithGeneration:(NSInteger)gen then:(void (^)(void))startStream {
    GLHostActionsClient* client = [[GLHostActionsClient alloc] initWithStreamConfig:_streamConfig];
    [client fetchCapabilities:^(GLHostCapabilities* caps, NSString* error) {
        if (gen != self->_connectGeneration) return;
        if (![caps allows:GLHostActionStatus]) {
            startStream();
            return;
        }
        BOOL canTakeOver = [caps allows:GLHostActionTakeOver];
        [client fetchStatus:^(GLHostStatus* status, NSString* statusError) {
            if (gen != self->_connectGeneration) return;
            NSArray<NSString*>* others = [[NSOrderedSet orderedSetWithArray:status.clients ?: @[]] array];
            if (others.count > 0) {
                [self askAboutOtherStreams:others canTakeOver:canTakeOver client:client generation:gen then:startStream];
            } else if (status.ownStreams > 0 && canTakeOver) {
                // This device's own stream is still counted (it was cut off, not
                // ended): end it, so the new one gets its own display setup.
                Log(LOG_I, @"Ending this device's lingering stream before streaming");
                [self takeOverWithClient:client generation:gen then:startStream];
            } else {
                startStream();
            }
        }];
    }];
}

- (void)takeOverWithClient:(GLHostActionsClient*)client generation:(NSInteger)gen then:(void (^)(void))startStream {
    [client runAction:GLHostActionTakeOver completion:^(GLHostActionResult* result, NSString* error) {
        if (gen != self->_connectGeneration) return;
        if (result == nil) {
            [self showError:@"Could Not Take Over" detail:error ?: @"The host did not end the other stream." generation:gen];
            return;
        }
        Log(LOG_I, @"Take over: %@", result.result);
        startStream();
    }];
}

- (void)askAboutOtherStreams:(NSArray<NSString*>*)others canTakeOver:(BOOL)canTakeOver client:(nullable GLHostActionsClient*)client
                  generation:(NSInteger)gen then:(void (^)(void))startStream {
    NSString* who = others.count == 1 ? [NSString stringWithFormat:@"“%@” is", others.firstObject]
                                      : [NSString stringWithFormat:@"“%@” are", [others componentsJoinedByString:@"” and “"]];
    NSString* message = canTakeOver
        ? [NSString stringWithFormat:@"%@ streaming from the host. Take Over ends that stream and continues here; the game keeps "
                                      "running. Streaming here too shares its screen and controllers, so neither works well.", who]
        : [NSString stringWithFormat:@"%@ streaming from the host. Streaming here too shares that screen "
                                      "and its controllers, so neither works well.", who];
    UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"Already Streaming"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction* preferred = nil;
    if (canTakeOver && client != nil) {
        preferred = [self choiceAction:@"Take Over" style:UIAlertActionStyleDefault handler:^{
            if (gen != self->_connectGeneration) return;
            self->_statusLabel.text = @"Taking Over…";
            [self takeOverWithClient:client generation:gen then:startStream];
        }];
        [alert addAction:preferred];
    }
    [alert addAction:[self choiceAction:@"Stream Here Too" style:UIAlertActionStyleDestructive handler:startStream]];
    UIAlertAction* cancel = [self choiceAction:@"Cancel" style:UIAlertActionStyleCancel handler:^{
        [self streamDeclinedWithGeneration:gen];
    }];
    [alert addAction:cancel];
    alert.preferredAction = preferred ?: cancel;
    [self showChoice:alert];
}

#pragma mark - Top Shelf

#if TARGET_OS_TV

// Takes the link a Top Shelf item opened the app with. The connection it needs
// starts when the app becomes active (or now, if it already is); the link is
// acted on once the host is online and paired.
- (void)takeTopShelfLink {
    GLTopShelfLink* link = [GLTopShelfBridge takePendingLink];
    if (link == nil) {
        return;
    }
    _pendingLink = link;

    if (self.isViewLoaded && self.view.window != nil &&
        UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
        _streamingState = GLStreamingStateInactive;
        [self startConnection];
    } else {
        _streamingState = GLStreamingStateSuspended; // applicationDidBecomeActive connects
    }
}

// Decides what a Top Shelf pick means once the host answers:
// - the game that is running: just stream (continue it);
// - another game with nothing running: stream, then launch it;
// - another game while a different one runs: ask, since replacing quits it;
// - the host lacks the steam feature or this device the permission: say so,
//   and offer the plain stream.
- (void)resolveTopShelfLink:(GLTopShelfLink*)link generation:(NSInteger)gen then:(void (^)(void))startStream {
    if (link == nil) {
        startStream();
        return;
    }
    GLHostActionsClient* client = [[GLHostActionsClient alloc] initWithStreamConfig:_streamConfig];
    NSString* name = [GLTopShelfBridge cachedNameForAppId:link.appId] ?: @"the game";
    _statusLabel.text = link.kind == GLTopShelfLinkGame ? [NSString stringWithFormat:@"Checking %@…", name] : @"Connecting…";

    [client fetchCapabilities:^(GLHostCapabilities* caps, NSString* error) {
        if (gen != self->_connectGeneration) return;

        if (link.kind == GLTopShelfLinkDetails) {
            // More Info: Big Picture with the game's page, nothing started.
            if ([caps allowsSteamLibrary]) {
                [GLStreamMenuOverlay setPendingSteamPage:link.appId];
                // The host then skips its Big Picture restart (and the window
                // flash), which would otherwise swallow the page request.
                self->_streamConfig.gameLinkDirectLaunch = YES;
            }
            startStream();
            return;
        }

        if (link.kind == GLTopShelfLinkOpen) {
            // The row showed "Open GameLink": say why, if it is still so.
            NSString* missing = caps == nil ? nil
                              : !caps.steamEnabled ? GLTopShelfMissingSteam
                              : ![caps allowsSteamLibrary] ? GLTopShelfMissingPermission : nil;
            if (missing == nil) {
                startStream();
                return;
            }
            UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"Games Not on the Top Shelf"
                                                                           message:[GLTopShelfLink explanationForMissing:missing]
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[self choiceAction:@"Continue" style:UIAlertActionStyleDefault handler:startStream]];
            [self showChoice:alert];
            return;
        }

        NSString* problem = nil;
        if (caps == nil) {
            problem = error ?: @"The host did not say what it offers.";
        } else if (!caps.steamEnabled) {
            problem = [GLTopShelfLink explanationForMissing:GLTopShelfMissingSteam];
        } else if (![caps allowsSteamLaunch]) {
            problem = @"This device may not start games. Give it steam_launch in gamelink_permissions.json on the host.";
        }
        if (problem != nil) {
            UIAlertController* alert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Cannot Start %@", name]
                                                                           message:problem
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[self choiceAction:@"Open Big Picture" style:UIAlertActionStyleDefault handler:startStream]];
            [alert addAction:[self choiceAction:@"Cancel" style:UIAlertActionStyleCancel handler:^{
                [self streamDeclinedWithGeneration:gen];
            }]];
            [self showChoice:alert];
            return;
        }

        if (![caps allows:GLHostActionStatus]) {
            // Cannot see what runs: try the launch; the host refuses with 409
            // if another game runs, and the banner says so.
            [GLStreamMenuOverlay setPendingSteamLaunch:link.appId name:name replace:NO];
            self->_streamConfig.gameLinkDirectLaunch = YES; // no Big Picture restart first
            startStream();
            return;
        }

        [client fetchStatus:^(GLHostStatus* status, NSString* statusError) {
            if (gen != self->_connectGeneration) return;
            if (status != nil && status.steamAppId == link.appId) {
                startStream(); // continue the running game
                return;
            }
            BOOL otherRunning = status != nil && (status.steamAppId != 0 || (status.gameRunning && status.gameName.length > 0));
            if (!otherRunning) {
                [GLStreamMenuOverlay setPendingSteamLaunch:link.appId name:name replace:NO];
                self->_streamConfig.gameLinkDirectLaunch = YES; // no Big Picture restart first
                startStream();
                return;
            }

            NSString* other = status.gameName.length > 0 ? status.gameName : @"Another game";
            UIAlertController* alert = [UIAlertController
                alertControllerWithTitle:[NSString stringWithFormat:@"%@ Is Running", other]
                                 message:[caps allows:GLHostActionQuitGame]
                                         ? [NSString stringWithFormat:@"Starting %@ quits %@. Anything not saved in it is lost.", name, other]
                                         : [NSString stringWithFormat:@"This device may not quit games (quit_game), so %@ cannot be started while %@ runs.", name, other]
                          preferredStyle:UIAlertControllerStyleAlert];
            if ([caps allows:GLHostActionQuitGame]) {
                [alert addAction:[self choiceAction:[NSString stringWithFormat:@"Quit and Start %@", name]
                                              style:UIAlertActionStyleDestructive handler:^{
                    [GLStreamMenuOverlay setPendingSteamLaunch:link.appId name:name replace:YES];
                    self->_streamConfig.gameLinkDirectLaunch = YES; // no Big Picture restart first
                    startStream();
                }]];
            }
            [alert addAction:[self choiceAction:[NSString stringWithFormat:@"Continue %@", other]
                                          style:UIAlertActionStyleDefault handler:startStream]];
            [alert addAction:[self choiceAction:@"Cancel" style:UIAlertActionStyleCancel handler:^{
                [self streamDeclinedWithGeneration:gen];
            }]];
            [self showChoice:alert];
        }];
    }];
}

#endif

#pragma mark - Error Helpers

- (void)showError:(NSString*)title detail:(NSString*)detail generation:(NSInteger)gen {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gen != self->_connectGeneration) return; // superseded/cancelled
        self->_connecting = NO;
        [[GLAwayVPN shared] disconnectSoon];
        GLResetDisplayMode();
        [self updateUI:GLStateError status:title detail:detail];
    });
}

#pragma mark - Cancellation

// Stop any in-flight connection work. Bumping the generation makes the
// background stages bail; also cancel pairing and dismiss the pairing alert.
- (void)cancelInFlightConnection {
    _connectGeneration++;
    _connecting = NO;
    [[GLAwayVPN shared] disconnectSoon];
    GLResetDisplayMode();
    [_opQueue cancelAllOperations];
    if (_choiceAlert) {
        [_choiceAlert dismissViewControllerAnimated:NO completion:nil];
        _choiceAlert = nil;
    }
    if (_pairAlert) {
        [_pairAlert dismissViewControllerAnimated:NO completion:nil];
        _pairAlert = nil;
    }
}

- (void)cancelTapped {
    if (!_connecting) {
        return;
    }
    [self cancelInFlightConnection];
    [self updateUI:GLStateError status:@"Connection Cancelled" detail:GL_PRESS @" Connect to try again."];
}

#pragma mark - Button Actions

- (void)connectTapped {
    [self startConnection];
}

- (void)settingsTapped {
    GLSettingsViewController* settingsVC = [[GLSettingsViewController alloc] init];
    settingsVC.delegate = self;
    UINavigationController* navVC = [[UINavigationController alloc] initWithRootViewController:settingsVC];
    navVC.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:navVC animated:YES completion:nil];
}

#pragma mark - GLSettingsDelegate

- (void)settingsDidSave {
    [self startConnection];
}

#pragma mark - PairCallback

- (void)startPairing:(NSString*)PIN {
    dispatch_sync(dispatch_get_main_queue(), ^{
        if (_pendingPairGen != _connectGeneration) return; // cancelled
        void (^cancelled)(void) = ^{
            self->_pairAlert = nil;
            [self cancelInFlightConnection]; // stops the pairing request too
            [self updateUI:GLStateUnconfigured status:@"Pairing Cancelled" detail:@""];
        };
        _pairAlert = [[GLPairingViewController alloc] initWithPIN:PIN onCancel:cancelled];
        [self presentViewController:_pairAlert animated:YES completion:nil];
    });
}

- (void)pairSuccessful:(NSData*)serverCert {
    NSInteger gen = _pendingPairGen;
    if (gen != _connectGeneration) return; // cancelled

    // Persist the server cert immediately (on background thread, before main queue dispatch).
    self->_selectedHost.serverCert = serverCert;
    DataManager* dataMan = [[DataManager alloc] init];
    [dataMan updateHost:self->_selectedHost];

    dispatch_async(dispatch_get_main_queue(), ^{
        if (gen != self->_connectGeneration) return; // cancelled
        UIViewController* alert = self->_pairAlert;
        self->_pairAlert = nil;
        // Wait for the alert dismiss animation to finish before pushing the stream view,
        // otherwise performSegueWithIdentifier: fails while a VC is still being presented.
        if (alert) {
            [alert dismissViewControllerAnimated:YES completion:^{
                [self fetchAppListAndLaunch:self->_selectedHost generation:gen];
            }];
        } else {
            [self fetchAppListAndLaunch:self->_selectedHost generation:gen];
        }
    });
}

- (void)pairFailed:(NSString*)message {
    NSInteger gen = _pendingPairGen;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gen != self->_connectGeneration) return; // cancelled
        UIViewController* alert = self->_pairAlert;
        self->_pairAlert = nil;
        if (alert) {
            [alert dismissViewControllerAnimated:YES completion:^{
                [self showError:@"Pairing Failed" detail:message generation:gen];
            }];
        } else {
            [self showError:@"Pairing Failed" detail:message generation:gen];
        }
    });
}

- (void)alreadyPaired {
    NSInteger gen = _pendingPairGen;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gen != self->_connectGeneration) return; // cancelled
        UIViewController* alert = self->_pairAlert;
        self->_pairAlert = nil;
        if (alert) {
            [alert dismissViewControllerAnimated:YES completion:^{
                [self fetchAppListAndLaunch:self->_selectedHost generation:gen];
            }];
        } else {
            [self fetchAppListAndLaunch:self->_selectedHost generation:gen];
        }
    });
}

@end
