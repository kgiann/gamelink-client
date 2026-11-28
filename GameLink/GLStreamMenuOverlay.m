//
//  GLStreamMenuOverlay.m
//  GameLink
//

#import "GLStreamMenuOverlay.h"
#import "GLHostActionsClient.h"
#import "StreamConfiguration.h"

#include "Limelight.h"

#if TARGET_OS_TV
#import "GLTopShelfModel.h"
#import "GLSteamLibrary.h"
#endif

NSString* const kGLMenuHoldTime = @"GLMenuHoldTime";
const NSTimeInterval kGLMenuHoldTimeDefault = 1.0;
NSString* const kGLRemoteAsController = @"GLRemoteAsController";

// Show the ring only once a press has lasted this long (at most half the hold
// time), so an ordinary Select press never brings it up.
static const NSTimeInterval kHoldRingDelay = 0.4;
// How often the menu refreshes the host status while it is open.
static const NSTimeInterval kStatusRefreshInterval = 2.0;
// Force-quit: poll the status every second for at most this many seconds (the
// host's default gamelink_quit_timeout is 10 s, plus margin).
static const NSInteger kQuitPollLimit = 20;

typedef NS_ENUM(NSInteger, GLMenuItem) {
    GLMenuItemNone = -1,
    GLMenuItemResume,
    GLMenuItemFocusSteam,
    GLMenuItemCloseWindow,
    GLMenuItemQuitGame,
    GLMenuItemCancelSleep,
    GLMenuItemSleep,
    GLMenuItemDisconnect,
    GLMenuItemConfirm,  // the destructive choice of a confirmation
    GLMenuItemBack,     // "Cancel" in a confirmation
};

static BOOL GLIsTV(void) {
    return UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomTV;
}

static UIFont* GLFont(CGFloat tvSize, CGFloat size, UIFontWeight weight) {
    return [UIFont systemFontOfSize:(GLIsTV() ? tvSize : size) weight:weight];
}

static UIColor* GLWarningColor(void) {
    return [UIColor colorWithRed:1.0 green:0.62 blue:0.32 alpha:1.0];
}

static UIColor* GLDestructiveColor(void) {
    return [UIColor colorWithRed:1.0 green:0.42 blue:0.40 alpha:1.0];
}

#pragma mark - Banner

// A label with room around its text, for the banner over the stream.
@interface GLPaddedLabel : UILabel
@end

@implementation GLPaddedLabel

- (UIEdgeInsets)insets {
    return GLIsTV() ? UIEdgeInsetsMake(18, 36, 18, 36) : UIEdgeInsetsMake(8, 16, 8, 16);
}

- (void)drawTextInRect:(CGRect)rect {
    [super drawTextInRect:UIEdgeInsetsInsetRect(rect, [self insets])];
}

- (CGSize)intrinsicContentSize {
    CGSize size = [super intrinsicContentSize];
    UIEdgeInsets i = [self insets];
    return CGSizeMake(size.width + i.left + i.right, size.height + i.top + i.bottom);
}

- (CGRect)textRectForBounds:(CGRect)bounds limitedToNumberOfLines:(NSInteger)numberOfLines {
    UIEdgeInsets i = [self insets];
    CGRect text = [super textRectForBounds:UIEdgeInsetsInsetRect(bounds, i) limitedToNumberOfLines:numberOfLines];
    return UIEdgeInsetsInsetRect(text, UIEdgeInsetsMake(-i.top, -i.left, -i.bottom, -i.right));
}

@end

#pragma mark - Hold ring

@interface GLHoldProgressView : UIView
- (void)startWithDuration:(NSTimeInterval)duration;
- (void)stop;
@end

@implementation GLHoldProgressView {
    UIVisualEffectView* _background;
    CAShapeLayer* _track;
    CAShapeLayer* _ring;
    UILabel* _label;
    NSTimer* _showTimer;
}

- (CGFloat)ringSize { return GLIsTV() ? 40 : 24; }
- (CGFloat)padding { return GLIsTV() ? 18 : 10; }

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.alpha = 0;

        _background = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
        _background.clipsToBounds = YES;
        [self addSubview:_background];

        _track = [CAShapeLayer layer];
        _track.fillColor = UIColor.clearColor.CGColor;
        _track.strokeColor = [UIColor colorWithWhite:1 alpha:0.25].CGColor;
        _track.lineWidth = GLIsTV() ? 5 : 3;
        [self.layer addSublayer:_track];

        _ring = [CAShapeLayer layer];
        _ring.fillColor = UIColor.clearColor.CGColor;
        _ring.strokeColor = UIColor.whiteColor.CGColor;
        _ring.lineWidth = _track.lineWidth;
        _ring.lineCap = kCALineCapRound;
        _ring.strokeEnd = 0;
        [self.layer addSublayer:_ring];

        _label = [[UILabel alloc] init];
        _label.text = @"Keep holding for the menu";
        _label.textColor = UIColor.whiteColor;
        _label.font = GLFont(26, 15, UIFontWeightMedium);
        [self addSubview:_label];
    }
    return self;
}

- (CGSize)intrinsicContentSize {
    CGSize label = [_label sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
    CGFloat pad = [self padding];
    return CGSizeMake(pad * 1.6 + [self ringSize] + pad + label.width + pad * 1.6,
                      MAX([self ringSize], label.height) + pad * 2);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    _background.frame = self.bounds;
    _background.layer.cornerRadius = size.height / 2;

    CGFloat pad = [self padding], ring = [self ringSize];
    CGRect ringFrame = CGRectMake(pad * 1.6, (size.height - ring) / 2, ring, ring);
    UIBezierPath* path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(CGRectGetMidX(ringFrame), CGRectGetMidY(ringFrame))
                                                        radius:ring / 2
                                                    startAngle:-M_PI_2
                                                      endAngle:3 * M_PI_2
                                                     clockwise:YES];
    _track.path = path.CGPath;
    _ring.path = path.CGPath;

    CGFloat labelX = CGRectGetMaxX(ringFrame) + pad;
    _label.frame = CGRectMake(labelX, 0, size.width - labelX - pad * 1.6, size.height);
}

