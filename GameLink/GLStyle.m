//
//  GLStyle.m
//  GameLink
//

#import "GLStyle.h"
#import <objc/runtime.h>

BOOL GLStyleIsTV(void) {
    return UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomTV;
}

UIFont* GLStyleFont(UIFontTextStyle style, UIFontWeight weight) {
    UIFont* base = [UIFont preferredFontForTextStyle:style];
    UIFontDescriptor* descriptor = [base.fontDescriptor fontDescriptorByAddingAttributes:@{
        UIFontDescriptorTraitsAttribute: @{ UIFontWeightTrait: @(weight) },
    }];
    return [UIFont fontWithDescriptor:descriptor size:0];
}

#pragma mark - Text roles

// tvOS sizes at 1080p: Title 2 57, Headline 38, Callout 31, Body 29, Caption 2 23,
// Footnote 23. iOS: Large Title 34, Title 3 20, Headline 17, Body 17, Caption 2 11,
// Footnote 13 (the Mac shows them at 77%).
#if TARGET_OS_TV
UIFont* GLFontHero(void)      { return GLStyleFont(UIFontTextStyleTitle2, UIFontWeightBold); }
#else
UIFont* GLFontHero(void)      { return GLStyleFont(UIFontTextStyleLargeTitle, UIFontWeightBold); }
#endif
UIFont* GLFontTitle(void)     { return GLStyleFont(GLStyleIsTV() ? UIFontTextStyleHeadline : UIFontTextStyleTitle3, UIFontWeightBold); }
UIFont* GLFontButton(void)    { return GLStyleFont(GLStyleIsTV() ? UIFontTextStyleCallout : UIFontTextStyleHeadline, UIFontWeightSemibold); }
UIFont* GLFontRowTitle(void)  { return GLStyleFont(GLStyleIsTV() ? UIFontTextStyleCallout : UIFontTextStyleBody, UIFontWeightSemibold); }
UIFont* GLFontRowDetail(void) { return GLStyleFont(UIFontTextStyleFootnote, UIFontWeightRegular); }
UIFont* GLFontBody(void)      { return GLStyleFont(UIFontTextStyleBody, UIFontWeightRegular); }
UIFont* GLFontEyebrow(void)   { return GLStyleFont(UIFontTextStyleCaption2, UIFontWeightSemibold); }

#pragma mark - Colours

UIColor* GLColorText(void)              { return UIColor.whiteColor; }
UIColor* GLColorSecondaryText(void)     { return [UIColor colorWithWhite:1 alpha:0.65]; }
UIColor* GLColorTertiaryText(void)      { return [UIColor colorWithWhite:1 alpha:0.5]; }
UIColor* GLColorFill(void)              { return [UIColor colorWithWhite:1 alpha:0.1]; }
UIColor* GLColorLit(void)               { return UIColor.whiteColor; }
UIColor* GLColorLitText(void)           { return UIColor.blackColor; }
UIColor* GLColorLitSecondaryText(void)  { return [UIColor colorWithWhite:0.3 alpha:1]; }
UIColor* GLColorDestructive(void)       { return [UIColor colorWithRed:1.0 green:0.42 blue:0.40 alpha:1]; }
UIColor* GLColorDestructiveLit(void)    { return [UIColor colorWithRed:0.80 green:0.12 blue:0.10 alpha:1]; }
UIColor* GLColorWarning(void)           { return [UIColor colorWithRed:1.0 green:0.62 blue:0.32 alpha:1]; }
UIColor* GLColorBackground(void)        { return [UIColor colorWithRed:0.02 green:0.03 blue:0.08 alpha:1]; }

#pragma mark - Metrics

CGFloat GLMetricGutter(void)       { return GLStyleIsTV() ? 40 : 20; }
CGFloat GLMetricRowSpacing(void)   { return GLStyleIsTV() ? 12 : 6; }
CGFloat GLMetricRowHeight(void)    { return GLStyleIsTV() ? 80 : 46; }
CGFloat GLMetricRowRadius(void)    { return GLStyleIsTV() ? 16 : 10; }
CGFloat GLMetricPanelRadius(void)  { return GLStyleIsTV() ? 32 : 20; }
CGFloat GLMetricButtonHeight(void) { return GLStyleIsTV() ? 80 : 44; }
CGFloat GLMetricFocusScale(void)   { return 1.08; }

