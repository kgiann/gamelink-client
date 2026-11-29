//
//  GLConnectionSettingsViewController.m
//  GameLink
//

#import "GLConnectionSettingsViewController.h"
#import "GLControllerListViewController.h"
#import "GLStreamMenuOverlay.h"
#import "GLStyle.h"
#if TARGET_OS_TV
#import "GLTopShelfBridge.h"
#endif
#import "DataManager.h"
#import "TemporarySettings.h"

#import <VideoToolbox/VideoToolbox.h>
#import <AVFoundation/AVFoundation.h>

NSString* const kGLHostAddress = @"GLHostAddress";
NSString* const kGLAppName = @"GLAppName";

// All user-facing settings are persisted directly in NSUserDefaults (durable on
// both iOS and tvOS) in addition to the Core Data store.
NSString* const kGLWidth = @"GLWidth";
NSString* const kGLHeight = @"GLHeight";
NSString* const kGLFramerate = @"GLFramerate";
NSString* const kGLBitrate = @"GLBitrate";
NSString* const kGLAudioConfig = @"GLAudioConfig";
NSString* const kGLOnscreenControls = @"GLOnscreenControls";
NSString* const kGLOptimizeGames = @"GLOptimizeGames";
NSString* const kGLMultiController = @"GLMultiController";
NSString* const kGLSwapABXY = @"GLSwapABXY";
NSString* const kGLPlayAudioOnPC = @"GLPlayAudioOnPC";
NSString* const kGLPreferredCodec = @"GLPreferredCodec";
NSString* const kGLUseFramePacing = @"GLUseFramePacing";
NSString* const kGLEnableHdr = @"GLEnableHdr";
NSString* const kGLBtMouse = @"GLBtMouse";
NSString* const kGLAbsoluteTouch = @"GLAbsoluteTouch";
NSString* const kGLStatsOverlay = @"GLStatsOverlay";

static NSString* bitrateFormat = @"%g Mbps";
static const int bitrateTable[] = {
    500, 1000, 1500, 2000, 2500, 3000, 4000, 5000, 6000, 7000,
    8000, 9000, 10000, 12000, 15000, 18000, 20000, 30000, 40000,
    50000, 60000, 70000, 80000, 100000,
};

// Choices for how long Select is held to open the in-stream menu (0 = off).
static const NSTimeInterval menuHoldTimes[] = { 0, 0.5, 1.0, 1.5, 2.0 };

#if TARGET_OS_TV
// tvOS has no UISlider, so offer a set of preset bitrates instead.
static const int bitratePresets[] = {
    5000, 10000, 15000, 20000, 30000, 40000, 50000, 80000, 100000,
};
#endif

#if TARGET_OS_TV
// tvOS lists each setting as a row with its value; a setting with more than
// On/Off opens this list of choices (checkmark on the current one).
@interface GLSettingChoiceViewController : UITableViewController
- (instancetype)initWithTitle:(NSString*)title choices:(NSArray<NSString*>*)choices selected:(NSInteger)selected onPick:(void (^)(NSInteger index))onPick;
@end

@implementation GLSettingChoiceViewController {
    NSArray<NSString*>* _choices;
    NSInteger _selected;
    void (^_onPick)(NSInteger);
}

- (instancetype)initWithTitle:(NSString*)title choices:(NSArray<NSString*>*)choices selected:(NSInteger)selected onPick:(void (^)(NSInteger))onPick {
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        self.title = title;
        _choices = [choices copy];
        _selected = selected;
        _onPick = [onPick copy];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    GLStyleTableView(self.tableView);
    self.view.backgroundColor = UIColor.clearColor;
}

- (NSInteger)tableView:(UITableView*)tableView numberOfRowsInSection:(NSInteger)section {
    return _choices.count;
}

- (UITableViewCell*)tableView:(UITableView*)tableView cellForRowAtIndexPath:(NSIndexPath*)indexPath {
    UITableViewCell* cell = [tableView dequeueReusableCellWithIdentifier:@"choice"] ?:
        [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"choice"];
    cell.textLabel.text = _choices[indexPath.row];
    cell.accessoryType = indexPath.row == _selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    GLStyleCell(cell);
    return cell;
}

- (void)tableView:(UITableView*)tableView didUpdateFocusInContext:(UITableViewFocusUpdateContext*)context withAnimationCoordinator:(UIFocusAnimationCoordinator*)coordinator {
    GLStyleTableFocusChange(context);
}

- (NSIndexPath*)indexPathForPreferredFocusedViewInTableView:(UITableView*)tableView {
    return [NSIndexPath indexPathForRow:MAX(0, _selected) inSection:0];
}

- (void)tableView:(UITableView*)tableView didSelectRowAtIndexPath:(NSIndexPath*)indexPath {
    if (_onPick) {
        _onPick(indexPath.row);
    }
    [self.navigationController popViewControllerAnimated:YES];
}

@end

// The host and app fields open the tvOS keyboard from their rows; the fields
// themselves stay out of the focus engine.
@interface GLKeyboardField : UITextField
@end