- (void)startWithDuration:(NSTimeInterval)duration {
    [_ring removeAllAnimations];
    CABasicAnimation* fill = [CABasicAnimation animationWithKeyPath:@"strokeEnd"];
    fill.fromValue = @0;
    fill.toValue = @1;
    fill.duration = duration;
    fill.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    _ring.strokeEnd = 1;
    [_ring addAnimation:fill forKey:@"fill"];

    // Fade in only if the press is still going after the delay; stop cancels it.
    [_showTimer invalidate];
    __weak GLHoldProgressView* weakSelf = self;
    _showTimer = [NSTimer scheduledTimerWithTimeInterval:MIN(kHoldRingDelay, duration / 2) repeats:NO block:^(NSTimer* timer) {
        [UIView animateWithDuration:0.12
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{ weakSelf.alpha = 1; }
                         completion:nil];
    }];
}

- (void)stop {
    [_showTimer invalidate];
    _showTimer = nil;
    [UIView animateWithDuration:0.12
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState
                     animations:^{ self.alpha = 0; }
                     completion:^(BOOL finished) {
        if (finished) {
            [self->_ring removeAllAnimations];
            self->_ring.strokeEnd = 0;
        }
    }];
}

@end

#pragma mark - Menu row

@interface GLMenuRow : UIButton
@property (nonatomic) GLMenuItem item;
@property (nonatomic) BOOL destructive;
@property (nonatomic) BOOL selectedRow;  // controller/keyboard selection (iOS, Mac)
@property (nonatomic, copy) void (^onFocus)(GLMenuRow* row);
- (void)setTitle:(NSString*)title detail:(nullable NSString*)detail;
@end

@implementation GLMenuRow {
    UILabel* _titleText;
    UILabel* _detailText;
    UIStackView* _labels;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.layer.cornerRadius = GLIsTV() ? 16 : 10;
        self.clipsToBounds = YES;

        _titleText = [[UILabel alloc] init];
        _titleText.font = GLFont(30, 17, UIFontWeightSemibold);
        _detailText = [[UILabel alloc] init];
        _detailText.font = GLFont(22, 13, UIFontWeightRegular);
        _detailText.numberOfLines = 1;
        _detailText.lineBreakMode = NSLineBreakByTruncatingMiddle;

        _labels = [[UIStackView alloc] initWithArrangedSubviews:@[_titleText, _detailText]];
        _labels.axis = UILayoutConstraintAxisVertical;
        _labels.spacing = GLIsTV() ? 2 : 1;
        _labels.userInteractionEnabled = NO;
        _labels.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_labels];

        CGFloat inset = GLIsTV() ? 28 : 16;
        CGFloat vertical = GLIsTV() ? 14 : 9;
        [NSLayoutConstraint activateConstraints:@[
            [_labels.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:inset],
            [_labels.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-inset],
            [_labels.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_labels.topAnchor constraintGreaterThanOrEqualToAnchor:self.topAnchor constant:vertical],
            [self.heightAnchor constraintGreaterThanOrEqualToConstant:(GLIsTV() ? 80 : 46)],
        ]];
        [self refreshAppearance];
    }
    return self;
}

- (void)setTitle:(NSString*)title detail:(NSString*)detail {
    _titleText.text = title;
    _detailText.text = detail;
    _detailText.hidden = detail.length == 0;
    self.accessibilityLabel = title;
    self.accessibilityHint = detail;
}

- (void)setSelectedRow:(BOOL)selectedRow {
    _selectedRow = selectedRow;
    [self refreshAppearance];
}

- (void)setDestructive:(BOOL)destructive {
    _destructive = destructive;
    [self refreshAppearance];
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [self refreshAppearance];
}

- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    [self refreshAppearance];
}

- (void)didUpdateFocusInContext:(UIFocusUpdateContext*)context withAnimationCoordinator:(UIFocusAnimationCoordinator*)coordinator {
    [super didUpdateFocusInContext:context withAnimationCoordinator:coordinator];
    [coordinator addCoordinatedAnimations:^{
        [self refreshAppearance];
        self.transform = self.isFocused ? CGAffineTransformMakeScale(1.03, 1.03) : CGAffineTransformIdentity;
    } completion:nil];
    if (self.isFocused && self.onFocus) {
        self.onFocus(self);
    }
}

// GameLink's selection look: white with black text, like the focused rows of
// the settings screens.
- (void)refreshAppearance {
    BOOL lit = self.enabled && (self.selectedRow || self.isFocused || self.isHighlighted);
    self.backgroundColor = lit ? UIColor.whiteColor : [UIColor colorWithWhite:1 alpha:0.08];
    if (self.destructive) {
        _titleText.textColor = lit ? [UIColor colorWithRed:0.80 green:0.12 blue:0.10 alpha:1] : GLDestructiveColor();
    }
    else {
        _titleText.textColor = lit ? UIColor.blackColor : UIColor.whiteColor;
    }
    _detailText.textColor = lit ? [UIColor colorWithWhite:0.25 alpha:1] : [UIColor colorWithWhite:1 alpha:0.6];
    self.alpha = self.enabled ? 1.0 : 0.4;
}

@end

// One row of the menu as render wants it.
@interface GLMenuRowSpec : NSObject
@property (nonatomic) GLMenuItem item;
@property (nonatomic, copy) NSString* title;
@property (nonatomic, copy, nullable) NSString* detail;
@property (nonatomic) BOOL destructive;
@property (nonatomic) BOOL hostAction;  // disabled while the host is busy or going to sleep
@end

@implementation GLMenuRowSpec
@end

#pragma mark - Panel (keyboard on iOS and Mac)

@class GLStreamMenuOverlay;

@interface GLMenuPanel : UIView
@property (nonatomic, weak) GLStreamMenuOverlay* overlay;
@end

@interface GLStreamMenuOverlay ()
- (void)moveSelection:(NSInteger)delta;
- (void)activateSelection;
@end

@implementation GLMenuPanel

#if !TARGET_OS_TV
- (BOOL)canBecomeFirstResponder {
    return YES;
}

- (NSArray<UIKeyCommand*>*)keyCommands {
    NSMutableArray* commands = [NSMutableArray array];
    for (NSString* input in @[UIKeyInputUpArrow, UIKeyInputDownArrow, @"\r", @" ", UIKeyInputEscape]) {
        UIKeyCommand* command = [UIKeyCommand keyCommandWithInput:input modifierFlags:0 action:@selector(keyPressed:)];
        if (@available(iOS 15.0, *)) {
            command.wantsPriorityOverSystemBehavior = YES;
        }
        [commands addObject:command];
    }
    return commands;
}

