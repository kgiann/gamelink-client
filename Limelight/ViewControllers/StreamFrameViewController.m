//
//  StreamFrameViewController.m
//  Moonlight
//
//  Created by Diego Waxemberg on 1/18/14.
//  Copyright (c) 2015 Moonlight Stream. All rights reserved.
//

#import "StreamFrameViewController.h"
#import "VideoDecoderRenderer.h"
#import "StreamManager.h"
#import "ControllerSupport.h"
#import "DataManager.h"
#import "StreamMenuOverlay.h"
#import "GLMouseMode.h"
#import "GLKeyboardOverlay.h"
#import "GLStyle.h"
#import "GLHostActionsClient.h"
#import "GLStreamWatch.h"

#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <Limelight.h>

#if TARGET_OS_TV
#import <AVFoundation/AVDisplayCriteria.h>
#import <AVKit/AVDisplayManager.h>
#import <AVKit/UIWindow.h>
#endif

#if !TARGET_OS_MACCATALYST
@interface AVDisplayCriteria()
@property(readonly) int videoDynamicRange;
@property(readonly, nonatomic) float refreshRate;
- (id)initWithRefreshRate:(float)arg1 videoDynamicRange:(int)arg2;
@end
#endif

@interface StreamFrameViewController () <StreamMenuOverlayDelegate>
@end

@implementation StreamFrameViewController {
    ControllerSupport *_controllerSupport;
    id<StreamMenuOverlay> _menuOverlay; // GameLink in-stream menu; nil in the Moonlight targets
    GLMouseMode *_mouseMode;            // GameLink mouse mode; nil in the Moonlight targets
    BOOL _hostMouseModeOn;              // what the host was last told
    RemoteNavInput* _remoteNav;         // GameLink tvOS: the Siri Remote as a gamepad
    GLKeyboardOverlay* _keyboardOverlay; // GameLink tvOS: the compact on-screen keyboard
    StreamManager *_streamMan;
    TemporarySettings *_settings;
    NSTimer *_inactivityTimer;
    NSTimer *_statsUpdateTimer;
    UITapGestureRecognizer *_menuTapGestureRecognizer;
    UITapGestureRecognizer *_menuDoubleTapGestureRecognizer;
    UITapGestureRecognizer *_playPauseTapGestureRecognizer;
    UILongPressGestureRecognizer *_playPauseLongPressGestureRecognizer;
    NSTimeInterval _playPauseHoldTime;  // remote: holding Play/Pause this long opens the menu
    NSUInteger _playPausePress;         // counts presses, so a stale hold timer does nothing
    BOOL _playPauseConsumed;            // this press already did its job
    UITextView *_overlayView;
    UILabel *_stageLabel;
    UILabel *_stageDetailLabel;  // the connection stage under "Starting X…"
    UIView *_connectingView;     // GAMELINK, spinner, stage, as on the launch screen
    BOOL _streamStarted;
    UILabel *_tipLabel;
    UIActivityIndicatorView *_spinner;
    UIView *_backgroundImageView;
    StreamView *_streamView;
    UIScrollView *_scrollView;
    CGSize _laidOutSize;  // the view size the stream view was last fitted to
    BOOL _userIsInteracting;
    CGSize _keyboardSize;
    
#if !TARGET_OS_TV
    UIScreenEdgePanGestureRecognizer *_exitSwipeRecognizer;
    UIButton *_cancelButton;     // while connecting (touch and pointer)
#endif
}

// Back on tvOS, Cancel or Escape on iPhone, iPad and Mac, while connecting.
- (void)cancelConnecting {
    Log(LOG_I, @"Back pressed while connecting -- cancelling");
    if (!_streamStarted) {
        [_streamMan rememberKeyForReconnect];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:@"GameLinkStreamCancelled" object:self];
    [self returnToMainFrame];
}

#if TARGET_OS_TV
- (void)controllerPauseButtonPressed:(id)sender {
    // Menu on the Siri Remote (or B with the focus engine on): back out of the menu.
    if (_keyboardOverlay.isShown) {
        [self hideKeyboardOverlay];
    }
    else if (_menuOverlay.isOpen) {
        [_menuOverlay cancel];
    }
    else if (!_streamStarted || _menuOverlay.launchCoverShown) {
        // Still connecting, or the "Starting X" cover is up: Back leaves.
        [self cancelConnecting];
    }
    else {
        // The remote as a gamepad: Menu/Back is B. (This recognizer must stay
        // on: an unhandled Menu press makes tvOS leave the stream.)
        [_remoteNav menuTapped];
    }
}

// Controllers drive UIKit (B = Back) while connecting, under the launch cover
// and while the menu is open; otherwise they only go to the host.
- (void)updateControllerUserInteraction {
    self.controllerUserInteractionEnabled = _menuOverlay.isOpen || !_streamStarted || _menuOverlay.launchCoverShown ||
                                            _keyboardOverlay.isShown;
}

#pragma mark Keyboard overlay (GameLink tvOS)

// The stream menu's Keyboard row: a compact keyboard over the stream, driven by
// the focus engine like the menu, so controllers and the remote stop going to
// the host meanwhile.
- (void)showKeyboardOverlay {
    if (_keyboardOverlay == nil) {
        _keyboardOverlay = [[GLKeyboardOverlay alloc] initWithHostView:self.view];
        __weak StreamFrameViewController* weakSelf = self;
        _keyboardOverlay.onHide = ^{
            [weakSelf keyboardOverlayDidHide];
        };
        _keyboardOverlay.onSystemKeyboard = ^{
            StreamFrameViewController* strongSelf = weakSelf;
            [strongSelf keyboardOverlayDidHide];
            // tvOS's own keyboard: full screen, but an iPhone nearby can type into it
            [strongSelf->_streamView toggleKeyboard];
        };
    }
    if (_keyboardOverlay.isShown) {
        return;
    }
    _remoteNav.enabled = NO;
    _controllerSupport.inputCaptured = YES;
    [_keyboardOverlay show];
    [self updateMouseMode];
    [self updateControllerUserInteraction];
    [self setNeedsFocusUpdate];
    [self updateFocusIfNeeded];
}

- (void)hideKeyboardOverlay {
    if (_keyboardOverlay.isShown) {
        [_keyboardOverlay hide];
        [self keyboardOverlayDidHide];
    }
}

- (void)keyboardOverlayDidHide {
    _controllerSupport.inputCaptured = NO;
    [self updateControllerUserInteraction];
    _remoteNav.enabled = YES;
    [self updateMouseMode];
    [_streamView becomeFirstResponder];
}