static void GLApplyLitShadow(CALayer* layer, BOOL lit) {
    layer.shadowColor = UIColor.blackColor.CGColor;
    layer.shadowOpacity = lit && GLStyleIsTV() ? 0.35 : 0;
    layer.shadowRadius = 18;
    layer.shadowOffset = CGSizeMake(0, 12);
}

#pragma mark - GLButton

// A pointer over a control (iPad trackpad, Mac): a lighter fill than at rest.
static UIColor* GLColorHover(void) { return [UIColor colorWithWhite:1 alpha:0.2]; }

// Hover on iPad and Mac: calls back with YES/NO as the pointer enters and leaves.
static void GLAddHover(UIView* view, SEL action) {
#if !TARGET_OS_TV
    UIHoverGestureRecognizer* hover = [[UIHoverGestureRecognizer alloc] initWithTarget:view action:action];
    [view addGestureRecognizer:hover];
#endif
}

@implementation GLButton {
    BOOL _circle;
    BOOL _hovered;
}

+ (instancetype)pillWithTitle:(NSString*)title symbol:(NSString*)symbol {
    GLButton* button = [self buttonWithType:UIButtonTypeCustom];
    [button setupCircle:NO symbol:symbol];
    [button setPillTitle:title];
    return button;
}

+ (instancetype)circleWithSymbol:(NSString*)symbol label:(NSString*)accessibilityLabel {
    GLButton* button = [self buttonWithType:UIButtonTypeCustom];
    [button setupCircle:YES symbol:symbol];
    button.accessibilityLabel = accessibilityLabel;
    return button;
}