@implementation GLKeyboardField
- (BOOL)canBecomeFocused {
    return NO;
}
@end
#endif

@interface GLConnectionSettingsViewController () <UITextFieldDelegate, UITableViewDataSource, UITableViewDelegate>
@end

@implementation GLConnectionSettingsViewController {
    UITextField* _hostField;
    UITextField* _appNameField;
    UISegmentedControl* _resolutionSelector;
    UISegmentedControl* _framerateSelector;
#if TARGET_OS_TV
    UISegmentedControl* _bitratePresets;
#else
    UISlider* _bitrateSlider;
#endif
    UILabel* _bitrateLabel;
    NSInteger _bitrate;

    // Additional DataManager settings
    UISegmentedControl* _audioSelector;
    UISegmentedControl* _codecSelector;
    UISegmentedControl* _hdrToggle;
    UISegmentedControl* _framePacingToggle;
    UISegmentedControl* _optimizeToggle;
    UISegmentedControl* _multiControllerToggle;
    UISegmentedControl* _remoteAsControllerToggle; // tvOS only
    UISegmentedControl* _swapABXYToggle;
    UISegmentedControl* _audioOnPCToggle;
    UISegmentedControl* _statsToggle;
    UISegmentedControl* _menuHoldSelector;
    UISegmentedControl* _topShelfSelector; // tvOS only
#if !TARGET_OS_TV
    UISegmentedControl* _oscSelector;
    UISegmentedControl* _absoluteTouchToggle;
    UISegmentedControl* _btMouseToggle;
#endif

    UIActivityIndicatorView* _loadingSpinner;
    // The settings list: sections of @{ @"title": NSString, @"rows": @[ @{ @"title", @"control" } ] },
    // where control is a UISegmentedControl, a UITextField or (iOS) the bitrate slider.
    // The segmented controls hold the values (populate and save use them) but are
    // never shown: tvOS rows show the value and open a list, iOS and Mac rows
    // have a switch or a pop-up menu.
    UITableView* _tableView;
    NSArray<NSDictionary*>* _sections;
#if !TARGET_OS_TV
    NSMutableDictionary<NSString*, UITableViewCell*>* _cells;  // one cell per row (they hold live controls)
#endif
}

- (void)viewDidLoad {
    [super viewDidLoad];

    // Spinner shown while Core Data loads
    _loadingSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    _loadingSpinner.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_loadingSpinner];
    [NSLayoutConstraint activateConstraints:@[
        [_loadingSpinner.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_loadingSpinner.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
    ]];
    [_loadingSpinner startAnimating];

    // Load settings on a background thread; build UI once ready
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        DataManager* dataMan = [[DataManager alloc] init];
        TemporarySettings* settings = [dataMan getSettings];
        NSString* hostAddress = [[NSUserDefaults standardUserDefaults] stringForKey:kGLHostAddress] ?: @"";
        NSString* appName = [[NSUserDefaults standardUserDefaults] stringForKey:kGLAppName] ?: @"";

        dispatch_async(dispatch_get_main_queue(), ^{
            [self->_loadingSpinner stopAnimating];
            [self->_loadingSpinner removeFromSuperview];
            [self buildUI];
            [self populateWithSettings:settings hostAddress:hostAddress appName:appName];
        });
    });
}

#pragma mark - UI Construction

- (void)buildUI {
    [self buildList];
}

- (UITextField*)makeTextField:(NSString*)placeholder {
#if TARGET_OS_TV
    UITextField* field = [[GLKeyboardField alloc] init];
#else
    UITextField* field = [[UITextField alloc] init];
#endif
    field.placeholder = placeholder;
    field.keyboardAppearance = UIKeyboardAppearanceDark;
    field.borderStyle = UITextBorderStyleRoundedRect;
    field.delegate = self;
    return field;
}

#pragma mark - The list

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    if (_tableView != nil) {
        GLStyleTableView(_tableView);
    }
}

- (void)buildList {
    _hostField = [self makeTextField:@"e.g. 192.168.1.100"];
    _hostField.keyboardType = UIKeyboardTypeURL;
    _hostField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _hostField.autocorrectionType = UITextAutocorrectionTypeNo;
    _hostField.returnKeyType = UIReturnKeyNext;
    _appNameField = [self makeTextField:@"e.g. Steam Big Picture"];
#if TARGET_OS_TV
    for (UITextField* field in @[ _hostField, _appNameField ]) {
        field.frame = CGRectMake(-2000, 0, 10, 10); // off screen; only its keyboard shows
        [self.view addSubview:field];
    }
#else
    _appNameField.returnKeyType = UIReturnKeyDone;
    for (UITextField* field in @[ _hostField, _appNameField ]) {
        field.borderStyle = UITextBorderStyleNone;
        field.textAlignment = NSTextAlignmentRight;
        field.font = GLFontBody();
        field.adjustsFontForContentSizeCategory = YES;
        field.textColor = GLColorSecondaryText();
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }
#endif

    NSMutableArray* resSegments = [NSMutableArray arrayWithObjects:@"720p", @"1080p", nil];
    if (VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)) {
        [resSegments addObject:@"4K"];
    }
    _resolutionSelector = [self makeSelector:resSegments];
    NSMutableArray* fpsSegments = [NSMutableArray arrayWithObjects:@"30 FPS", @"60 FPS", nil];
    if ([UIScreen mainScreen].maximumFramesPerSecond > 62) {
        [fpsSegments addObject:@"120 FPS"];
    }
    _framerateSelector = [self makeSelector:fpsSegments];
    [_framerateSelector addTarget:self action:@selector(updateBitrate) forControlEvents:UIControlEventValueChanged];