- (void)controllerPauseButtonDoublePressed:(id)sender {
    if (_keyboardOverlay.isShown) {
        [self hideKeyboardOverlay];
        return;
    }
    if (_menuOverlay.isOpen) {
        [_menuOverlay cancel];
        return;
    }
    Log(LOG_I, @"Menu double-pressed -- backing out of stream");
    [self returnToMainFrame];
}
- (void)controllerPlayPauseButtonPressed:(id)sender {
    if (_keyboardOverlay.isShown) {
        [self hideKeyboardOverlay];
        return;
    }
    if (_menuOverlay != nil) {
        // GameLink: Play/Pause opens the menu (which has Disconnect) and closes it.
        if (_menuOverlay.isOpen) {
            [_menuOverlay close];
        }
        else {
            [_menuOverlay open];
        }
        return;
    }
    Log(LOG_I, @"Play/Pause button pressed -- backing out of stream");
    [self returnToMainFrame];
}

// The remote as a gamepad: like Select on a controller, a tap of Play/Pause
// goes to the host (the Guide button, Steam's menu) and holding it shows the
// hold ring and then opens the stream menu. With the menu open, a press closes it.
- (void)controllerPlayPauseButtonLongPressed:(UILongPressGestureRecognizer*)recognizer {
    switch (recognizer.state) {
        case UIGestureRecognizerStateBegan: {
            NSUInteger press = ++_playPausePress;
            if (_keyboardOverlay.isShown) {
                _playPauseConsumed = YES;
                [self hideKeyboardOverlay];
                break;
            }
            if (_menuOverlay.isOpen) {
                _playPauseConsumed = YES;
                [_menuOverlay close];
                break;
            }
            _playPauseConsumed = NO;
            [_menuOverlay showHoldProgress:_playPauseHoldTime];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(_playPauseHoldTime * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (press != self->_playPausePress || self->_playPauseConsumed) {
                    return;
                }
                self->_playPauseConsumed = YES;
                Log(LOG_I, @"Play/Pause held -- opening the stream menu");
                [self->_menuOverlay hideHoldProgress];
                [self->_menuOverlay open];
            });
            break;
        }
        case UIGestureRecognizerStateEnded:
            if (!_playPauseConsumed) {
                _playPauseConsumed = YES;
                [_menuOverlay hideHoldProgress];
                [_remoteNav guideTapped];
            }
            break;
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed:
            if (!_playPauseConsumed) {
                _playPauseConsumed = YES;
                [_menuOverlay hideHoldProgress];
            }
            break;
        default:
            break;
    }
}

- (NSArray<id<UIFocusEnvironment>> *)preferredFocusEnvironments {
    UIView* keyFocus = [_keyboardOverlay preferredFocusView];
    if (keyFocus != nil) {
        return @[keyFocus];
    }
    UIView* menuFocus = [_menuOverlay preferredFocusView];
    if (menuFocus != nil) {
        return @[menuFocus];
    }
    return [super preferredFocusEnvironments];
}
#endif


#if TARGET_OS_MACCATALYST
// GameLink: while streaming, the Mac window keeps the stream's shape, so the
// picture fills it at any size (full screen fits it to the screen instead).
- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    GLSetWindowAspectRatio(self.view.window, CGSizeMake(self.streamConfig.width, self.streamConfig.height));
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    GLSetWindowAspectRatio(self.view.window, CGSizeZero);
}
#endif

// GameLink: an iPad window resized mid-stream, or the Mac window going full
// screen. The stream keeps its size (no renegotiation); the stream view follows
// the window and fits the picture again (StreamView layoutSubviews).
- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    CGSize size = self.view.bounds.size;
    if (_streamView == nil || CGSizeEqualToSize(size, _laidOutSize)) {
        return;
    }
    _laidOutSize = size;
    if (_scrollView != nil) {
        [_scrollView setZoomScale:1.0 animated:NO];
        _scrollView.frame = self.view.bounds;
        _streamView.frame = _scrollView.bounds;
    } else {
        _streamView.frame = self.view.bounds;
    }
}


- (void)viewDidLoad
{
    [super viewDidLoad];
    
    [self.navigationController setNavigationBarHidden:YES animated:YES];
    
    [UIApplication sharedApplication].idleTimerDisabled = YES;
    
    _settings = [[[DataManager alloc] init] getSettings];
    
    // The launch screen's look behind the connecting UI (the darkened art, then
    // GAMELINK, spinner and the stage, centred): the hand-over from the launch
    // screen is seamless. It sits below the (still empty) stream view and is
    // removed once video content appears.
    _backgroundImageView = [[GLBackdropView alloc] initWithStyle:GLBackdropStyleDimmed];
    _backgroundImageView.frame = self.view.bounds;
    [self.view addSubview:_backgroundImageView];

    UILabel* brand = [[UILabel alloc] init];
    brand.text = @"GAMELINK";
    brand.font = GLFontEyebrow();
    brand.textColor = GLColorTertiaryText();

    _stageLabel = [[UILabel alloc] init];
    _stageLabel.text = [NSString stringWithFormat:@"Starting %@…", self.streamConfig.appName];
    _stageLabel.font = GLFontHero();
    _stageLabel.textColor = GLColorText();
    _stageLabel.textAlignment = NSTextAlignmentCenter;
    _stageLabel.numberOfLines = 2;

    _stageDetailLabel = [[UILabel alloc] init];
    _stageDetailLabel.text = @" ";
    _stageDetailLabel.font = GLFontBody();
    _stageDetailLabel.textColor = GLColorSecondaryText();
    _stageDetailLabel.textAlignment = NSTextAlignmentCenter;

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    _spinner.color = UIColor.whiteColor;
    [_spinner startAnimating];

    UIStackView* connecting = [[UIStackView alloc] initWithArrangedSubviews:@[ brand, _spinner, _stageLabel, _stageDetailLabel ]];
    connecting.axis = UILayoutConstraintAxisVertical;
    connecting.alignment = UIStackViewAlignmentCenter;
    connecting.spacing = 12;
    [connecting setCustomSpacing:20 afterView:brand];
    [connecting setCustomSpacing:28 afterView:_spinner];
    connecting.userInteractionEnabled = NO;
    connecting.translatesAutoresizingMaskIntoConstraints = NO;
    _connectingView = connecting;
    
    _controllerSupport = [[ControllerSupport alloc] initWithConfig:self.streamConfig delegate:self];
    _inactivityTimer = nil;
    
    // GameLink's in-stream menu, opened by holding Select (GameLink targets only)
    Class menuClass = NSClassFromString(@"GLStreamMenuOverlay");
    if ([menuClass conformsToProtocol:@protocol(StreamMenuOverlay)]) {
        _menuOverlay = [[menuClass alloc] initWithViewController:self config:self.streamConfig delegate:self];
        _controllerSupport.selectHoldTime = [menuClass holdTime];

        // No mouse input reaches the host until mouse mode is on (GLMouseMode).
        _mouseMode = [[GLMouseMode alloc] init];
#if TARGET_OS_MACCATALYST
        _mouseMode.automaticWithoutGamepad = YES;
#endif
        GLSetMouseForwardingEnabled(NO);
        GLSetRelativeMouseEnabled(NO);
#if !TARGET_OS_TV
        if (@available(iOS 14.0, *)) {
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(pointerLockStateChanged:)
                                                         name:UIPointerLockStateDidChangeNotification object:nil];
        }
#endif
    }
    
    _streamView = [[StreamView alloc] initWithFrame:self.view.frame];