- (void)keyPressed:(UIKeyCommand*)command {
    if ([command.input isEqualToString:UIKeyInputUpArrow]) {
        [self.overlay moveSelection:-1];
    }
    else if ([command.input isEqualToString:UIKeyInputDownArrow]) {
        [self.overlay moveSelection:1];
    }
    else if ([command.input isEqualToString:UIKeyInputEscape]) {
        [self.overlay cancel];
    }
    else {
        [self.overlay activateSelection];
    }
}
#endif

@end

#pragma mark - Overlay

@implementation GLStreamMenuOverlay {
    __weak UIViewController* _viewController;
    __weak id<StreamMenuOverlayDelegate> _delegate;
    StreamConfiguration* _config;
    GLHostActionsClient* _client;

    GLHoldProgressView* _holdView;
    UIView* _backdrop;
    GLMenuPanel* _panel;
    UILabel* _brandLabel;
    UILabel* _titleLabel;
    UILabel* _statusLabel;
    UIActivityIndicatorView* _spinner;
    UIScrollView* _rowScroll;
    UIStackView* _rowStack;
    NSArray<GLMenuRow*>* _rows;

    BOOL _open;
    GLHostCapabilities* _caps;
    NSString* _capsError;
    BOOL _loadingCaps;
    GLHostStatus* _status;
    NSString* _message;
    BOOL _messageIsError;
    BOOL _busy;
    BOOL _hostSleeping;
    GLMenuItem _confirming;
    GLMenuItem _selected;
    NSTimer* _statusTimer;
    NSInteger _quitPolls;
    NSUInteger _openGeneration;
    UILabel* _bannerLabel;
    NSUInteger _bannerGeneration;
    UIView* _coverView;
    UILabel* _coverDetail;
    NSUInteger _coverGeneration;
}

+ (NSTimeInterval)holdTime {
    id value = [[NSUserDefaults standardUserDefaults] objectForKey:kGLMenuHoldTime];
    if (value == nil) {
        return kGLMenuHoldTimeDefault;
    }
    return MAX(0, [value doubleValue]);
}

+ (BOOL)remoteAsController {
    id value = [[NSUserDefaults standardUserDefaults] objectForKey:kGLRemoteAsController];
    return value == nil || [value boolValue];
}

- (instancetype)initWithViewController:(UIViewController*)viewController
                                config:(StreamConfiguration*)config
                              delegate:(id<StreamMenuOverlayDelegate>)delegate {
    self = [super init];
    if (self) {
        _viewController = viewController;
        _config = config;
        _delegate = delegate;
        _client = [[GLHostActionsClient alloc] initWithStreamConfig:config];
        _confirming = GLMenuItemNone;
        _selected = GLMenuItemResume;
    }
    return self;
}

- (BOOL)isOpen {
    return _open;
}

- (void)streamStarted {
    [self refreshCapabilities];
    [self startPendingSteamLaunch];
    [self openPendingSteamPage];
}

#pragma mark Steam launch (Top Shelf)

static NSInteger gPendingLaunchAppId;
static NSString* gPendingLaunchName;
static BOOL gPendingLaunchReplace;
static NSInteger gPendingPageAppId;

+ (void)setPendingSteamPage:(NSInteger)appId {
    gPendingPageAppId = appId;
}

- (void)openPendingSteamPage {
    NSInteger appId = gPendingPageAppId;
    gPendingPageAppId = 0;
    if (appId == 0) {
        return;
    }
    [_client openSteamPage:appId completion:^(NSInteger statusCode, NSString* error) {
        if (statusCode != 200 && statusCode != 404) {
            [self showBanner:[NSString stringWithFormat:@"The game's page could not be shown: %@", error ?: @"unexpected answer"]
                       error:YES sticky:NO];
        } // 404: an older host without the endpoint; Big Picture is shown as it is
    }];
}

+ (void)setPendingSteamLaunch:(NSInteger)appId name:(NSString*)name replace:(BOOL)replace {
    gPendingLaunchAppId = appId;
    gPendingLaunchName = [name copy];
    gPendingLaunchReplace = replace;
}

- (void)startPendingSteamLaunch {
    NSInteger appId = gPendingLaunchAppId;
    NSString* name = gPendingLaunchName.length > 0 ? gPendingLaunchName : @"the game";
    BOOL replace = gPendingLaunchReplace;
    gPendingLaunchAppId = 0;
    gPendingLaunchName = nil;
    if (appId == 0) {
        return;
    }
    // Cover the stream until the game is in front: closing one game and
    // starting another passes through Big Picture and the bare desktop.
    [self showLaunchCover:appId name:name];
    [_client launchSteamApp:appId replace:replace completion:^(GLSteamLaunchAnswer* answer, NSString* error) {
        if ([answer.result isEqualToString:@"already_running"]) {
            [self hideLaunchCoverAfter:0];
            return;
        }
        if (answer.anotherGameRunning) {
            NSString* other = answer.gameName.length > 0 ? answer.gameName : @"Another game";
            [self hideLaunchCoverAfter:0];
            [self showBanner:[NSString stringWithFormat:@"%@ is running, so %@ was not started. Quit it from the menu (hold Select) first.", other, name]
                       error:YES sticky:NO];
            return;
        }
        if (error != nil || answer.result.length == 0) {
            [self hideLaunchCoverAfter:0];
            [self showBanner:[NSString stringWithFormat:@"%@ did not start: %@", name, error ?: @"unexpected answer"] error:YES sticky:NO];
            return;
        }
        [self pollLaunchOf:appId name:name attempt:0 inFrontSince:0];
    }];
}

// The new game's own window is in front, not Big Picture, Steam or the desktop.
static BOOL GLGameWindowInFront(GLHostStatus* status) {
    NSString* process = status.foregroundProcess.lowercaseString;
    return !status.bigPicture && process.length > 0 && ![process hasPrefix:@"explorer"] && ![process hasPrefix:@"steam"];
}