#if TARGET_OS_TV
    NSMutableArray* presetTitles = [NSMutableArray array];
    for (int i = 0; i < (int)(sizeof(bitratePresets) / sizeof(*bitratePresets)); i++) {
        [presetTitles addObject:[NSString stringWithFormat:@"%d Mbps", bitratePresets[i] / 1000]];
    }
    _bitratePresets = [self makeSelector:presetTitles];
    [_bitratePresets addTarget:self action:@selector(bitratePresetChanged) forControlEvents:UIControlEventValueChanged];
    id bitrateControl = _bitratePresets;
#else
    _bitrateSlider = [[UISlider alloc] init];
    _bitrateSlider.minimumValue = 0;
    _bitrateSlider.maximumValue = (sizeof(bitrateTable) / sizeof(*bitrateTable)) - 1;
    _bitrateSlider.accessibilityLabel = @"Bitrate";
    [_bitrateSlider addTarget:self action:@selector(bitrateSliderMoved) forControlEvents:UIControlEventValueChanged];
    _bitrateLabel = [[UILabel alloc] init];
    _bitrateLabel.font = GLFontBody();
    _bitrateLabel.adjustsFontForContentSizeCategory = YES;
    _bitrateLabel.textColor = GLColorSecondaryText();
    _bitrateLabel.textAlignment = NSTextAlignmentRight;
    id bitrateControl = _bitrateSlider;
#endif
    _codecSelector = [self makeSelector:@[@"Auto", @"H.264", @"HEVC", @"AV1"]];
    _hdrToggle = [self makeSelector:@[@"Off", @"On"]];
    _framePacingToggle = [self makeSelector:@[@"Off", @"On"]];
    _audioSelector = [self makeSelector:@[@"Stereo", @"5.1", @"7.1"]];
    _audioOnPCToggle = [self makeSelector:@[@"Off", @"On"]];
    _multiControllerToggle = [self makeSelector:@[@"Off", @"On"]];
    _swapABXYToggle = [self makeSelector:@[@"Off", @"On"]];
    _menuHoldSelector = [self makeSelector:@[@"Off", @"0.5 s", @"1 s", @"1.5 s", @"2 s"]];
    _optimizeToggle = [self makeSelector:@[@"Off", @"On"]];
    _statsToggle = [self makeSelector:@[@"Off", @"On"]];
#if TARGET_OS_TV
    _remoteAsControllerToggle = [self makeSelector:@[@"Off", @"On"]];
    _topShelfSelector = [self makeSelector:@[@"Carousel", @"Posters"]];
#else
    _oscSelector = [self makeSelector:@[@"Off", @"Auto", @"Simple", @"Full"]];
    _absoluteTouchToggle = [self makeSelector:@[@"Off", @"On"]];  // On = trackpad (relative)
    _btMouseToggle = [self makeSelector:@[@"Off", @"On"]];
#endif

    NSDictionary* (^row)(NSString*, id) = ^(NSString* title, id control) {
        return @{ @"title": title, @"control": control };
    };
    NSMutableArray* controllerRows = [@[ row(@"Multiple Controllers", _multiControllerToggle),
                                         row(@"Swap A/B and X/Y Buttons", _swapABXYToggle) ] mutableCopy];
#if TARGET_OS_TV
    [controllerRows addObject:row(@"Siri Remote as Controller", _remoteAsControllerToggle)];
#endif
    [controllerRows addObject:row(@"Hold Select for the Stream Menu", _menuHoldSelector)];
    NSMutableArray* sections = [@[
        @{ @"title": @"Host", @"rows": @[ row(@"Host Address", _hostField), row(@"App Name", _appNameField) ] },
        @{ @"title": @"Video", @"rows": @[ row(@"Resolution", _resolutionSelector), row(@"Frame Rate", _framerateSelector),
                                           row(@"Bitrate", bitrateControl), row(@"Video Codec", _codecSelector),
                                           row(@"HDR", _hdrToggle), row(@"Frame Pacing", _framePacingToggle) ] },
        @{ @"title": @"Audio", @"rows": @[ row(@"Audio", _audioSelector), row(@"Play Audio on the Host", _audioOnPCToggle) ] },
        @{ @"title": @"Controllers", @"rows": controllerRows },
        @{ @"title": @"Stream", @"rows": @[ row(@"Optimize Game Settings", _optimizeToggle), row(@"Stats Overlay", _statsToggle) ] },
    ] mutableCopy];