#if TARGET_OS_TV
    if (_menuOverlay != nil && [menuClass remoteAsController]) {
        _remoteNav = [[RemoteNavInput alloc] initWithControllerSupport:_controllerSupport];
        _streamView.remoteNav = _remoteNav;
    }
#endif
    [_streamView setupStreamView:_controllerSupport interactionDelegate:self config:self.streamConfig];
    if (_menuOverlay != nil) {
        // Holding Escape opens the menu, as holding Select does
        _streamView.escapeHoldTime = [menuClass holdTime];
    }
    
#if TARGET_OS_TV
    if (!_menuTapGestureRecognizer || !_menuDoubleTapGestureRecognizer || !_playPauseTapGestureRecognizer) {
        _menuTapGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(controllerPauseButtonPressed:)];
        _menuTapGestureRecognizer.allowedPressTypes = @[@(UIPressTypeMenu)];

        _playPauseTapGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(controllerPlayPauseButtonPressed:)];
        _playPauseTapGestureRecognizer.allowedPressTypes = @[@(UIPressTypePlayPause)];
        
        _menuDoubleTapGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(controllerPauseButtonDoublePressed:)];
        _menuDoubleTapGestureRecognizer.numberOfTapsRequired = 2;
        [_menuTapGestureRecognizer requireGestureRecognizerToFail:_menuDoubleTapGestureRecognizer];
        _menuDoubleTapGestureRecognizer.allowedPressTypes = @[@(UIPressTypeMenu)];
    }
    
    [self.view addGestureRecognizer:_menuTapGestureRecognizer];
    if (_remoteNav != nil) {
        // Menu is B while the menu is closed (controllerPauseButtonPressed:),
        // with no double-press disconnect. Play/Pause: tap = Guide, hold = the
        // stream menu (controllerPlayPauseButtonLongPressed:), seeing the press
        // as soon as it goes down.
        NSTimeInterval holdTime = [menuClass holdTime];
        _playPauseHoldTime = holdTime > 0 ? holdTime : 1.0;
        _playPauseLongPressGestureRecognizer = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(controllerPlayPauseButtonLongPressed:)];
        _playPauseLongPressGestureRecognizer.allowedPressTypes = @[@(UIPressTypePlayPause)];
        _playPauseLongPressGestureRecognizer.minimumPressDuration = 0;
        [self.view addGestureRecognizer:_playPauseLongPressGestureRecognizer];
    }
    else {
        [self.view addGestureRecognizer:_playPauseTapGestureRecognizer];
        [self.view addGestureRecognizer:_menuDoubleTapGestureRecognizer];
    }

#else
    _exitSwipeRecognizer = [[UIScreenEdgePanGestureRecognizer alloc] initWithTarget:self action:@selector(edgeSwiped)];
    _exitSwipeRecognizer.edges = UIRectEdgeLeft;
    _exitSwipeRecognizer.delaysTouchesBegan = NO;
    _exitSwipeRecognizer.delaysTouchesEnded = NO;
    
    [self.view addGestureRecognizer:_exitSwipeRecognizer];
#endif
    
    _tipLabel = [[UILabel alloc] init];
    [_tipLabel setUserInteractionEnabled:NO];
    
#if TARGET_OS_TV
    if (_remoteNav != nil) {
        [_tipLabel setText:@"Press Back to cancel. In the stream, hold Play/Pause or Select for the menu."];
    }
    else if (_menuOverlay != nil) {
        [_tipLabel setText:@"Press Back to cancel. In the stream, press Play/Pause or hold Select for the menu."];
    }
    else {
        [_tipLabel setText:@"Press Back to cancel. In the stream, press Play/Pause to disconnect."];
    }
#elif TARGET_OS_MACCATALYST
    [_tipLabel setText:@"In the stream, hold Escape or Select for the menu."];
#else
    [_tipLabel setText:@"In the stream, swipe from the left edge or hold Select for the menu."];
#endif
    
    _tipLabel.font = GLFontRowDetail();
    _tipLabel.textColor = GLColorSecondaryText();
    _tipLabel.textAlignment = NSTextAlignmentCenter;
    _tipLabel.numberOfLines = 2;
    _tipLabel.translatesAutoresizingMaskIntoConstraints = NO;
    
    _streamMan = [[StreamManager alloc] initWithConfig:self.streamConfig
                                            renderView:_streamView
                                   connectionCallbacks:self];
    NSOperationQueue* opQueue = [[NSOperationQueue alloc] init];
    [opQueue addOperation:_streamMan];
    
    // The network changed under the stream: end it; the launch screen connects again.
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(reconnectForNetworkChange:)
                                                 name:GLStreamWatchReconnectNotification
                                               object:nil];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(applicationWillResignActive:)
                                                 name:UIApplicationWillResignActiveNotification
                                               object:nil];
    
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(applicationDidBecomeActive:)
                                                 name: UIApplicationDidBecomeActiveNotification
                                               object: nil];
    
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(applicationDidEnterBackground:)
                                                 name: UIApplicationDidEnterBackgroundNotification
                                               object: nil];

#if 0
    // FIXME: This doesn't work reliably on iPad for some reason. Showing and hiding the keyboard
    // several times in a row will not correctly restore the state of the UIScrollView.
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(keyboardWillShow:)
                                                 name: UIKeyboardWillShowNotification
                                               object: nil];
    
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(keyboardWillHide:)
                                                 name: UIKeyboardWillHideNotification
                                               object: nil];