// Steam sets the running app id a few seconds after the launch (minutes when
// it updates the game first); quit_state shows a replace in progress. The
// cover lifts once the game's window has been in front for a moment, or after
// kCoverLimit seconds (a game Steam updates first: Big Picture shows the
// download).
- (void)pollLaunchOf:(NSInteger)appId name:(NSString*)name attempt:(NSInteger)attempt inFrontSince:(NSInteger)inFrontSince {
    static const NSInteger kLaunchPollLimit = 90;
    static const NSInteger kCoverLimit = 45;
    static const NSInteger kSettle = 2; // polls the window must stay in front
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self->_viewController == nil) {
            return; // stream gone
        }
        [self->_client fetchStatus:^(GLHostStatus* status, NSString* error) {
            if ([status.quitResult isEqualToString:@"failed"] && !status.quitInProgress) {
                [self hideLaunchCoverAfter:0];
                [self showBanner:@"The running game could not be closed, so nothing was started." error:YES sticky:NO];
                return;
            }
            BOOL started = status.steamAppId == appId;
            // 1-based poll number since which the game's window is in front, 0 = not.
            NSInteger since = (started && GLGameWindowInFront(status)) ? (inFrontSince ?: attempt + 1) : 0;
            if (since != 0 && attempt + 1 - since >= kSettle) {
                [self hideLaunchCoverAfter:0.3];
                return;
            }
            if (attempt + 1 >= kLaunchPollLimit) {
                [self hideLaunchCoverAfter:0];
                if (!started) {
                    [self showBanner:[NSString stringWithFormat:@"%@ has not started yet. Steam may be updating it.", name] error:NO sticky:NO];
                }
                return;
            }
            if (attempt + 1 == kCoverLimit && self->_coverView != nil) {
                [self hideLaunchCoverAfter:0];
                [self showBanner:[NSString stringWithFormat:@"Still starting %@…", name] error:NO sticky:NO];
            } else if (status.quitInProgress) {
                [self setLaunchCoverDetail:@"Closing the other game…"];
            } else if (started) {
                [self setLaunchCoverDetail:@"Almost there…"];
            } else if (attempt >= 8) {
                [self setLaunchCoverDetail:@"Waiting for Steam…"];
            }
            [self pollLaunchOf:appId name:name attempt:attempt + 1 inFrontSince:since];
        }];
    });
}

#pragma mark Launch cover

- (void)showLaunchCover:(NSInteger)appId name:(NSString*)name {
    UIView* host = _viewController.view;
    if (host == nil) {
        return;
    }
    [_coverView removeFromSuperview];
    _coverGeneration++;

    UIView* cover = [[UIView alloc] init];
    cover.backgroundColor = UIColor.blackColor;
    cover.translatesAutoresizingMaskIntoConstraints = NO;
    cover.userInteractionEnabled = NO; // the menu and the stream keep their input

    UIImage* art = nil;
#if TARGET_OS_TV
    GLSharedContainer* container = [GLSharedContainer sharedContainer];
    if ([container hasArtForAppId:appId kind:GLSteamArtPortrait]) {
        art = [UIImage imageWithContentsOfFile:[container artURLForAppId:appId kind:GLSteamArtPortrait].path];
    }
#endif
    UIImageView* poster = [[UIImageView alloc] initWithImage:art];
    poster.contentMode = UIViewContentModeScaleAspectFill;
    poster.clipsToBounds = YES;
    poster.layer.cornerRadius = GLIsTV() ? 16 : 10;
    poster.hidden = art == nil;

    UILabel* title = [[UILabel alloc] init];
    title.text = [NSString stringWithFormat:@"Starting %@", name];
    title.textColor = UIColor.whiteColor;
    title.font = GLFont(48, 24, UIFontWeightBold);
    title.textAlignment = NSTextAlignmentCenter;
    title.numberOfLines = 2;

    UILabel* detail = [[UILabel alloc] init];
    detail.textColor = [UIColor colorWithWhite:0.7 alpha:1];
    detail.font = GLFont(30, 15, UIFontWeightRegular);
    detail.textAlignment = NSTextAlignmentCenter;
    detail.text = @" ";

    UIActivityIndicatorView* spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    spinner.color = UIColor.whiteColor;
    [spinner startAnimating];

    UIStackView* stack = [[UIStackView alloc] initWithArrangedSubviews:@[ poster, title, spinner, detail ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = GLIsTV() ? 36 : 16;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [cover addSubview:stack];
    [host addSubview:cover];

    CGFloat posterHeight = GLIsTV() ? 450 : 220;
    [NSLayoutConstraint activateConstraints:@[
        [cover.topAnchor constraintEqualToAnchor:host.topAnchor],
        [cover.bottomAnchor constraintEqualToAnchor:host.bottomAnchor],
        [cover.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],
        [cover.trailingAnchor constraintEqualToAnchor:host.trailingAnchor],
        [stack.centerXAnchor constraintEqualToAnchor:cover.centerXAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:cover.centerYAnchor],
        [stack.widthAnchor constraintLessThanOrEqualToAnchor:cover.widthAnchor multiplier:0.8],
        [poster.heightAnchor constraintEqualToConstant:posterHeight],
        [poster.widthAnchor constraintEqualToConstant:posterHeight * 2 / 3],
    ]];
    _coverView = cover;
    _coverDetail = detail;
    [_bannerLabel removeFromSuperview];
    _bannerLabel = nil;
    [self bringOverlaysToFront];
}

- (void)setLaunchCoverDetail:(NSString*)text {
    _coverDetail.text = text;
}

- (void)hideLaunchCoverAfter:(NSTimeInterval)delay {
    UIView* cover = _coverView;
    if (cover == nil) {
        return;
    }
    NSUInteger generation = _coverGeneration;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (generation != self->_coverGeneration) {
            return;
        }
        self->_coverView = nil;
        self->_coverDetail = nil;
        [UIView animateWithDuration:0.5 animations:^{
            cover.alpha = 0;
        } completion:^(BOOL finished) {
            [cover removeFromSuperview];
        }];
    });
}

// The menu, the hold ring and banners stay above the cover.
- (void)bringOverlaysToFront {
    UIView* host = _viewController.view;
    if (_backdrop.superview == host) [host bringSubviewToFront:_backdrop];
    if (_panel.superview == host) [host bringSubviewToFront:_panel];
    if (_holdView.superview == host) [host bringSubviewToFront:_holdView];
}