#if TARGET_OS_TV
    [sections addObject:@{ @"title": @"Top Shelf", @"rows": @[ row(@"Top Shelf", _topShelfSelector) ] }];
#elif !TARGET_OS_MACCATALYST
    // Touch and mouse input on iPhone and iPad (the Mac has neither touch nor on-screen controls).
    [sections addObject:@{ @"title": @"Touch and Mouse", @"rows": @[ row(@"On-Screen Controls", _oscSelector),
                                                                   row(@"Touchscreen as Trackpad", _absoluteTouchToggle),
                                                                   row(@"Bluetooth Mouse", _btMouseToggle) ] }];
#endif
    _sections = sections;

#if TARGET_OS_TV
    _tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleGrouped];
#else
    _tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    _cells = [NSMutableDictionary dictionary];
#endif
    _tableView.translatesAutoresizingMaskIntoConstraints = NO;
    _tableView.dataSource = self;
    _tableView.delegate = self;
    _tableView.remembersLastFocusedIndexPath = YES;
    GLStyleTableView(_tableView);
    [self.view addSubview:_tableView];
#if TARGET_OS_TV
    NSLayoutConstraint* width = [_tableView.widthAnchor constraintEqualToConstant:1300];
    width.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [_tableView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_tableView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_tableView.widthAnchor constraintLessThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.widthAnchor],
        width,
    ]];
#else
    [NSLayoutConstraint activateConstraints:@[
        [_tableView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
    ]];
#endif
}

- (UISegmentedControl*)makeSelector:(NSArray<NSString*>*)items {
    return [[UISegmentedControl alloc] initWithItems:items];
}

- (BOOL)isToggle:(UISegmentedControl*)control {
    return control.numberOfSegments == 2 && [[control titleForSegmentAtIndex:0] isEqualToString:@"Off"];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView*)tableView {
    return _sections.count;
}

- (NSInteger)tableView:(UITableView*)tableView numberOfRowsInSection:(NSInteger)section {
    return [_sections[section][@"rows"] count];
}

- (NSString*)tableView:(UITableView*)tableView titleForHeaderInSection:(NSInteger)section {
    return _sections[section][@"title"];
}

- (void)tableView:(UITableView*)tableView willDisplayHeaderView:(UIView*)view forSection:(NSInteger)section {
    GLStyleHeaderFooter(view, YES);
}

#if !TARGET_OS_TV
- (NSString*)tableView:(UITableView*)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"The host's name or address, and the app to stream as the host names it.";
    }
    return nil;
}

- (void)tableView:(UITableView*)tableView willDisplayFooterView:(UIView*)view forSection:(NSInteger)section {
    GLStyleHeaderFooter(view, NO);
}

// iOS and Mac: each row holds its own control (text field, switch, pop-up
// menu or slider), so each has its own cell.
- (UITableViewCell*)tableView:(UITableView*)tableView cellForRowAtIndexPath:(NSIndexPath*)indexPath {
    NSDictionary* row = _sections[indexPath.section][@"rows"][indexPath.row];
    UITableViewCell* cell = _cells[row[@"title"]];
    if (cell == nil) {
        cell = [self makeCellForRow:row];
        _cells[row[@"title"]] = cell;
    }
    GLStyleCell(cell);
    return cell;
}