#endif
    
    // Only enable scroll and zoom in absolute touch mode
    if (_settings.absoluteTouchMode) {
        _scrollView = [[UIScrollView alloc] initWithFrame:self.view.frame];
#if !TARGET_OS_TV
        [_scrollView.panGestureRecognizer setMinimumNumberOfTouches:2];
#endif
        [_scrollView setShowsHorizontalScrollIndicator:NO];
        [_scrollView setShowsVerticalScrollIndicator:NO];
        [_scrollView setDelegate:self];
        [_scrollView setMaximumZoomScale:10.0f];
        
        // Add StreamView inside a UIScrollView for absolute mode
        [_scrollView addSubview:_streamView];
        [self.view addSubview:_scrollView];
    }
    else {
        // Add StreamView directly in relative mode
        [self.view addSubview:_streamView];
    }
    
    [self.view addSubview:_connectingView];
    [self.view addSubview:_tipLabel];
    UILayoutGuide* safe = self.view.safeAreaLayoutGuide;
#if !TARGET_OS_TV
    _cancelButton = [GLButton pillWithTitle:@"Cancel" symbol:nil];
    [_cancelButton addTarget:self action:@selector(cancelConnecting) forControlEvents:UIControlEventPrimaryActionTriggered];
    [self.view addSubview:_cancelButton];
    [NSLayoutConstraint activateConstraints:@[
        [_cancelButton.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_cancelButton.topAnchor constraintEqualToAnchor:_connectingView.bottomAnchor constant:24],
    ]];
#endif
    [NSLayoutConstraint activateConstraints:@[
        [_connectingView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        // iPhone, iPad, Mac: the stack and the Cancel button under it are centred together.
        [_connectingView.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor constant:(GLStyleIsTV() ? 0 : -(GLMetricButtonHeight() + 24) / 2)],
        [_connectingView.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor],
        [_tipLabel.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_tipLabel.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor],
        [_tipLabel.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-(GLStyleIsTV() ? 20 : 12)],
    ]];
#if TARGET_OS_TV
    [self updateControllerUserInteraction];
#endif
}

- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView {
    return _streamView;
}

- (void)willMoveToParentViewController:(UIViewController *)parent {
    // Only cleanup when we're being destroyed
    if (parent == nil) {
        [_menuOverlay close];
        [_remoteNav cleanup];
        [_controllerSupport cleanup];
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        [_streamMan stopStream];
        if (_inactivityTimer != nil) {
            [_inactivityTimer invalidate];
            _inactivityTimer = nil;
        }
        [[NSNotificationCenter defaultCenter] removeObserver:self];
    }
}

#if 0
- (void)keyboardWillShow:(NSNotification *)notification {
    _keyboardSize = [[[notification userInfo] objectForKey:UIKeyboardFrameBeginUserInfoKey] CGRectValue].size;

    [UIView animateWithDuration:0.3 animations:^{
        CGRect frame = self->_scrollView.frame;
        frame.size.height -= self->_keyboardSize.height;
        self->_scrollView.frame = frame;
    }];
}

-(void)keyboardWillHide:(NSNotification *)notification {
    // NOTE: UIKeyboardFrameEndUserInfoKey returns a different keyboard size
    // than UIKeyboardFrameBeginUserInfoKey, so it's unsuitable for use here
    // to undo the changes made by keyboardWillShow.
    
    [UIView animateWithDuration:0.3 animations:^{
        CGRect frame = self->_scrollView.frame;
        frame.size.height += self->_keyboardSize.height;
        self->_scrollView.frame = frame;
    }];
}
#endif

- (void)updateStatsOverlay {
    NSString* overlayText = [self->_streamMan getStatsOverlayText];
    
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateOverlayText:overlayText];
    });
}

- (void)updateOverlayText:(NSString*)text {
    if (_overlayView == nil) {
        _overlayView = [[UITextView alloc] init];
#if !TARGET_OS_TV
        [_overlayView setEditable:NO];
#endif
        [_overlayView setUserInteractionEnabled:NO];
        [_overlayView setSelectable:NO];
        [_overlayView setScrollEnabled:NO];
        
        // HACK: If not using stats overlay, center the text
        if (_statsUpdateTimer == nil) {
            [_overlayView setTextAlignment:NSTextAlignmentCenter];
        }
        
        [_overlayView setTextColor:[UIColor lightGrayColor]];
        [_overlayView setBackgroundColor:[UIColor blackColor]];
#if TARGET_OS_TV
        [_overlayView setFont:[UIFont systemFontOfSize:24]];
#else
        [_overlayView setFont:[UIFont systemFontOfSize:12]];
#endif
        [_overlayView setAlpha:0.5];
        [self.view addSubview:_overlayView];
    }
    
    if (text != nil) {
        // We set our bounds to the maximum width in order to work around a bug where
        // sizeToFit interacts badly with the UITextView's line breaks, causing the
        // width to get smaller and smaller each time as more line breaks are inserted.
        [_overlayView setBounds:CGRectMake(self.view.frame.origin.x,
                                           _overlayView.frame.origin.y,
                                           self.view.frame.size.width,
                                           _overlayView.frame.size.height)];
        [_overlayView setText:text];
        [_overlayView sizeToFit];
        [_overlayView setCenter:CGPointMake(self.view.frame.size.width / 2, _overlayView.frame.size.height / 2)];
        [_overlayView setHidden:NO];
    }
    else {
        [_overlayView setHidden:YES];
    }
}

- (void) returnToMainFrame {
    [self endMouseMode];
    // Reset display mode back to default
    [self updatePreferredDisplayMode:NO];
    
    [_statsUpdateTimer invalidate];
    _statsUpdateTimer = nil;
    
    [self.navigationController popToRootViewControllerAnimated:YES];
}

// This will fire if the user opens control center or gets a low battery message
- (void)applicationWillResignActive:(NSNotification *)notification {
    if (_inactivityTimer != nil) {
        [_inactivityTimer invalidate];
    }
    
#if !TARGET_OS_TV
    // Terminate the stream if the app is inactive for 60 seconds
    Log(LOG_I, @"Starting inactivity termination timer");
    _inactivityTimer = [NSTimer scheduledTimerWithTimeInterval:60
                                                      target:self
                                                    selector:@selector(inactiveTimerExpired:)
                                                    userInfo:nil
                                                     repeats:NO];
#endif
}