- (void)showBanner:(NSString*)text error:(BOOL)error sticky:(BOOL)sticky {
    UIView* host = _viewController.view;
    if (host == nil) {
        return;
    }
    if (_bannerLabel == nil) {
        _bannerLabel = [[GLPaddedLabel alloc] init];
        _bannerLabel.numberOfLines = 2;
        _bannerLabel.textAlignment = NSTextAlignmentCenter;
        _bannerLabel.textColor = UIColor.whiteColor;
        _bannerLabel.font = GLFont(30, 15, UIFontWeightSemibold);
        _bannerLabel.layer.cornerRadius = GLIsTV() ? 18 : 10;
        _bannerLabel.layer.masksToBounds = YES;
        _bannerLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [host addSubview:_bannerLabel];
        [NSLayoutConstraint activateConstraints:@[
            [_bannerLabel.centerXAnchor constraintEqualToAnchor:host.centerXAnchor],
            [_bannerLabel.topAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.topAnchor constant:(GLIsTV() ? 40 : 12)],
            [_bannerLabel.widthAnchor constraintLessThanOrEqualToAnchor:host.widthAnchor multiplier:0.7],
        ]];
    }
    [host bringSubviewToFront:_bannerLabel];
    _bannerLabel.text = text;
    _bannerLabel.backgroundColor = error ? [GLDestructiveColor() colorWithAlphaComponent:0.9] : [UIColor colorWithWhite:0.1 alpha:0.85];
    _bannerLabel.alpha = 1;
    NSUInteger generation = ++_bannerGeneration;
    if (!sticky) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((error ? 8 : 4) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (generation == self->_bannerGeneration) {
                [UIView animateWithDuration:0.4 animations:^{ self->_bannerLabel.alpha = 0; }];
            }
        });
    }
}

#pragma mark Hold ring

- (void)showHoldProgress:(NSTimeInterval)holdTime {
    if (_open) {
        return;
    }
    UIView* host = _viewController.view;
    if (_holdView == nil) {
        _holdView = [[GLHoldProgressView alloc] init];
        _holdView.translatesAutoresizingMaskIntoConstraints = NO;
        [host addSubview:_holdView];
        [NSLayoutConstraint activateConstraints:@[
            [_holdView.centerXAnchor constraintEqualToAnchor:host.centerXAnchor],
            [_holdView.bottomAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.bottomAnchor constant:(GLIsTV() ? -60 : -24)],
        ]];
    }
    [host bringSubviewToFront:_holdView];
    [_holdView startWithDuration:holdTime];
}

- (void)hideHoldProgress {
    [_holdView stop];
}

#pragma mark Open and close

- (void)open {
    if (_open || _viewController == nil) {
        return;
    }
    _open = YES;
    _openGeneration++;
    _confirming = GLMenuItemNone;
    _selected = GLMenuItemResume;
    if (!_busy) {
        _message = nil;
    }
    [self hideHoldProgress];

    [self buildViewsIfNeeded];
    UIView* host = _viewController.view;
    _backdrop.frame = host.bounds;
    [host addSubview:_backdrop];
    _backdrop.alpha = 0;
    [UIView animateWithDuration:0.15 animations:^{ self->_backdrop.alpha = 1; }];

    [self render];
    [_delegate streamMenuDidOpen];
#if !TARGET_OS_TV
    [_panel becomeFirstResponder];
#endif

    [self refreshCapabilities];
    __weak GLStreamMenuOverlay* weakSelf = self;
    _statusTimer = [NSTimer scheduledTimerWithTimeInterval:kStatusRefreshInterval repeats:YES block:^(NSTimer* timer) {
        [weakSelf refreshStatus];
    }];
}

- (void)close {
    if (!_open) {
        return;
    }
    _open = NO;
    [_statusTimer invalidate];
    _statusTimer = nil;
    _confirming = GLMenuItemNone;

#if !TARGET_OS_TV
    [_panel resignFirstResponder];
#endif
    UIView* backdrop = _backdrop;
    [UIView animateWithDuration:0.12 animations:^{ backdrop.alpha = 0; } completion:^(BOOL finished) {
        if (!self->_open) {
            [backdrop removeFromSuperview];
        }
    }];
    [_delegate streamMenuDidClose];
}

- (void)cancel {
    if (!_open) {
        return;
    }
    if (_confirming != GLMenuItemNone) {
        _selected = _confirming;
        _confirming = GLMenuItemNone;
        [self render];
        return;
    }
    [self close];
}

#pragma mark Input

- (void)controllerButtonsPressed:(int)buttons {
    if (!_open) {
        return;
    }
    // Select closes the menu from anywhere, as on Steam Link.
    if (buttons & BACK_FLAG) {
        [self close];
        return;
    }
#if TARGET_OS_TV
    // On tvOS the focus engine moves and chooses (d-pad, stick, A, B) for
    // controllers as well as the Siri Remote.
    return;
#else
    if (buttons & PLAY_FLAG) {
        [self close];
        return;
    }
    if (buttons & UP_FLAG) {
        [self moveSelection:-1];
    }
    else if (buttons & DOWN_FLAG) {
        [self moveSelection:1];
    }
    if (buttons & A_FLAG) {
        [self activateSelection];
    }
    else if (buttons & B_FLAG) {
        [self cancel];
    }
#endif
}

- (NSArray<GLMenuRow*>*)enabledRows {
    NSMutableArray* rows = [NSMutableArray array];
    for (GLMenuRow* row in _rows) {
        if (row.enabled) {
            [rows addObject:row];
        }
    }
    return rows;
}

- (void)moveSelection:(NSInteger)delta {
    NSArray<GLMenuRow*>* rows = [self enabledRows];
    if (rows.count == 0) {
        return;
    }
    NSInteger index = 0;
    for (NSInteger i = 0; i < (NSInteger)rows.count; i++) {
        if (rows[i].item == _selected) {
            index = i;
            break;
        }
    }
    index = MAX(0, MIN((NSInteger)rows.count - 1, index + delta));
    _selected = rows[index].item;
    [self updateSelection];
}

- (void)activateSelection {
    for (GLMenuRow* row in _rows) {
        if (row.item == _selected && row.enabled) {
            [self choose:row.item];
            return;
        }
    }
}

- (void)rowTapped:(GLMenuRow*)row {
    _selected = row.item;
    [self updateSelection];
    [self choose:row.item];
}

- (void)updateSelection {
    for (GLMenuRow* row in _rows) {
        row.selectedRow = !GLIsTV() && row.item == _selected;
        if (row.selectedRow) {
            [_rowScroll scrollRectToVisible:[_rowScroll convertRect:row.bounds fromView:row] animated:YES];
        }
    }
}

- (UIView*)preferredFocusView {
    if (!_open) {
        return nil;
    }
    for (GLMenuRow* row in _rows) {
        if (row.item == _selected && row.enabled) {
            return row;
        }
    }
    return [self enabledRows].firstObject;
}

#pragma mark Actions

- (NSString*)gameName {
    return _status.gameName.length > 0 ? _status.gameName : @"the game";
}