- (UITableViewCell*)makeCellForRow:(NSDictionary*)row {
    id control = row[@"control"];
    UITableViewCell* cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.textLabel.text = row[@"title"];
    cell.textLabel.font = GLFontBody();
    cell.textLabel.adjustsFontForContentSizeCategory = YES;
    cell.textLabel.textColor = GLColorText();
    cell.textLabel.numberOfLines = 0;

    if (control == _bitrateSlider) {
        // Title and value on one line, the slider under them.
        cell.textLabel.text = nil;
        UILabel* title = [[UILabel alloc] init];
        title.text = row[@"title"];
        title.font = GLFontBody();
        title.adjustsFontForContentSizeCategory = YES;
        title.textColor = GLColorText();
        UIStackView* line = [[UIStackView alloc] initWithArrangedSubviews:@[ title, _bitrateLabel ]];
        UIStackView* stack = [[UIStackView alloc] initWithArrangedSubviews:@[ line, _bitrateSlider ]];
        stack.axis = UILayoutConstraintAxisVertical;
        stack.spacing = 6;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:stack];
        UILayoutGuide* margins = cell.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [stack.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
            [stack.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
            [stack.topAnchor constraintEqualToAnchor:margins.topAnchor],
            [stack.bottomAnchor constraintEqualToAnchor:margins.bottomAnchor],
        ]];
        return cell;
    }
    if ([control isKindOfClass:UITextField.class]) {
        UITextField* field = control;
        [field setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
        field.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:field];
        cell.textLabel.text = nil;
        UILabel* title = [[UILabel alloc] init];
        title.text = row[@"title"];
        title.font = GLFontBody();
        title.adjustsFontForContentSizeCategory = YES;
        title.textColor = GLColorText();
        [title setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [title setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        title.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:title];
        UILayoutGuide* margins = cell.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [title.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
            [title.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
            [title.topAnchor constraintGreaterThanOrEqualToAnchor:margins.topAnchor],
            [field.leadingAnchor constraintEqualToAnchor:title.trailingAnchor constant:16],
            [field.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
            [field.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor],
            [field.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor],
            [cell.contentView.heightAnchor constraintGreaterThanOrEqualToConstant:44],
        ]];
        return cell;
    }

    UISegmentedControl* selector = control;
    if ([self isToggle:selector]) {
        UISwitch* toggle = [[UISwitch alloc] init];
        toggle.on = selector.selectedSegmentIndex == 1;
        toggle.accessibilityLabel = row[@"title"];
        [toggle addAction:[UIAction actionWithHandler:^(UIAction* action) {
            selector.selectedSegmentIndex = toggle.isOn ? 1 : 0;
            [selector sendActionsForControlEvents:UIControlEventValueChanged];
        }] forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        return cell;
    }

    // More than On/Off: a pop-up menu showing the value.
    UIButton* popup = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration* config = [UIButtonConfiguration plainButtonConfiguration];
    config.baseForegroundColor = GLColorSecondaryText();
    config.contentInsets = NSDirectionalEdgeInsetsMake(6, 8, 6, 0);
    popup.configuration = config;
    popup.showsMenuAsPrimaryAction = YES;
    popup.changesSelectionAsPrimaryAction = YES;
    popup.accessibilityLabel = row[@"title"];
    NSMutableArray* actions = [NSMutableArray array];
    for (NSUInteger i = 0; i < selector.numberOfSegments; i++) {
        UIAction* choice = [UIAction actionWithTitle:[selector titleForSegmentAtIndex:i] image:nil identifier:nil handler:^(UIAction* action) {
            selector.selectedSegmentIndex = i;
            [selector sendActionsForControlEvents:UIControlEventValueChanged];
        }];
        choice.state = (NSInteger)i == selector.selectedSegmentIndex ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:choice];
    }
    popup.menu = [UIMenu menuWithChildren:actions];
    [popup sizeToFit];
    cell.accessoryView = popup;
    return cell;
}

- (void)tableView:(UITableView*)tableView didSelectRowAtIndexPath:(NSIndexPath*)indexPath {
    id control = _sections[indexPath.section][@"rows"][indexPath.row][@"control"];
    if ([control isKindOfClass:UITextField.class]) {
        [(UITextField*)control becomeFirstResponder];
    }
}

- (BOOL)tableView:(UITableView*)tableView shouldHighlightRowAtIndexPath:(NSIndexPath*)indexPath {
    return NO;
}
#endif

#if TARGET_OS_TV
- (NSString*)valueForControl:(id)control {
    if ([control isKindOfClass:UITextField.class]) {
        NSString* text = ((UITextField*)control).text;
        return text.length > 0 ? text : @"Not Set";
    }
    if (control == _bitratePresets) {
        return [NSString stringWithFormat:@"%g Mbps", _bitrate / 1000.0];
    }
    UISegmentedControl* selector = control;
    return selector.selectedSegmentIndex >= 0 ? [selector titleForSegmentAtIndex:selector.selectedSegmentIndex] : @"";
}

- (void)tableView:(UITableView*)tableView didUpdateFocusInContext:(UITableViewFocusUpdateContext*)context withAnimationCoordinator:(UIFocusAnimationCoordinator*)coordinator {
    GLStyleTableFocusChange(context);
}

- (UITableViewCell*)tableView:(UITableView*)tableView cellForRowAtIndexPath:(NSIndexPath*)indexPath {
    NSDictionary* row = _sections[indexPath.section][@"rows"][indexPath.row];
    UITableViewCell* cell = [tableView dequeueReusableCellWithIdentifier:@"setting"] ?:
        [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"setting"];
    id control = row[@"control"];
    cell.textLabel.text = row[@"title"];
    cell.detailTextLabel.text = [self valueForControl:control];
    BOOL opensList = [control isKindOfClass:UISegmentedControl.class] && ![self isToggle:control];
    cell.accessoryType = opensList ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    cell.textLabel.textColor = GLColorText();
    cell.detailTextLabel.textColor = GLColorSecondaryText();
    GLStyleCell(cell);
    return cell;
}

- (void)tableView:(UITableView*)tableView didSelectRowAtIndexPath:(NSIndexPath*)indexPath {
    NSDictionary* row = _sections[indexPath.section][@"rows"][indexPath.row];
    id control = row[@"control"];
    if ([control isKindOfClass:UITextField.class]) {
        [(UITextField*)control becomeFirstResponder];
        return;
    }
    UISegmentedControl* selector = control;
    if ([self isToggle:selector]) {
        selector.selectedSegmentIndex = selector.selectedSegmentIndex == 1 ? 0 : 1;
        [selector sendActionsForControlEvents:UIControlEventValueChanged];
        [_tableView reloadData];
        return;
    }
    NSMutableArray* choices = [NSMutableArray array];
    for (NSUInteger i = 0; i < selector.numberOfSegments; i++) {
        [choices addObject:[selector titleForSegmentAtIndex:i]];
    }
    __weak GLConnectionSettingsViewController* weakSelf = self;
    GLSettingChoiceViewController* picker =
        [[GLSettingChoiceViewController alloc] initWithTitle:row[@"title"] choices:choices selected:selector.selectedSegmentIndex onPick:^(NSInteger index) {
            selector.selectedSegmentIndex = index;
            [selector sendActionsForControlEvents:UIControlEventValueChanged];
            [weakSelf reloadList];
        }];
    [self.navigationController pushViewController:picker animated:YES];
}

- (void)reloadList {
    [_tableView reloadData];
}

- (void)textFieldDidEndEditing:(UITextField*)textField {
    [_tableView reloadData];
}
#endif


#pragma mark - Load

- (void)populateWithSettings:(TemporarySettings*)settings hostAddress:(NSString*)hostAddress appName:(NSString*)appName {
    _hostField.text = hostAddress;
    _appNameField.text = appName;

    NSUserDefaults* d = [NSUserDefaults standardUserDefaults];

    // Resolution / frame rate / bitrate
    NSInteger height = [d integerForKey:kGLHeight] ?: [settings.height integerValue];
    NSInteger fps    = [d integerForKey:kGLFramerate] ?: [settings.framerate integerValue];
    NSInteger br     = [d integerForKey:kGLBitrate] ?: [settings.bitrate integerValue];
    if (height == 0) height = 1080;
    if (fps == 0)    fps = 60;

    if (height >= 2160 && _resolutionSelector.numberOfSegments > 2) {
        _resolutionSelector.selectedSegmentIndex = 2;
    } else if (height >= 1080) {
        _resolutionSelector.selectedSegmentIndex = 1;
    } else {
        _resolutionSelector.selectedSegmentIndex = 0;
    }

    if (fps >= 120 && _framerateSelector.numberOfSegments > 2) {
        _framerateSelector.selectedSegmentIndex = 2;
    } else if (fps >= 60) {
        _framerateSelector.selectedSegmentIndex = 1;
    } else {
        _framerateSelector.selectedSegmentIndex = 0;
    }

    _bitrate = br;
    if (_bitrate == 0) {
        [self updateBitrate];
    } else {
        [self syncBitrateControlAnimated:NO];
        [self updateBitrateLabel];
    }

    // Audio channels: 2 = Stereo, 6 = 5.1, 8 = 7.1
    NSInteger audio = [d objectForKey:kGLAudioConfig] ? [d integerForKey:kGLAudioConfig] : [settings.audioConfig integerValue];
    if (audio == 0) audio = 2;
    _audioSelector.selectedSegmentIndex = (audio >= 8) ? 2 : (audio >= 6 ? 1 : 0);

    // Codec
    NSInteger codec = [d objectForKey:kGLPreferredCodec] ? [d integerForKey:kGLPreferredCodec] : settings.preferredCodec;
    if (codec < 0 || codec > 3) codec = 0;
    _codecSelector.selectedSegmentIndex = codec;

    // Common toggles
    _hdrToggle.selectedSegmentIndex             = [self boolPref:kGLEnableHdr fallback:settings.enableHdr] ? 1 : 0;
    _framePacingToggle.selectedSegmentIndex     = [self boolPref:kGLUseFramePacing fallback:settings.useFramePacing] ? 1 : 0;
    _optimizeToggle.selectedSegmentIndex        = [self boolPref:kGLOptimizeGames fallback:settings.optimizeGames] ? 1 : 0;
    // Multiple controllers defaults ON when nothing has been saved yet.
    _multiControllerToggle.selectedSegmentIndex = [self boolPref:kGLMultiController fallback:YES] ? 1 : 0;
    _swapABXYToggle.selectedSegmentIndex        = [self boolPref:kGLSwapABXY fallback:settings.swapABXYButtons] ? 1 : 0;
    _audioOnPCToggle.selectedSegmentIndex       = [self boolPref:kGLPlayAudioOnPC fallback:settings.playAudioOnPC] ? 1 : 0;
    _statsToggle.selectedSegmentIndex           = [self boolPref:kGLStatsOverlay fallback:settings.statsOverlay] ? 1 : 0;
    _menuHoldSelector.selectedSegmentIndex      = [self menuHoldIndexForTime:[GLStreamMenuOverlay holdTime]];
    _remoteAsControllerToggle.selectedSegmentIndex = [GLStreamMenuOverlay remoteAsController] ? 1 : 0;
#if TARGET_OS_TV
    _topShelfSelector.selectedSegmentIndex      = [GLTopShelfBridge topShelfStyle] == GLTopShelfStylePosters ? 1 : 0;
#endif

#if !TARGET_OS_TV
    NSInteger osc = [d objectForKey:kGLOnscreenControls] ? [d integerForKey:kGLOnscreenControls] : [settings.onscreenControls integerValue];
    if (osc < 0 || osc > 3) osc = 0;
    _oscSelector.selectedSegmentIndex = osc;
    _absoluteTouchToggle.selectedSegmentIndex = [self boolPref:kGLAbsoluteTouch fallback:settings.absoluteTouchMode] ? 0 : 1; // On = trackpad(relative)
    _btMouseToggle.selectedSegmentIndex = [self boolPref:kGLBtMouse fallback:settings.btMouseSupport] ? 1 : 0;
#endif
}

- (NSInteger)menuHoldIndexForTime:(NSTimeInterval)holdTime {
    NSInteger best = 0;
    for (NSInteger i = 0; i < (NSInteger)(sizeof(menuHoldTimes) / sizeof(*menuHoldTimes)); i++) {
        if (fabs(menuHoldTimes[i] - holdTime) < fabs(menuHoldTimes[best] - holdTime)) {
            best = i;
        }
    }
    return best;
}

- (BOOL)boolPref:(NSString*)key fallback:(BOOL)fallback {
    NSUserDefaults* d = [NSUserDefaults standardUserDefaults];
    if ([d objectForKey:key] != nil) {
        return [d boolForKey:key];
    }
    return fallback;
}

#pragma mark - Save

- (void)save {
    // Settings are always saved on dismiss. If host/app are empty, the launch
    // screen shows its "Not Configured" message rather than blocking here.

    // The UI is built asynchronously; if it hasn't been built yet there's nothing
    // to persist (avoid writing nil/defaults over existing values).
    if (_hostField == nil) {
        return;
    }

    NSString* host = [_hostField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] ?: @"";
    NSString* appName = [_appNameField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] ?: @"";

    NSInteger audioConfig = [self chosenAudioConfig];
    NSInteger osc = [self chosenOnscreenControls];
    BOOL optimize = [self toggleOn:_optimizeToggle];
    BOOL multiController = [self toggleOn:_multiControllerToggle];
    BOOL swapABXY = [self toggleOn:_swapABXYToggle];
    BOOL audioOnPC = [self toggleOn:_audioOnPCToggle];
    uint32_t codec = (uint32_t)_codecSelector.selectedSegmentIndex;
    BOOL framePacing = [self toggleOn:_framePacingToggle];
    BOOL hdr = [self toggleOn:_hdrToggle];
    BOOL btMouse = [self chosenBtMouse];
    BOOL absoluteTouch = [self chosenAbsoluteTouch];
    BOOL stats = [self toggleOn:_statsToggle];

    NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:host forKey:kGLHostAddress];
    [defaults setObject:appName forKey:kGLAppName];
    [defaults setInteger:[self chosenWidth] forKey:kGLWidth];
    [defaults setInteger:[self chosenHeight] forKey:kGLHeight];
    [defaults setInteger:[self chosenFPS] forKey:kGLFramerate];
    [defaults setInteger:_bitrate forKey:kGLBitrate];
    [defaults setInteger:audioConfig forKey:kGLAudioConfig];
    [defaults setInteger:osc forKey:kGLOnscreenControls];
    [defaults setBool:optimize forKey:kGLOptimizeGames];
    [defaults setBool:multiController forKey:kGLMultiController];
    [defaults setBool:swapABXY forKey:kGLSwapABXY];
    [defaults setBool:audioOnPC forKey:kGLPlayAudioOnPC];
    [defaults setInteger:codec forKey:kGLPreferredCodec];
    [defaults setBool:framePacing forKey:kGLUseFramePacing];
    [defaults setBool:hdr forKey:kGLEnableHdr];
    [defaults setBool:btMouse forKey:kGLBtMouse];
    [defaults setBool:absoluteTouch forKey:kGLAbsoluteTouch];
    [defaults setBool:stats forKey:kGLStatsOverlay];
#if TARGET_OS_TV
    [defaults setBool:[self toggleOn:_remoteAsControllerToggle] forKey:kGLRemoteAsController];
#endif
    if (_menuHoldSelector.selectedSegmentIndex >= 0) {
        [defaults setDouble:menuHoldTimes[_menuHoldSelector.selectedSegmentIndex] forKey:kGLMenuHoldTime];
    }
#if TARGET_OS_TV
    if (_topShelfSelector.selectedSegmentIndex >= 0) {
        [GLTopShelfBridge setTopShelfStyle:_topShelfSelector.selectedSegmentIndex == 1 ? GLTopShelfStylePosters : GLTopShelfStyleCarousel];
    }
#endif
    [defaults synchronize];

    DataManager* dataMan = [[DataManager alloc] init];
    [dataMan saveSettingsWithBitrate:_bitrate
                           framerate:[self chosenFPS]
                              height:[self chosenHeight]
                               width:[self chosenWidth]
                         audioConfig:audioConfig
                    onscreenControls:osc
                       optimizeGames:optimize
                     multiController:multiController
                     swapABXYButtons:swapABXY
                           audioOnPC:audioOnPC
                      preferredCodec:codec
                      useFramePacing:framePacing
                           enableHdr:hdr
                      btMouseSupport:btMouse
                   absoluteTouchMode:absoluteTouch
                        statsOverlay:stats];
}