- (void)inactiveTimerExpired:(NSTimer*)timer {
    Log(LOG_I, @"Terminating stream after inactivity");

    [self returnToMainFrame];
    
    _inactivityTimer = nil;
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    // Stop the background timer, since we're foregrounded again
    if (_inactivityTimer != nil) {
        Log(LOG_I, @"Stopping inactivity timer after becoming active again");
        [_inactivityTimer invalidate];
        _inactivityTimer = nil;
    }
}

// This fires when the home button is pressed
- (void)applicationDidEnterBackground:(UIApplication *)application {
    Log(LOG_I, @"Terminating stream immediately for backgrounding");
    if (!_streamStarted) {
        // Home while connecting: the return reconnects (see rememberKeyForReconnect).
        [_streamMan rememberKeyForReconnect];
    }

    if (_inactivityTimer != nil) {
        [_inactivityTimer invalidate];
        _inactivityTimer = nil;
    }
    
    [self returnToMainFrame];
}

- (void)edgeSwiped {
    if (_menuOverlay != nil) {
        // GameLink: the edge swipe opens the menu, which has Disconnect.
#if !TARGET_OS_TV
        if (_exitSwipeRecognizer.state == UIGestureRecognizerStateBegan) {
            [_menuOverlay open];
        }
#endif
        return;
    }
    
    Log(LOG_I, @"User swiped to end stream");
    
    [self returnToMainFrame];
}

- (void) connectionStarted {
    Log(LOG_I, @"Connection started");
    dispatch_async(dispatch_get_main_queue(), ^{
        // Leave the spinner spinning until it's obscured by
        // the first frame of video.
        self->_streamStarted = YES;
        for (UIView* view in ((UIStackView*)self->_connectingView).arrangedSubviews) {
            view.hidden = view != self->_spinner;
        }
        self->_tipLabel.hidden = YES;
#if !TARGET_OS_TV
        self->_cancelButton.hidden = YES;
#endif
#if TARGET_OS_TV
        [self updateControllerUserInteraction];
#endif
        
        [self->_streamView showOnScreenControls];
        
        [self->_controllerSupport connectionEstablished];
        
        [self->_menuOverlay streamStarted];
        [self updateMouseMode];
        
        if (self->_settings.statsOverlay) {
            self->_statsUpdateTimer = [NSTimer scheduledTimerWithTimeInterval:1.0f
                                                                       target:self
                                                                     selector:@selector(updateStatsOverlay)
                                                                     userInfo:nil
                                                                      repeats:YES];
        }
    });
}

// GameLink host: another device took over the stream (`take_over` action).
static const int kGLErrorTakenOver = (int)0x80474C01;

- (void)streamTakenOver {
    // Not an error: back to the first screen, which says so.
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        [[NSNotificationCenter defaultCenter] postNotificationName:@"GameLinkStreamTakenOver" object:self];
        [self returnToMainFrame];
    });
}

- (void)reconnectForNetworkChange:(NSNotification*)notification {
    Log(LOG_I, @"Ending the stream to reconnect over the new network");
    [self returnToMainFrame];
}

- (void)connectionTerminated:(int)errorCode {
    Log(LOG_I, @"Connection terminated: %d", errorCode);
    if (errorCode == kGLErrorTakenOver) {
        [self streamTakenOver];
        return;
    }
    if (_streamStarted && errorCode != ML_ERROR_GRACEFUL_TERMINATION &&
        [[GLStreamWatch shared] shouldReconnectAfterDrop]) {
        return; // GLStreamWatchReconnectNotification ends the stream
    }
    if (errorCode == -1 && _streamStarted) {
        // The host disconnected without saying why (the take-over notice is one
        // UDP packet and can be lost): if another device streams now, it took
        // over. Otherwise report the disconnect as usual.
        GLHostActionsClient* client = [[GLHostActionsClient alloc] initWithStreamConfig:self.streamConfig];
        [self checkTakenOverWithClient:client attempt:0 errorCode:errorCode];
        return;
    }
    [self reportTermination:errorCode];
}

// The device taking over starts its stream a few seconds after ours ends
// (3.4 s on g1), so ask the host once a second for a while.
- (void)checkTakenOverWithClient:(GLHostActionsClient*)client attempt:(int)attempt errorCode:(int)errorCode {
    static const int kTakenOverChecks = 8;
    [client fetchStatus:^(GLHostStatus* status, NSString* error) {
        if (status.clients.count > 0) {
            Log(LOG_I, @"Disconnected while %@ streams: taken over", [status.clients componentsJoinedByString:@", "]);
            [self streamTakenOver];
        } else if (status != nil && attempt + 1 < kTakenOverChecks) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                [self checkTakenOverWithClient:client attempt:attempt + 1 errorCode:errorCode];
            });
        } else {
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                [self reportTermination:errorCode];
            });
        }
    }];
}

// Moonlight's handling of a stream that ended: an alert for errors (runs the
// port test, so not on the main thread).
- (void)reportTermination:(int)errorCode {
    unsigned int portFlags = LiGetPortFlagsFromTerminationErrorCode(errorCode);
    unsigned int portTestResults = LiTestClientConnectivity(CONN_TEST_SERVER, 443, portFlags);
    
    dispatch_async(dispatch_get_main_queue(), ^{
        // Allow the display to go to sleep now
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        
        NSString* title;
        NSString* message;
        
        if (portTestResults != ML_TEST_RESULT_INCONCLUSIVE && portTestResults != 0) {
            title = @"Connection Error";
            message = @"This network is blocking GameLink. Streaming may not work while connected to it.";
        }
        else {
            switch (errorCode) {
                case ML_ERROR_GRACEFUL_TERMINATION:
                    [self returnToMainFrame];
                    return;
                    
                case ML_ERROR_NO_VIDEO_TRAFFIC:
                    title = @"Connection Error";
                    message = @"No video received from host.";
                    if (portFlags != 0) {
                        char failingPorts[256];
                        LiStringifyPortFlags(portFlags, "\n", failingPorts, sizeof(failingPorts));
                        message = [message stringByAppendingString:[NSString stringWithFormat:@"\n\nCheck your firewall and port forwarding rules for port(s):\n%s", failingPorts]];
                    }
                    break;
                    
                case ML_ERROR_NO_VIDEO_FRAME:
                    title = @"Connection Error";
                    message = @"Your network connection isn't performing well. Reduce your video bitrate setting or try a faster connection.";
                    break;
                    
                case ML_ERROR_UNEXPECTED_EARLY_TERMINATION:
                case ML_ERROR_PROTECTED_CONTENT:
                    title = @"Connection Error";
                    message = @"Something went wrong on the host when starting the stream.\n\nMake sure no copy-protected video is open on the host, or try restarting the host.";
                    break;
                    
                case ML_ERROR_FRAME_CONVERSION:
                    title = @"Connection Error";
                    message = @"The host could not encode the video.\n\nTry turning HDR off or choosing another streaming resolution.";
                    break;
                    
                default:
                {
                    NSString* errorString;
                    if (abs(errorCode) > 1000) {
                        // We'll assume large errors are hex values
                        errorString = [NSString stringWithFormat:@"%08X", (uint32_t)errorCode];
                    }
                    else {
                        // Smaller values will just be printed as decimal (probably errno.h values)
                        errorString = [NSString stringWithFormat:@"%d", errorCode];
                    }
                    
                    title = @"Connection Terminated";
                    message = [NSString stringWithFormat: @"The connection was terminated\n\nError code: %@", errorString];
                    break;
                }
            }
        }
        
        UIAlertController* conTermAlert = [UIAlertController alertControllerWithTitle:title
                                                                              message:message
                                                                       preferredStyle:UIAlertControllerStyleAlert];
        [Utils addHelpOptionToDialog:conTermAlert];
        [conTermAlert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [self returnToMainFrame];
        }]];
        [self presentViewController:conTermAlert animated:YES completion:nil];
    });

    [_streamMan stopStream];
}