- (void)choose:(GLMenuItem)item {
    switch (item) {
        case GLMenuItemResume:
            [self close];
            break;

        case GLMenuItemDisconnect:
            [self close];
            [_delegate streamMenuRequestsDisconnect];
            break;

        case GLMenuItemFocusSteam: {
            [self run:GLHostActionFocusSteam busyMessage:@"Bringing back Big Picture…" then:^(GLHostActionResult* result) {
                // Done: get out of the way so Big Picture is visible.
                [self close];
            }];
            break;
        }

        case GLMenuItemCancelSleep: {
            [self run:GLHostActionCancelSleep busyMessage:@"Cancelling sleep…" then:^(GLHostActionResult* result) {
                [self showMessage:[result.result isEqualToString:@"cancelled"] ? @"Sleep cancelled." : @"No sleep was pending."
                            error:NO];
                [self refreshStatus];
            }];
            break;
        }

        case GLMenuItemCloseWindow:
        case GLMenuItemQuitGame:
        case GLMenuItemSleep:
            _confirming = item;
            _selected = GLMenuItemBack;
            [self render];
            break;

        case GLMenuItemBack:
            [self cancel];
            break;

        case GLMenuItemConfirm: {
            GLMenuItem confirmed = _confirming;
            _confirming = GLMenuItemNone;
            _selected = confirmed;
            [self runConfirmed:confirmed];
            break;
        }

        case GLMenuItemNone:
            break;
    }
}

- (void)runConfirmed:(GLMenuItem)item {
    switch (item) {
        case GLMenuItemQuitGame: {
            NSString* game = [self gameName];
            [self run:GLHostActionQuitGame busyMessage:[NSString stringWithFormat:@"Asking the host to quit %@…", game] then:^(GLHostActionResult* result) {
                if ([result.result isEqualToString:@"no_game"]) {
                    [self showMessage:@"No game was running." error:NO];
                    [self refreshStatus];
                    return;
                }
                if (![self->_caps allows:GLHostActionStatus]) {
                    [self showMessage:[NSString stringWithFormat:@"Quitting %@. Big Picture comes back when it has closed.", game] error:NO];
                    return;
                }
                self->_busy = YES;
                self->_quitPolls = 0;
                [self showMessage:[NSString stringWithFormat:@"Closing %@…", game] error:NO];
                [self pollQuit:game];
            }];
            break;
        }

        case GLMenuItemSleep: {
            [self run:GLHostActionSleep busyMessage:@"Asking the host to sleep…" then:^(GLHostActionResult* result) {
                self->_hostSleeping = YES;
                NSInteger seconds = result.sleepIn >= 0 ? result.sleepIn : 3;
                [self showMessage:[NSString stringWithFormat:@"The host sleeps in %ld s. The stream will end.", (long)seconds] error:NO];
                [self->_delegate streamMenuHostWillSleep];
            }];
            break;
        }

        case GLMenuItemCloseWindow: {
            NSString* title = _status.foreground.length > 0 ? _status.foreground : @"the window";
            [self run:GLHostActionCloseWindow busyMessage:@"Closing the window…" then:^(GLHostActionResult* result) {
                [self showMessage:[NSString stringWithFormat:@"Closed “%@”.", title] error:NO];
                [self refreshStatus];
            }];
            break;
        }

        default:
            [self render];
            break;
    }
}

- (void)pollQuit:(NSString*)game {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self->_client fetchStatus:^(GLHostStatus* status, NSString* error) {
            self->_quitPolls++;
            if (status != nil) {
                self->_status = status;
            }
            if (status != nil && !status.quitInProgress) {
                self->_busy = NO;
                NSString* message;
                BOOL failed = NO;
                if ([status.quitResult isEqualToString:@"closed"]) {
                    message = [NSString stringWithFormat:@"%@ closed.", game];
                }
                else if ([status.quitResult isEqualToString:@"killed"]) {
                    message = [NSString stringWithFormat:@"%@ did not close, so the host ended it.", game];
                }
                else if ([status.quitResult isEqualToString:@"no_game"]) {
                    message = @"No game was running.";
                }
                else {
                    message = [NSString stringWithFormat:@"The host could not quit %@.", game];
                    failed = YES;
                }
                self->_selected = GLMenuItemResume;
                [self showMessage:message error:failed];
                return;
            }
            if (self->_quitPolls >= kQuitPollLimit) {
                self->_busy = NO;
                [self showMessage:error ?: [NSString stringWithFormat:@"%@ is still closing.", game] error:YES];
                return;
            }
            [self pollQuit:game];
        }];
    });
}

// Runs one action with the menu busy, reporting a failure in the menu.
- (void)run:(NSString*)action busyMessage:(NSString*)busyMessage then:(void (^)(GLHostActionResult* result))then {
    _busy = YES;
    [self showMessage:busyMessage error:NO];
    [_client runAction:action completion:^(GLHostActionResult* result, NSString* error) {
        self->_busy = NO;
        if (error != nil || result == nil) {
            [self showMessage:error ?: @"The host gave an answer GameLink does not understand." error:YES];
            return;
        }
        then(result);
        [self render];
    }];
}

- (void)showMessage:(NSString*)message error:(BOOL)error {
    _message = message;
    _messageIsError = error;
    [self render];
}

#pragma mark Host state

- (void)refreshCapabilities {
    if (_loadingCaps) {
        return;
    }
    _loadingCaps = YES;
    [self render];
    [_client fetchCapabilities:^(GLHostCapabilities* caps, NSString* error) {
        self->_loadingCaps = NO;
        if (caps != nil) {
            self->_caps = caps;
            self->_capsError = nil;
        }
        else if (self->_caps == nil) {
            self->_capsError = error;
        }
        [self refreshStatus];
        [self render];
    }];
}

- (void)refreshStatus {
    if (![_caps allows:GLHostActionStatus]) {
        return;
    }
    [_client fetchStatus:^(GLHostStatus* status, NSString* error) {
        if (status != nil) {
            self->_status = status;
        }
        else if (self->_message == nil && self->_open) {
            [self showMessage:error error:YES];
            return;
        }
        [self render];
    }];
}

#pragma mark Views