#pragma mark - Value helpers

- (BOOL)toggleOn:(UISegmentedControl*)toggle {
    return toggle != nil && toggle.selectedSegmentIndex == 1;
}

- (NSInteger)chosenAudioConfig {
    switch (_audioSelector.selectedSegmentIndex) {
        case 1: return 6;  // 5.1
        case 2: return 8;  // 7.1
        default: return 2; // Stereo
    }
}

- (NSInteger)chosenOnscreenControls {
#if TARGET_OS_TV
    return 0;
#else
    return _oscSelector ? _oscSelector.selectedSegmentIndex : 0;
#endif
}

- (BOOL)chosenAbsoluteTouch {
#if TARGET_OS_TV
    return NO;
#else
    // "Touchscreen as trackpad" ON == relative == absoluteTouchMode NO
    return _absoluteTouchToggle ? (_absoluteTouchToggle.selectedSegmentIndex == 0) : NO;
#endif
}

- (BOOL)chosenBtMouse {
#if TARGET_OS_TV
    return NO;
#else
    return [self toggleOn:_btMouseToggle];
#endif
}

- (int)sliderIndexForBitrate:(NSInteger)bitrate {
    int count = (int)(sizeof(bitrateTable) / sizeof(*bitrateTable));
    for (int i = 0; i < count; i++) {
        if (bitrate <= bitrateTable[i]) return i;
    }
    return count - 1;
}