- (void) stageStarting:(const char*)stageName {
    Log(LOG_I, @"Starting %s", stageName);
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString* lowerCase = [NSString stringWithFormat:@"%s…", stageName];
        NSString* titleCase = [[[lowerCase substringToIndex:1] uppercaseString] stringByAppendingString:[lowerCase substringFromIndex:1]];
        self->_stageDetailLabel.text = titleCase;
    });
}

- (void) stageComplete:(const char*)stageName {
}

- (void) stageFailed:(const char*)stageName withError:(int)errorCode portTestFlags:(int)portTestFlags {
    Log(LOG_I, @"Stage %s failed: %d", stageName, errorCode);
    
    unsigned int portTestResults = LiTestClientConnectivity(CONN_TEST_SERVER, 443, portTestFlags);

    dispatch_async(dispatch_get_main_queue(), ^{
        // Allow the display to go to sleep now
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        
        NSString* message = [NSString stringWithFormat:@"%s failed with error %d", stageName, errorCode];
        if (portTestFlags != 0) {
            char failingPorts[256];
            LiStringifyPortFlags(portTestFlags, "\n", failingPorts, sizeof(failingPorts));
            message = [message stringByAppendingString:[NSString stringWithFormat:@"\n\nCheck your firewall and port forwarding rules for port(s):\n%s", failingPorts]];
        }
        if (portTestResults != ML_TEST_RESULT_INCONCLUSIVE && portTestResults != 0) {
            message = [message stringByAppendingString:@"\n\nThis network is blocking GameLink. Streaming may not work while connected to it."];
        }
        
        UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"Connection Failed"
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [Utils addHelpOptionToDialog:alert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [self returnToMainFrame];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    });
    
    [_streamMan stopStream];
}

- (void) launchFailed:(NSString*)message {
    Log(LOG_I, @"Launch failed: %@", message);
    
    dispatch_async(dispatch_get_main_queue(), ^{
        // Allow the display to go to sleep now
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        
        UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"Connection Error"
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [Utils addHelpOptionToDialog:alert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [self returnToMainFrame];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    });
}

- (void)rumble:(unsigned short)controllerNumber lowFreqMotor:(unsigned short)lowFreqMotor highFreqMotor:(unsigned short)highFreqMotor {
    Log(LOG_I, @"Rumble on gamepad %d: %04x %04x", controllerNumber, lowFreqMotor, highFreqMotor);
    
    [_controllerSupport rumble:controllerNumber lowFreqMotor:lowFreqMotor highFreqMotor:highFreqMotor];
}

- (void) rumbleTriggers:(uint16_t)controllerNumber leftTrigger:(uint16_t)leftTrigger rightTrigger:(uint16_t)rightTrigger {
    Log(LOG_I, @"Trigger rumble on gamepad %d: %04x %04x", controllerNumber, leftTrigger, rightTrigger);
    
    [_controllerSupport rumbleTriggers:controllerNumber leftTrigger:leftTrigger rightTrigger:rightTrigger];
}

- (void) setMotionEventState:(uint16_t)controllerNumber motionType:(uint8_t)motionType reportRateHz:(uint16_t)reportRateHz {
    Log(LOG_I, @"Set motion state on gamepad %d: %02x %u Hz", controllerNumber, motionType, reportRateHz);
    
    [_controllerSupport setMotionEventState:controllerNumber motionType:motionType reportRateHz:reportRateHz];
}

- (void) setControllerLed:(uint16_t)controllerNumber r:(uint8_t)r g:(uint8_t)g b:(uint8_t)b {
    Log(LOG_I, @"Set controller LED on gamepad %d: l%02x%02x%02x", controllerNumber, r, g, b);
    
    [_controllerSupport setControllerLed:controllerNumber r:r g:g b:b];
}

- (void)connectionStatusUpdate:(int)status {
    Log(LOG_W, @"Connection status update: %d", status);

    // The stats overlay takes precedence over these warnings
    if (_statsUpdateTimer != nil) {
        return;
    }
    
    dispatch_async(dispatch_get_main_queue(), ^{
        switch (status) {
            case CONN_STATUS_OKAY:
                [self updateOverlayText:nil];
                break;
                
            case CONN_STATUS_POOR:
                if (self->_streamConfig.bitRate > 5000) {
                    [self updateOverlayText:@"Slow connection to the host\nReduce your bitrate"];
                }
                else {
                    [self updateOverlayText:@"Poor connection to the host"];
                }
                break;
        }
    });
}

- (void) updatePreferredDisplayMode:(BOOL)streamActive {
#if TARGET_OS_TV
    if (@available(tvOS 11.2, *)) {
        UIWindow* window = [[[UIApplication sharedApplication] delegate] window];
        AVDisplayManager* displayManager = [window avDisplayManager];
        
        // This logic comes from Kodi and MrMC
        if (streamActive) {
            int dynamicRange;
            
            if (LiGetCurrentHostDisplayHdrMode()) {
                dynamicRange = 2; // HDR10
            }
            else {
                dynamicRange = 0; // SDR
            }
            
            AVDisplayCriteria* displayCriteria = [[AVDisplayCriteria alloc] initWithRefreshRate:[_settings.framerate floatValue]
                                                                              videoDynamicRange:dynamicRange];
            displayManager.preferredDisplayCriteria = displayCriteria;
        }
        else {
            // Switch back to the default display mode
            displayManager.preferredDisplayCriteria = nil;
        }
    }
#endif
}

- (void) setHdrMode:(bool)enabled {
    Log(LOG_I, @"HDR is now: %s", enabled ? "active" : "inactive");
    // GameLink: remembered so the next connect can switch the display mode early
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:@"GLLastStreamHdr"];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updatePreferredDisplayMode:YES];
    });
}