- (void)buildViewsIfNeeded {
    if (_backdrop != nil) {
        return;
    }
    BOOL tv = GLIsTV();

    _backdrop = [[UIView alloc] init];
    _backdrop.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
    _backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    UITapGestureRecognizer* outsideTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(backdropTapped:)];
    [_backdrop addGestureRecognizer:outsideTap];

    _panel = [[GLMenuPanel alloc] init];
    _panel.overlay = self;
    _panel.translatesAutoresizingMaskIntoConstraints = NO;
    _panel.layer.cornerRadius = tv ? 32 : 20;
    _panel.clipsToBounds = YES;
    [_backdrop addSubview:_panel];

    UIVisualEffectView* blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
    blur.translatesAutoresizingMaskIntoConstraints = NO;
    [_panel addSubview:blur];

    _brandLabel = [[UILabel alloc] init];
    _brandLabel.text = @"GAMELINK";
    _brandLabel.font = GLFont(22, 12, UIFontWeightSemibold);
    _brandLabel.textColor = [UIColor colorWithWhite:1 alpha:0.55];

    _titleLabel = [[UILabel alloc] init];
    _titleLabel.font = GLFont(40, 22, UIFontWeightBold);
    _titleLabel.textColor = UIColor.whiteColor;
    _titleLabel.numberOfLines = 2;

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _spinner.color = UIColor.whiteColor;
    _spinner.hidesWhenStopped = YES;

    _statusLabel = [[UILabel alloc] init];
    _statusLabel.font = GLFont(26, 14, UIFontWeightRegular);
    _statusLabel.numberOfLines = 3;

    UIStackView* statusRow = [[UIStackView alloc] initWithArrangedSubviews:@[_spinner, _statusLabel]];
    statusRow.spacing = tv ? 14 : 8;
    statusRow.alignment = UIStackViewAlignmentCenter;

    UIStackView* header = [[UIStackView alloc] initWithArrangedSubviews:@[_brandLabel, _titleLabel, statusRow]];
    header.axis = UILayoutConstraintAxisVertical;
    header.spacing = tv ? 6 : 3;
    header.translatesAutoresizingMaskIntoConstraints = NO;
    [_panel addSubview:header];

    _rowStack = [[UIStackView alloc] init];
    _rowStack.axis = UILayoutConstraintAxisVertical;
    _rowStack.spacing = tv ? 12 : 6;
    _rowStack.translatesAutoresizingMaskIntoConstraints = NO;

    _rowScroll = [[UIScrollView alloc] init];
    _rowScroll.translatesAutoresizingMaskIntoConstraints = NO;
    _rowScroll.showsVerticalScrollIndicator = NO;
    _rowScroll.clipsToBounds = !tv; // room for the focus zoom on tvOS
    [_rowScroll addSubview:_rowStack];
    [_panel addSubview:_rowScroll];

    CGFloat pad = tv ? 40 : 20;
    CGFloat maxWidth = tv ? 860 : 460;
    UILayoutGuide* safe = _backdrop.safeAreaLayoutGuide;
    NSLayoutConstraint* preferredWidth = [_panel.widthAnchor constraintEqualToConstant:maxWidth];
    preferredWidth.priority = UILayoutPriorityDefaultHigh;
    // The rows scroll when the panel is taller than the screen (iPhone in
    // landscape): below the labels' compression resistance, so the list shrinks
    // instead of the rows or the header.
    NSLayoutConstraint* fitRows = [_rowScroll.heightAnchor constraintEqualToAnchor:_rowStack.heightAnchor];
    fitRows.priority = UILayoutPriorityDefaultHigh - 1;
    for (UIView* view in @[_brandLabel, _titleLabel, _statusLabel]) {
        [view setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisVertical];
    }

    [NSLayoutConstraint activateConstraints:@[
        [_panel.centerXAnchor constraintEqualToAnchor:_backdrop.centerXAnchor],
        [_panel.centerYAnchor constraintEqualToAnchor:_backdrop.centerYAnchor],
        preferredWidth,
        [_panel.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:16],
        [_panel.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-16],
        [_panel.topAnchor constraintGreaterThanOrEqualToAnchor:safe.topAnchor constant:12],
        [_panel.bottomAnchor constraintLessThanOrEqualToAnchor:safe.bottomAnchor constant:-12],

        [blur.topAnchor constraintEqualToAnchor:_panel.topAnchor],
        [blur.bottomAnchor constraintEqualToAnchor:_panel.bottomAnchor],
        [blur.leadingAnchor constraintEqualToAnchor:_panel.leadingAnchor],
        [blur.trailingAnchor constraintEqualToAnchor:_panel.trailingAnchor],

        [header.topAnchor constraintEqualToAnchor:_panel.topAnchor constant:pad],
        [header.leadingAnchor constraintEqualToAnchor:_panel.leadingAnchor constant:pad],
        [header.trailingAnchor constraintEqualToAnchor:_panel.trailingAnchor constant:-pad],

        [_rowScroll.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:(tv ? 28 : 16)],
        [_rowScroll.leadingAnchor constraintEqualToAnchor:_panel.leadingAnchor constant:pad],
        [_rowScroll.trailingAnchor constraintEqualToAnchor:_panel.trailingAnchor constant:-pad],
        [_rowScroll.bottomAnchor constraintEqualToAnchor:_panel.bottomAnchor constant:-pad],
        fitRows,

        [_rowStack.topAnchor constraintEqualToAnchor:_rowScroll.contentLayoutGuide.topAnchor],
        [_rowStack.bottomAnchor constraintEqualToAnchor:_rowScroll.contentLayoutGuide.bottomAnchor],
        [_rowStack.leadingAnchor constraintEqualToAnchor:_rowScroll.contentLayoutGuide.leadingAnchor],
        [_rowStack.trailingAnchor constraintEqualToAnchor:_rowScroll.contentLayoutGuide.trailingAnchor],
        [_rowStack.widthAnchor constraintEqualToAnchor:_rowScroll.frameLayoutGuide.widthAnchor],
    ]];
}

- (void)backdropTapped:(UITapGestureRecognizer*)recognizer {
    // A tap outside the panel resumes; one on the panel is ignored.
    CGPoint point = [recognizer locationInView:_panel];
    if (![_panel pointInside:point withEvent:nil]) {
        [self close];
    }
}