- (void)setupCircle:(BOOL)circle symbol:(NSString*)symbol {
    _circle = circle;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.titleLabel.font = GLFontButton();
    self.adjustsImageWhenHighlighted = NO;
    if (symbol != nil) {
        UIImageSymbolConfiguration* config = [UIImageSymbolConfiguration configurationWithFont:GLFontButton() scale:circle ? UIImageSymbolScaleLarge : UIImageSymbolScaleMedium];
        [self setImage:[[UIImage systemImageNamed:symbol withConfiguration:config] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
    }
    CGFloat height = GLMetricButtonHeight();
    if (GLStyleIsTV()) {
        [self.heightAnchor constraintEqualToConstant:height].active = YES;
    } else {
        // Grows with Dynamic Type; never below the touch target.
        [self.heightAnchor constraintGreaterThanOrEqualToConstant:height].active = YES;
    }
    CGFloat vertical = GLStyleIsTV() ? 0 : 10;
    if (circle) {
        if (GLStyleIsTV()) {
            [self.widthAnchor constraintEqualToConstant:height].active = YES;
        } else {
            [self.widthAnchor constraintEqualToAnchor:self.heightAnchor].active = YES;
            self.contentEdgeInsets = UIEdgeInsetsMake(vertical, vertical, vertical, vertical);
        }
    } else {
        CGFloat side = GLStyleIsTV() ? 48 : 22;
        self.contentEdgeInsets = UIEdgeInsetsMake(vertical, side, vertical, side);
        if (symbol != nil) {
            CGFloat gap = GLStyleIsTV() ? 14 : 8;
            self.imageEdgeInsets = UIEdgeInsetsMake(0, -gap / 2, 0, gap / 2);
            self.titleEdgeInsets = UIEdgeInsetsMake(0, gap / 2, 0, -gap / 2);
        }
        [self.widthAnchor constraintGreaterThanOrEqualToConstant:(GLStyleIsTV() ? 260 : 120)].active = YES;
    }
    GLAddHover(self, @selector(hoverChanged:));
    [self refreshAppearance];
}

#if !TARGET_OS_TV
- (void)hoverChanged:(UIHoverGestureRecognizer*)hover {
    _hovered = hover.state == UIGestureRecognizerStateBegan || hover.state == UIGestureRecognizerStateChanged;
    [self refreshColors];
}
#endif

- (void)setPillTitle:(NSString*)title {
    [self setTitle:title forState:UIControlStateNormal];
    self.accessibilityLabel = title;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = self.bounds.size.height / 2;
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
    // Colours switch at once (a title colour changed inside the focus animation
    // stayed white on the white capsule for a while); the lift animates.
    [UIView performWithoutAnimation:^{
        [self refreshColors];
        [self.titleLabel layoutIfNeeded];
    }];
    [coordinator addCoordinatedAnimations:^{
        [self refreshLift];
    } completion:nil];
}

- (void)refreshAppearance {
    [self refreshColors];
    [self refreshLift];
}

- (void)refreshColors {
    BOOL lit = self.enabled && (self.isFocused || self.isHighlighted);
    self.backgroundColor = lit ? GLColorLit() : (_hovered && self.enabled ? GLColorHover() : GLColorFill());
    UIColor* content = lit ? GLColorLitText() : GLColorText();
    for (NSNumber* state in @[ @(UIControlStateNormal), @(UIControlStateHighlighted), @(UIControlStateFocused) ]) {
        [self setTitleColor:content forState:state.unsignedIntegerValue];
    }
    self.tintColor = content;
    self.alpha = self.enabled ? 1 : 0.4;
}

- (void)refreshLift {
    self.transform = self.isFocused ? CGAffineTransformMakeScale(GLMetricFocusScale(), GLMetricFocusScale()) : CGAffineTransformIdentity;
    GLApplyLitShadow(self.layer, self.isFocused);
}

@end

#pragma mark - GLRowButton

@implementation GLRowButton {
    UIImageView* _symbolView;
    UILabel* _titleText;
    UILabel* _detailText;
    UIStackView* _labels;
    BOOL _hovered;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.layer.cornerRadius = GLMetricRowRadius();

        _titleText = [[UILabel alloc] init];
        _titleText.font = GLFontRowTitle();
        _detailText = [[UILabel alloc] init];
        _detailText.font = GLFontRowDetail();
        _detailText.numberOfLines = 1;
        _detailText.lineBreakMode = NSLineBreakByTruncatingMiddle;

        _labels = [[UIStackView alloc] initWithArrangedSubviews:@[_titleText, _detailText]];
        _labels.axis = UILayoutConstraintAxisVertical;
        _labels.spacing = GLStyleIsTV() ? 2 : 1;

        _symbolView = [[UIImageView alloc] init];
        _symbolView.contentMode = UIViewContentModeCenter;
        _symbolView.hidden = YES;
        [_symbolView setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

        UIStackView* content = [[UIStackView alloc] initWithArrangedSubviews:@[_symbolView, _labels]];
        content.spacing = GLStyleIsTV() ? 20 : 12;
        content.alignment = UIStackViewAlignmentCenter;
        content.userInteractionEnabled = NO;
        content.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:content];

        CGFloat inset = GLStyleIsTV() ? 28 : 16;
        CGFloat vertical = GLStyleIsTV() ? 14 : 9;
        [NSLayoutConstraint activateConstraints:@[
            [content.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:inset],
            [content.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-inset],
            [content.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [content.topAnchor constraintGreaterThanOrEqualToAnchor:self.topAnchor constant:vertical],
            [self.heightAnchor constraintGreaterThanOrEqualToConstant:GLMetricRowHeight()],
        ]];
        GLAddHover(self, @selector(hoverChanged:));
        [self refreshAppearance];
    }
    return self;
}

#if !TARGET_OS_TV
- (void)hoverChanged:(UIHoverGestureRecognizer*)hover {
    _hovered = hover.state == UIGestureRecognizerStateBegan || hover.state == UIGestureRecognizerStateChanged;
    [self refreshAppearance];
}
#endif

- (void)setTitle:(NSString*)title detail:(NSString*)detail {
    _titleText.text = title;
    _detailText.text = detail;
    _detailText.hidden = detail.length == 0;
    self.accessibilityLabel = title;
    self.accessibilityHint = detail;
}

- (void)setSymbol:(NSString*)symbol {
    UIImageSymbolConfiguration* config = [UIImageSymbolConfiguration configurationWithFont:GLFontRowTitle()];
    _symbolView.image = symbol != nil ? [UIImage systemImageNamed:symbol withConfiguration:config] : nil;
    _symbolView.hidden = symbol == nil;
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
    [UIView performWithoutAnimation:^{
        [self refreshAppearance];
    }];
    [coordinator addCoordinatedAnimations:^{
        self.transform = self.isFocused ? CGAffineTransformMakeScale(1.03, 1.03) : CGAffineTransformIdentity;
    } completion:nil];
    if (self.isFocused && self.onFocus) {
        self.onFocus(self);
    }
}

- (void)refreshAppearance {
    BOOL lit = self.enabled && (self.selectedRow || self.isFocused || self.isHighlighted);
    self.backgroundColor = lit ? GLColorLit() : (_hovered && self.enabled ? GLColorHover() : GLColorFill());
    if (self.destructive) {
        _titleText.textColor = lit ? GLColorDestructiveLit() : GLColorDestructive();
    } else {
        _titleText.textColor = lit ? GLColorLitText() : GLColorText();
    }
    _symbolView.tintColor = _titleText.textColor;
    _detailText.textColor = lit ? GLColorLitSecondaryText() : GLColorSecondaryText();
    GLApplyLitShadow(self.layer, self.isFocused);
    self.alpha = self.enabled ? 1.0 : 0.4;
}

@end

#pragma mark - GLBackdropView

@implementation GLBackdropView {
    GLBackdropStyle _style;
    CAGradientLayer* _gradient;
    CAGradientLayer* _bottomGradient;
}

- (instancetype)initWithStyle:(GLBackdropStyle)style {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _style = style;
        self.backgroundColor = GLColorBackground();
        self.userInteractionEnabled = NO;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

        UIImageView* art = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"LaunchBackground"]];
        art.contentMode = UIViewContentModeScaleAspectFill;
        art.clipsToBounds = YES;
        art.frame = self.bounds;
        art.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:art];

        if (style == GLBackdropStyleBlurred) {
            UIVisualEffectView* blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
            blur.frame = self.bounds;
            blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [self addSubview:blur];
        }

        _gradient = [CAGradientLayer layer];
        UIColor* black = UIColor.blackColor;
        switch (style) {
            case GLBackdropStyleDimmed:
                _gradient.colors = @[ (id)[black colorWithAlphaComponent:0.5].CGColor,
                                      (id)[black colorWithAlphaComponent:0.6].CGColor,
                                      (id)[black colorWithAlphaComponent:0.8].CGColor ];
                _gradient.locations = @[ @0, @0.5, @1 ];
                break;
            case GLBackdropStyleLeading:
                _gradient.startPoint = CGPointMake(0, 0.5);
                _gradient.endPoint = CGPointMake(1, 0.5);
                _gradient.colors = @[ (id)[black colorWithAlphaComponent:0.9].CGColor,
                                      (id)[black colorWithAlphaComponent:0.6].CGColor,
                                      (id)[black colorWithAlphaComponent:0.15].CGColor ];
                _gradient.locations = @[ @0, @0.45, @1 ];
                _bottomGradient = [CAGradientLayer layer];
                _bottomGradient.colors = @[ (id)[black colorWithAlphaComponent:0].CGColor,
                                            (id)[black colorWithAlphaComponent:0.7].CGColor ];
                _bottomGradient.locations = @[ @0.5, @1 ];
                break;
            case GLBackdropStyleBlurred:
                _gradient.colors = @[ (id)[black colorWithAlphaComponent:0.35].CGColor,
                                      (id)[black colorWithAlphaComponent:0.55].CGColor ];
                break;
        }
        [self.layer addSublayer:_gradient];
        if (_bottomGradient != nil) {
            [self.layer addSublayer:_bottomGradient];
        }
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _gradient.frame = self.bounds;
    _bottomGradient.frame = self.bounds;
    [CATransaction commit];
}