- (NSInteger)chosenFPS {
    switch (_framerateSelector.selectedSegmentIndex) {
        case 0: return 30;
        case 2: return 120;
        default: return 60;
    }
}

- (NSInteger)chosenWidth {
    switch (_resolutionSelector.selectedSegmentIndex) {
        case 0: return 1280;
        case 2: return 3840;
        default: return 1920;
    }
}

- (NSInteger)chosenHeight {
    switch (_resolutionSelector.selectedSegmentIndex) {
        case 0: return 720;
        case 2: return 2160;
        default: return 1080;
    }
}

- (void)updateBitrate {
    NSInteger fps = [self chosenFPS];
    NSInteger pixels = [self chosenWidth] * [self chosenHeight];

    struct { NSInteger pixels; int factor; } resTable[] = {
        { 1280*720, 5 }, { 1920*1080, 10 }, { 3840*2160, 40 }, { -1, -1 }
    };

    float resolutionFactor = 10;
    for (int i = 0; resTable[i].pixels != -1; i++) {
        if (pixels <= resTable[i].pixels) {
            resolutionFactor = resTable[i].factor;
            break;
        }
    }

    float frameRateFactor = (fps <= 60 ? fps : (sqrtf(fps / 60.f) * 60.f)) / 30.f;
    _bitrate = MIN((NSInteger)roundf(resolutionFactor * frameRateFactor) * 1000, 100000);
    [self syncBitrateControlAnimated:YES];
    [self updateBitrateLabel];
}