- (NSArray<GLMenuRowSpec*>*)rowSpecs {
    NSMutableArray<GLMenuRowSpec*>* specs = [NSMutableArray array];
    void (^add)(GLMenuItem, NSString*, NSString*, BOOL, BOOL) = ^(GLMenuItem item, NSString* title, NSString* detail, BOOL destructive, BOOL hostAction) {
        GLMenuRowSpec* spec = [[GLMenuRowSpec alloc] init];
        spec.item = item;
        spec.title = title;
        spec.detail = detail;
        spec.destructive = destructive;
        spec.hostAction = hostAction;
        [specs addObject:spec];
    };

    if (_confirming != GLMenuItemNone) {
        NSString* confirm = _confirming == GLMenuItemQuitGame ? @"Force-Quit"
            : _confirming == GLMenuItemSleep ? @"Sleep"
            : @"Close Window";
        add(GLMenuItemBack, @"Cancel", nil, NO, NO);
        add(GLMenuItemConfirm, confirm, nil, YES, YES);
        return specs;
    }

    add(GLMenuItemResume, @"Resume", nil, NO, NO);
    if ([_caps allows:GLHostActionFocusSteam]) {
        add(GLMenuItemFocusSteam, @"Bring Back Big Picture", @"Put Steam Big Picture in front", NO, YES);
    }
    if ([_caps allows:GLHostActionCloseWindow] && _status.foreground.length > 0 &&
        ![_status.foregroundProcess.lowercaseString hasPrefix:@"steam"]) {
        add(GLMenuItemCloseWindow, @"Close Window in Front", _status.foreground, NO, YES);
    }
    if ([_caps allows:GLHostActionQuitGame] && (_status == nil || _status.gameRunning || _status.quitInProgress)) {
        add(GLMenuItemQuitGame, @"Force-Quit Game", _status.gameName.length > 0 ? _status.gameName : nil, YES, YES);
    }
    if ([_caps allows:GLHostActionCancelSleep] && _status.sleepPending) {
        add(GLMenuItemCancelSleep, @"Cancel Sleep",
            _status.sleepIn >= 0 ? [NSString stringWithFormat:@"The host sleeps in %ld s", (long)_status.sleepIn] : nil, NO, YES);
    }
    if ([_caps allows:GLHostActionSleep]) {
        add(GLMenuItemSleep, @"Sleep Host", @"Ends the stream", YES, YES);
    }
    add(GLMenuItemDisconnect, @"Disconnect", nil, NO, NO);
    return specs;
}

- (NSString*)titleText {
    switch (_confirming) {
        case GLMenuItemQuitGame:
            return @"Force-quit the game?";
        case GLMenuItemSleep:
            return @"Put the host to sleep?";
        case GLMenuItemCloseWindow:
            return @"Close the window in front?";
        default:
            break;
    }
    if (_status != nil) {
        return _status.gameRunning && _status.gameName.length > 0 ? _status.gameName : @"Steam Big Picture";
    }
    return _config.appName.length > 0 ? _config.appName : @"GameLink";
}

// The line under the title, and whether it is a warning.
- (NSString*)statusTextIsWarning:(BOOL*)warning {
    *warning = NO;
    switch (_confirming) {
        case GLMenuItemQuitGame:
            return [NSString stringWithFormat:@"%@ closes without saving. Steam keeps running and Big Picture comes back.",
                    _status.gameName.length > 0 ? _status.gameName : @"The game"];
        case GLMenuItemSleep:
            return @"The stream ends and the host sleeps 3 s later. Connecting again wakes it.";
        case GLMenuItemCloseWindow:
            if (_status.foreground.length > 0) {
                return [NSString stringWithFormat:@"“%@” (%@) gets the same request as Alt+F4.", _status.foreground, _status.foregroundProcess];
            }
            return @"The window in front gets the same request as Alt+F4.";
        default:
            break;
    }
    if (_message != nil) {
        *warning = _messageIsError;
        return _message;
    }
    if (_status.sleepPending && _status.sleepIn >= 0) {
        *warning = YES;
        return [NSString stringWithFormat:@"The host sleeps in %ld s.", (long)_status.sleepIn];
    }
    if (_caps == nil) {
        if (_loadingCaps) {
            return @"Checking the host…";
        }
        if (_capsError != nil) {
            *warning = YES;
            return [NSString stringWithFormat:@"Host actions unavailable. %@", _capsError];
        }
        return nil;
    }
    if (!_caps.isGameLinkHost) {
        return @"This host is not a GameLink host, so it offers no actions.";
    }
    if (!_caps.actionsEnabled) {
        return @"Host actions are off on this host (gamelink_actions).";
    }
    if (_caps.permittedActions.count == 0) {
        return @"This device may not run host actions (gamelink_permissions.json).";
    }
    return nil;
}

- (void)render {
    if (_backdrop == nil) {
        return;
    }
    _titleLabel.text = [self titleText];
    BOOL warning = NO;
    NSString* status = [self statusTextIsWarning:&warning];
    _statusLabel.text = status;
    _statusLabel.textColor = warning ? GLWarningColor() : [UIColor colorWithWhite:1 alpha:0.7];
    _statusLabel.superview.hidden = status.length == 0;
    if (_busy || (_loadingCaps && _caps == nil)) {
        [_spinner startAnimating];
    }
    else {
        [_spinner stopAnimating];
    }

    NSArray<GLMenuRowSpec*>* specs = [self rowSpecs];
    BOOL sameItems = specs.count == _rows.count;
    for (NSUInteger i = 0; sameItems && i < specs.count; i++) {
        sameItems = _rows[i].item == specs[i].item;
    }

    if (!sameItems) {
        for (GLMenuRow* row in _rows) {
            [row removeFromSuperview];
        }
        NSMutableArray* rows = [NSMutableArray array];
        __weak GLStreamMenuOverlay* weakSelf = self;
        for (GLMenuRowSpec* spec in specs) {
            GLMenuRow* row = [[GLMenuRow alloc] init];
            row.item = spec.item;
            [row addTarget:self action:@selector(rowTapped:) forControlEvents:UIControlEventPrimaryActionTriggered];
            row.onFocus = ^(GLMenuRow* focused) {
                GLStreamMenuOverlay* strongSelf = weakSelf;
                if (strongSelf != nil) {
                    strongSelf->_selected = focused.item;
                }
            };
            [_rowStack addArrangedSubview:row];
            [rows addObject:row];
        }
        _rows = rows;
    }

    for (NSUInteger i = 0; i < specs.count; i++) {
        GLMenuRowSpec* spec = specs[i];
        GLMenuRow* row = _rows[i];
        [row setTitle:spec.title detail:spec.detail];
        row.destructive = spec.destructive;
        row.enabled = !(spec.hostAction && (_busy || _hostSleeping));
    }

    // Keep the selection on an enabled row.
    BOOL selectionValid = NO;
    for (GLMenuRow* row in _rows) {
        selectionValid |= (row.item == _selected && row.enabled);
    }
    if (!selectionValid) {
        _selected = [self enabledRows].firstObject.item;
    }
    [self updateSelection];

#if TARGET_OS_TV
    if (_open && !sameItems) {
        [_viewController setNeedsFocusUpdate];
        [_viewController updateFocusIfNeeded];
    }
#endif
}

@end