- (void) videoContentShown {
    [_spinner stopAnimating];
    [_connectingView removeFromSuperview];
    [_backgroundImageView removeFromSuperview];
    _backgroundImageView = nil;
    [self.view setBackgroundColor:[UIColor blackColor]];
}

- (void)didReceiveMemoryWarning
{
    [super didReceiveMemoryWarning];
    // Dispose of any resources that can be recreated.
}

- (void)gamepadPresenceChanged {
#if !TARGET_OS_TV
    if (@available(iOS 11.0, *)) {
        [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    }
#endif
    [self updateMouseMode];
}

- (void)mousePresenceChanged {
#if !TARGET_OS_TV
    if (@available(iOS 14.0, *)) {
        [self setNeedsUpdateOfPrefersPointerLocked];
    }
#endif
    [self updateMouseMode];
}

#pragma mark - Mouse mode (GameLink)

// Brings everything in line with GLMouseMode: what mouse input may go to the
// host, whether controllers drive the cursor, what the host is told, and the
// pointer lock. Called whenever an input of the rules changes.
- (void) updateMouseMode {
    if (_mouseMode == nil) {
        return;
    }
    _mouseMode.hostSupported = _menuOverlay.hostSupportsMouseMode;
    _mouseMode.gamepadCount = [_controllerSupport padCountForMouseMode];
    _mouseMode.menuOpen = _menuOverlay.isOpen;
#if TARGET_OS_TV
    _mouseMode.menuOpen = _mouseMode.menuOpen || _keyboardOverlay.isShown;
#endif

    BOOL active = _streamStarted && _mouseMode.active;
    BOOL forwarding = _streamStarted && _mouseMode.forwarding;
    if (GLMouseForwardingEnabled() && !forwarding) {
        GLSetMouseForwardingEnabled(NO);
        [_controllerSupport releaseMouseButtons];
    }
    GLSetMouseForwardingEnabled(forwarding);
    _controllerSupport.controllerDrivesCursor = _streamStarted && _mouseMode.controllerDrivesCursor;
#if TARGET_OS_TV
    // The Siri Remote's touch surface moves the cursor like a trackpad
    _remoteNav.trackpadMode = forwarding;
#endif

    if (active != _hostMouseModeOn) {
        _hostMouseModeOn = active;
        Log(LOG_I, @"Mouse mode %@ (%lu pads)", active ? @"on" : @"off", (unsigned long)_mouseMode.gamepadCount);
        [_menuOverlay sendMouseMode:active];
        if (active) {
            [self showMouseModeHint];
        }
    }
    _menuOverlay.mouseModeOn = active;
    [self updateRelativeMouse];

#if !TARGET_OS_TV
    if (@available(iOS 14.0, *)) {
        [self setNeedsUpdateOfPrefersPointerLocked];
    }
#endif
}

#if !TARGET_OS_TV
// The pointer was captured or let go (window not full screen, app in the
// background, menu open): relative GCMouse motion while captured, the pointer's
// position otherwise, so the host's cursor never drifts from the Mac's.
- (void) pointerLockStateChanged:(NSNotification*)note API_AVAILABLE(ios(14.0)) {
    [self updateRelativeMouse];
}
#endif

- (void) updateRelativeMouse {
    if (_mouseMode == nil) {
        return;
    }
    BOOL relative = YES;
#if !TARGET_OS_TV
    if (@available(iOS 14.0, *)) {
        UIWindowScene* scene = self.view.window.windowScene;
        relative = scene != nil && scene.pointerLockState.isLocked;
    }
#endif
    if (relative != GLRelativeMouseEnabled()) {
        Log(LOG_I, @"Mouse mode: pointer %@", relative ? @"captured (relative motion)" : @"not captured (absolute position)");
        GLSetRelativeMouseEnabled(relative);
        [_controllerSupport releaseMouseButtons];
    }
}

- (void) showMouseModeHint {
    NSString* hint;
#if TARGET_OS_TV
    if (_remoteNav != nil && [_controllerSupport getConnectedGamepadCount] == 0) {
        hint = @"Mouse mode: swipe on the remote to move the cursor, click to click, Back to right-click. Turn it off in the stream menu.";
    }
    else
#endif
    if (_mouseMode.controllerDrivesCursor) {
        hint = @"Mouse mode: the left stick moves the cursor, A clicks, B right-clicks. Turn it off in the stream menu.";
    }
#if !TARGET_OS_TV
    else if ([ControllerSupport hasKeyboardOrMouse] && UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) {
        hint = @"Mouse mode · ⌃⌥⇧Z turns it off · hold Esc for the stream menu";
    }
    else {
        hint = @"Mouse mode: drag to move the cursor, tap to click. Turn it off in the stream menu.";
    }
#else
    else {
        hint = @"Mouse mode: swipe on the remote to move the cursor, click to click. Turn it off in the stream menu.";
    }
#endif
    [_menuOverlay showHint:hint];
}

// The stream is ending: stop sending mouse input; the host turns its cursor
// off with the stream.
- (void) endMouseMode {
    if (_mouseMode == nil) {
        return;
    }
    GLSetMouseForwardingEnabled(NO);
    _controllerSupport.controllerDrivesCursor = NO;
    _hostMouseModeOn = NO;
}

- (void) streamMenuCapabilitiesChanged {
    [self updateMouseMode];
}

- (void) streamMenuToggleMouseMode {
    [_mouseMode toggle];
    [self updateMouseMode];
}

- (void) streamMenuShowKeyboard {
#if TARGET_OS_TV
    [self showKeyboardOverlay];
#else
    [_streamView toggleKeyboard];
#endif
}

- (void) streamExitRequested {
    Log(LOG_I, @"Gamepad combo requested stream exit");
    
    [self returnToMainFrame];
}

#pragma mark - In-stream menu (GameLink)

- (void) escapeHoldStarted:(NSTimeInterval)holdTime {
    if (_streamStarted && !_menuOverlay.isOpen) {
        [_menuOverlay showHoldProgress:holdTime];
    }
}

- (void) escapeHoldCancelled {
    [_menuOverlay hideHoldProgress];
}

- (void) escapeHoldCompleted {
    if (_streamStarted && !_menuOverlay.isOpen) {
        Log(LOG_I, @"Escape held -- opening the stream menu");
        [_menuOverlay open];
    }
}

- (void) selectHoldStarted:(NSTimeInterval)holdTime {
    [_menuOverlay showHoldProgress:holdTime];
}

- (void) selectHoldCancelled {
    [_menuOverlay hideHoldProgress];
}

- (void) selectHoldCompleted {
    Log(LOG_I, @"Select held -- opening the stream menu");
    [_menuOverlay open];
}

- (void) capturedButtonsPressed:(int)buttons {
#if TARGET_OS_TV
    if (_keyboardOverlay.isShown) {
        [_keyboardOverlay controllerButtonsPressed:buttons];
        return;
    }
#endif
    [_menuOverlay controllerButtonsPressed:buttons];
}

- (void) streamMenuDidOpen {
#if TARGET_OS_TV
    // The remote lets go of its buttons first, while they can still be sent.
    _remoteNav.enabled = NO;
#endif
    _controllerSupport.inputCaptured = YES;
    [self updateMouseMode];
#if TARGET_OS_TV
    // Let the focus engine drive the menu from the Siri Remote and controllers
    [self updateControllerUserInteraction];
    [self setNeedsFocusUpdate];
    [self updateFocusIfNeeded];
#endif
}

- (void) streamMenuDidClose {
    _controllerSupport.inputCaptured = NO;
    [self updateMouseMode];
#if TARGET_OS_TV
    [self updateControllerUserInteraction];
    _remoteNav.enabled = YES;
#endif
    // Keyboard (and on tvOS the remote's presses) go back to the stream view
    [_streamView becomeFirstResponder];
}

- (void) streamMenuLaunchCoverChanged {
#if TARGET_OS_TV
    [self updateControllerUserInteraction];
#endif
}

- (void) streamMenuRequestsDisconnect {
    Log(LOG_I, @"Stream menu requested disconnect");
    [self returnToMainFrame];
}

#if !TARGET_OS_TV
#pragma mark - Keyboard and menu bar (iPhone, iPad, Mac)

// Stream > Show Stream Menu and Stream > Disconnect (AppDelegate's menu bar, also
// keyboard shortcuts on iPhone and iPad). Escape cancels while connecting; once
// streaming, Escape belongs to the game.
- (void)showStreamMenu:(id)sender {
    if (_streamStarted && !_menuOverlay.isOpen) {
        [_menuOverlay open];
    }
}

- (void)disconnectStream:(id)sender {
    if (_streamStarted) {
        [self returnToMainFrame];
    } else {
        [self cancelConnecting];
    }
}

// Stream > Mouse Mode (⌃⌥⇧Z): turns mouse mode on or off, which frees the
// Mac's pointer or captures it.
- (void)toggleMouseMode:(id)sender {
    if (_streamStarted && _mouseMode != nil) {
        [self streamMenuToggleMouseMode];
    }
}

- (void)validateCommand:(UICommand*)command {
    [super validateCommand:command];
    if (command.action == @selector(toggleMouseMode:)) {
        command.state = _hostMouseModeOn ? UIMenuElementStateOn : UIMenuElementStateOff;
    }
}

- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
    if (action == @selector(toggleMouseMode:)) {
        return _streamStarted && _mouseMode != nil && _menuOverlay.hostSupportsMouseMode && !_menuOverlay.isOpen;
    }
    if (action == @selector(showStreamMenu:)) {
        return _menuOverlay != nil && _streamStarted && !_menuOverlay.isOpen;
    }
    if (action == @selector(disconnectStream:)) {
        return YES;
    }
    return [super canPerformAction:action withSender:sender];
}