- (void)syncBitrateControlAnimated:(BOOL)animated {
#if TARGET_OS_TV
    int count = (int)(sizeof(bitratePresets) / sizeof(*bitratePresets));
    int bestIndex = 0;
    for (int i = 0; i < count; i++) {
        if (_bitrate >= bitratePresets[i]) {
            bestIndex = i;
        }
    }
    _bitratePresets.selectedSegmentIndex = bestIndex;
#else
    [_bitrateSlider setValue:[self sliderIndexForBitrate:_bitrate] animated:animated];
#endif
}

#if TARGET_OS_TV
- (void)bitratePresetChanged {
    NSInteger idx = _bitratePresets.selectedSegmentIndex;
    int count = (int)(sizeof(bitratePresets) / sizeof(*bitratePresets));
    if (idx < 0 || idx >= count) {
        return;
    }
    _bitrate = bitratePresets[idx];
    [self updateBitrateLabel];
}
#else
- (void)bitrateSliderMoved {
    int idx = (int)_bitrateSlider.value;
    int count = (int)(sizeof(bitrateTable) / sizeof(*bitrateTable));
    if (idx >= count) idx = count - 1;
    _bitrate = bitrateTable[idx];
    [self updateBitrateLabel];
}
#endif

- (void)updateBitrateLabel {
    _bitrateLabel.text = [NSString stringWithFormat:bitrateFormat, _bitrate / 1000.0];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    if (textField == _hostField) {
        // Defer to the next runloop. On tvOS the host field's keyboard is still
        // dismissing when this fires; advancing the first responder synchronously
        // leaves the app field focused but never opens its keyboard.
        dispatch_async(dispatch_get_main_queue(), ^{
            [self->_appNameField becomeFirstResponder];
        });
    } else {
        [textField resignFirstResponder];
    }
    return YES;
}

@end