@end

#pragma mark - Tables

void GLStyleTableView(UITableView* tableView) {
    tableView.backgroundColor = UIColor.clearColor;
    tableView.backgroundView = nil;
#if !TARGET_OS_TV
    // Lists keep a readable width on iPad and in wide Mac windows: wider margins
    // (the inset-grouped rows follow them) instead of rows across the screen.
    CGFloat side = MAX(GLMetricGutter(), (tableView.bounds.size.width - 720) / 2);
    NSDirectionalEdgeInsets margins = tableView.directionalLayoutMargins;
    if (fabs(margins.leading - side) > 0.5 || fabs(margins.trailing - side) > 0.5) {
        tableView.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(margins.top, side, margins.bottom, side);
    }
#endif
}

static char GLRestColorsKey;

void GLStyleCellFocus(UITableViewCell* cell, BOOL focused) {
#if TARGET_OS_TV
    // tvOS only recolours labels left at their default colour; GameLink sets its
    // own (white titles, green/blue values), so it switches them itself: black on
    // the white focus, then back to what the row had.
    NSArray* rest = objc_getAssociatedObject(cell, &GLRestColorsKey);
    if (focused) {
        if (rest == nil) {
            objc_setAssociatedObject(cell, &GLRestColorsKey,
                                     @[ cell.textLabel.textColor ?: GLColorText(), cell.detailTextLabel.textColor ?: GLColorSecondaryText(), cell.tintColor ?: GLColorText() ],
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        cell.textLabel.textColor = GLColorLitText();
        cell.detailTextLabel.textColor = GLColorLitSecondaryText();
        cell.tintColor = GLColorLitText();
    } else if (rest != nil) {
        cell.textLabel.textColor = rest[0];
        cell.detailTextLabel.textColor = rest[1];
        cell.tintColor = rest[2];
        objc_setAssociatedObject(cell, &GLRestColorsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
#endif
}

void GLStyleCell(UITableViewCell* cell) {
#if TARGET_OS_TV
    // A configured row starts from its own colours.
    objc_setAssociatedObject(cell, &GLRestColorsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    GLStyleCellFocus(cell, cell.isFocused);
#else
    // Rows are GameLink's translucent fill over the blurred backdrop; a pressed
    // or selected row lightens.
    cell.backgroundColor = GLColorFill();
    if (![cell.selectedBackgroundView.backgroundColor isEqual:GLColorHover()]) {
        UIView* selected = [[UIView alloc] init];
        selected.backgroundColor = GLColorHover();
        cell.selectedBackgroundView = selected;
    }
#endif
}

void GLStyleTableFocusChange(UIFocusUpdateContext* context) {
    if ([context.previouslyFocusedView isKindOfClass:UITableViewCell.class]) {
        GLStyleCellFocus((UITableViewCell*)context.previouslyFocusedView, NO);
    }
    if ([context.nextFocusedView isKindOfClass:UITableViewCell.class]) {
        GLStyleCellFocus((UITableViewCell*)context.nextFocusedView, YES);
    }
}

void GLStyleHeaderFooter(UIView* view, BOOL header) {
    if (![view isKindOfClass:UITableViewHeaderFooterView.class]) {
        return;
    }
    UITableViewHeaderFooterView* headerFooter = (UITableViewHeaderFooterView*)view;
#if TARGET_OS_TV
    headerFooter.textLabel.font = header ? GLFontEyebrow() : GLFontRowDetail();
    headerFooter.textLabel.textColor = header ? GLColorSecondaryText() : GLColorTertiaryText();
#else
    headerFooter.textLabel.textColor = header ? GLColorSecondaryText() : GLColorTertiaryText();
#endif
}

#if !TARGET_OS_TV
UIButton* GLStyleMenuButton(NSString* accessibilityLabel, NSArray<UIAction*>* actions) {
    UIButton* popup = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration* config = [UIButtonConfiguration plainButtonConfiguration];
    config.baseForegroundColor = GLColorSecondaryText();
    config.contentInsets = NSDirectionalEdgeInsetsMake(6, 8, 6, 0);
    config.titleLineBreakMode = NSLineBreakByClipping;
    popup.configuration = config;
    popup.showsMenuAsPrimaryAction = YES;
    popup.changesSelectionAsPrimaryAction = YES;
    popup.accessibilityLabel = accessibilityLabel;
    popup.menu = [UIMenu menuWithChildren:actions];
    return popup;
}

void GLStyleValueRow(UITableViewCell* cell, NSString* title, UIView* value) {
    // Laid out by constraints, not as the accessory view: an accessory keeps the
    // frame it had when the row was made, so a longer choice wrapped ("1080" / "p").
    cell.textLabel.text = nil;
    UILabel* label = [[UILabel alloc] init];
    label.text = title;
    label.font = GLFontBody();
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = GLColorText();
    label.numberOfLines = 0;
    [label setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [label setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [value setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [value setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    value.translatesAutoresizingMaskIntoConstraints = NO;
    [cell.contentView addSubview:label];
    [cell.contentView addSubview:value];
    UILayoutGuide* margins = cell.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
        [label.topAnchor constraintGreaterThanOrEqualToAnchor:margins.topAnchor],
        [label.bottomAnchor constraintLessThanOrEqualToAnchor:margins.bottomAnchor],
        [label.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
        [value.leadingAnchor constraintGreaterThanOrEqualToAnchor:label.trailingAnchor constant:12],
        [value.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
        [value.topAnchor constraintGreaterThanOrEqualToAnchor:cell.contentView.topAnchor],
        [value.bottomAnchor constraintLessThanOrEqualToAnchor:cell.contentView.bottomAnchor],
        [value.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
        [cell.contentView.heightAnchor constraintGreaterThanOrEqualToConstant:44],
    ]];
}
#endif

#if TARGET_OS_MACCATALYST
// The NSWindow hosting `window`: AppKit lists its UIWindows as uiWindows.
static id GLHostWindow(UIWindow* window) {
    id app = [NSClassFromString(@"NSApplication") valueForKey:@"sharedApplication"];
    for (id hostWindow in [app valueForKey:@"windows"]) {
        @try {
            if ([[hostWindow valueForKey:@"uiWindows"] containsObject:window]) {
                return hostWindow;
            }
        } @catch (NSException* exception) {
            // Not a UIKit-hosting window (a panel, the menu bar's windows).
        }
    }
    return nil;
}

void GLSetWindowAspectRatio(UIWindow* window, CGSize aspectRatio) {
    id hostWindow = window != nil ? GLHostWindow(window) : nil;
    if (hostWindow == nil) {
        return;
    }
    @try {
        if (aspectRatio.width <= 0 || aspectRatio.height <= 0) {
            // Resize increments and the aspect ratio replace each other.
            [hostWindow setValue:[NSValue valueWithCGSize:CGSizeMake(1, 1)] forKey:@"contentResizeIncrements"];
            return;
        }
        [hostWindow setValue:[NSValue valueWithCGSize:aspectRatio] forKey:@"contentAspectRatio"];
        if ([[hostWindow valueForKey:@"styleMask"] unsignedIntegerValue] & (1 << 14)) {
            return; // NSWindowStyleMaskFullScreen: the screen decides
        }
        // Reshape now: same width and top edge (AppKit's origin is bottom left).
        CGRect frame = [[hostWindow valueForKey:@"frame"] CGRectValue];
        CGFloat height = round(frame.size.width * aspectRatio.height / aspectRatio.width);
        CGRect newFrame = CGRectMake(frame.origin.x, CGRectGetMaxY(frame) - height, frame.size.width, height);
        SEL setFrame = NSSelectorFromString(@"setFrame:display:animate:");
        NSMethodSignature* signature = [hostWindow methodSignatureForSelector:setFrame];
        if (signature == nil || CGRectEqualToRect(frame, newFrame)) {
            return;
        }
        NSInvocation* invocation = [NSInvocation invocationWithMethodSignature:signature];
        invocation.selector = setFrame;
        BOOL display = YES, animate = YES;
        [invocation setArgument:&newFrame atIndex:2];
        [invocation setArgument:&display atIndex:3];
        [invocation setArgument:&animate atIndex:4];
        [invocation invokeWithTarget:hostWindow];
    } @catch (NSException* exception) {
        // AppKit changed: the window just resizes freely.
    }
}
#endif