- (BOOL)canBecomeFirstResponder {
    return YES;
}

- (NSArray<UIKeyCommand*>*)keyCommands {
    if (_streamStarted) {
        return @[];
    }
    return @[ [UIKeyCommand keyCommandWithInput:UIKeyInputEscape modifierFlags:0 action:@selector(cancelConnecting)],
              [UIKeyCommand keyCommandWithInput:@"." modifierFlags:UIKeyModifierCommand action:@selector(cancelConnecting)] ];
}
#endif

- (void)userInteractionBegan {
    // Disable hiding home bar when user is interacting.
    // iOS will force it to be shown anyway, but it will
    // also discard our edges deferring system gestures unless
    // we willingly give up home bar hiding preference.
    _userIsInteracting = YES;
#if !TARGET_OS_TV
    if (@available(iOS 11.0, *)) {
        [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    }
#endif
}

- (void)userInteractionEnded {
    // Enable home bar hiding again if conditions allow
    _userIsInteracting = NO;
#if !TARGET_OS_TV
    if (@available(iOS 11.0, *)) {
        [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    }
#endif
}

#if !TARGET_OS_TV
// Require a confirmation when streaming to activate a system gesture
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures {
    return UIRectEdgeAll;
}

- (BOOL)prefersHomeIndicatorAutoHidden {
    if ([_controllerSupport getConnectedGamepadCount] > 0 &&
        [_streamView getCurrentOscState] == OnScreenControlsLevelOff &&
        _userIsInteracting == NO) {
        // Autohide the home bar when a gamepad is connected
        // and the on-screen controls are disabled. We can't
        // do this all the time because any touch on the display
        // will cause the home indicator to reappear, and our
        // preferredScreenEdgesDeferringSystemGestures will also
        // be suppressed (leading to possible errant exits of the
        // stream).
        return YES;
    }
    
    return NO;
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (BOOL)prefersPointerLocked {
    // Pointer lock breaks the UIKit mouse APIs, which is a problem because
    // GCMouse is horribly broken on iOS 14.0 for certain mice. Only lock
    // the cursor if there is a GCMouse present. GameLink: and only in mouse
    // mode with the menu closed, so the Mac's pointer and menu bar stay usable
    // otherwise.
    if (_mouseMode != nil && !GLMouseForwardingEnabled()) {
        return NO;
    }
    return [GCMouse mice].count > 0;
}
#endif

@end
