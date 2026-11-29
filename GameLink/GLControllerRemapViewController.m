//
//  GLControllerRemapViewController.m
//  GameLink
//

#import "GLControllerRemapViewController.h"
#import "GLControllerNavigator.h"
#import "GLStyle.h"
#import "ControllerButtonRemap.h"
#include "Limelight.h"

#if TARGET_OS_TV
#define GL_GROUPED_TABLE_STYLE UITableViewStyleGrouped
#else
#define GL_GROUPED_TABLE_STYLE UITableViewStyleInsetGrouped
#endif

#pragma mark - Physical button picker

// Pushed selection list of physical buttons (+ None). Reports the picked flag
// through its completion block.
@interface GLButtonPickerViewController : UITableViewController
@property (nonatomic, copy) void (^onPick)(int flag);
- (instancetype)initWithCurrentFlag:(int)currentFlag;
@end

@implementation GLButtonPickerViewController {
    NSArray<NSDictionary *>* _options;
    int _currentFlag;
}

- (instancetype)initWithCurrentFlag:(int)currentFlag {
    self = [super initWithStyle:GL_GROUPED_TABLE_STYLE];
    if (self) {
        _options = [ControllerButtonRemap targetButtons];
        _currentFlag = currentFlag;
        self.title = @"Physical Button";
    }
    return self;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return _options.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString* identifier = @"targetCell";
    UITableViewCell* cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:identifier];
    }
    NSDictionary* option = _options[indexPath.row];
    cell.textLabel.text = option[@"name"];
    cell.accessoryType = ([option[@"flag"] intValue] == _currentFlag)
        ? UITableViewCellAccessoryCheckmark
        : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    int flag = [_options[indexPath.row][@"flag"] intValue];
    if (self.onPick) {
        self.onPick(flag);
    }
    [self.navigationController popViewControllerAnimated:YES];
}


#if TARGET_OS_TV
// GameLink's look over the Settings backdrop (see GLStyle).
- (void)tableView:(UITableView*)tableView willDisplayCell:(UITableViewCell*)cell forRowAtIndexPath:(NSIndexPath*)indexPath {
    GLStyleCell(cell);
}

- (void)tableView:(UITableView*)tableView willDisplayHeaderView:(UIView*)view forSection:(NSInteger)section {
    GLStyleHeaderFooter(view, YES);
}

- (void)tableView:(UITableView*)tableView didUpdateFocusInContext:(UITableViewFocusUpdateContext*)context withAnimationCoordinator:(UIFocusAnimationCoordinator*)coordinator {
    GLStyleTableFocusChange(context);
}

- (void)tableView:(UITableView*)tableView willDisplayFooterView:(UIView*)view forSection:(NSInteger)section {
    GLStyleHeaderFooter(view, NO);
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    GLStyleTableView(self.tableView);
    self.view.backgroundColor = UIColor.clearColor;
}
#endif

@end

#pragma mark - Controller type picker

// Pushed selection list of controller types (Automatic first). Reports the
// picked type through its completion block.
@interface GLControllerTypePickerViewController : UITableViewController
@property (nonatomic, copy) void (^onPick)(NSInteger type);
- (instancetype)initWithCurrentType:(NSInteger)currentType detectedName:(NSString *)detectedName;
@end

@implementation GLControllerTypePickerViewController {
    NSArray<NSDictionary *>* _options;
    NSInteger _currentType;
    NSString* _detectedName;
}

- (instancetype)initWithCurrentType:(NSInteger)currentType detectedName:(NSString *)detectedName {
    self = [super initWithStyle:GL_GROUPED_TABLE_STYLE];
    if (self) {
        _options = [ControllerButtonRemap typeChoices];
        _currentType = currentType;
        _detectedName = [detectedName copy];
        self.title = @"Report to Host As";
    }
    return self;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return _options.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return @"The host emulates this kind of controller for it. Only Nintendo (Switch Pro) "
            "and PlayStation (DualSense) pads show their battery in Steam. Applies from "
            "the next time the controller connects to a stream.";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString* identifier = @"typeCell";
    UITableViewCell* cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1
                                      reuseIdentifier:identifier];
    }
    NSDictionary* option = _options[indexPath.row];
    NSInteger type = [option[@"type"] integerValue];
    cell.textLabel.text = option[@"name"];
    cell.detailTextLabel.text = (type == GLControllerTypeAuto) ? _detectedName : nil;
    cell.accessoryType = (type == _currentType)
        ? UITableViewCellAccessoryCheckmark
        : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSInteger type = [_options[indexPath.row][@"type"] integerValue];
    if (self.onPick) {
        self.onPick(type);
    }
    [self.navigationController popViewControllerAnimated:YES];
}


#if TARGET_OS_TV
// GameLink's look over the Settings backdrop (see GLStyle).
- (void)tableView:(UITableView*)tableView willDisplayCell:(UITableViewCell*)cell forRowAtIndexPath:(NSIndexPath*)indexPath {
    GLStyleCell(cell);
}

- (void)tableView:(UITableView*)tableView willDisplayHeaderView:(UIView*)view forSection:(NSInteger)section {
    GLStyleHeaderFooter(view, YES);
}

- (void)tableView:(UITableView*)tableView didUpdateFocusInContext:(UITableViewFocusUpdateContext*)context withAnimationCoordinator:(UIFocusAnimationCoordinator*)coordinator {
    GLStyleTableFocusChange(context);
}

- (void)tableView:(UITableView*)tableView willDisplayFooterView:(UIView*)view forSection:(NSInteger)section {
    GLStyleHeaderFooter(view, NO);
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    GLStyleTableView(self.tableView);
    self.view.backgroundColor = UIColor.clearColor;
}
#endif

@end

#pragma mark - Remap screen

@interface GLControllerRemapViewController () <GLControllerNavigatorDelegate>
@end

@implementation GLControllerRemapViewController {
    NSString* _key;
    NSString* _name;
    NSArray<NSDictionary *>* _outputs;                     // host output buttons (rows)
    NSMutableDictionary<NSNumber *, NSNumber *>* _mapping;  // physical(source) flag -> output(target) flag

    GLControllerNavigator* _navigator;
    NSInteger _highlightedRow;
    BOOL _capturing;
    UIView* _captureOverlay;
    UILabel* _captureLabel;
    NSMutableSet<NSNumber*>* _swallowedPresses;   // tvOS: UIPressType values
}

- (instancetype)initWithControllerKey:(NSString *)key displayName:(NSString *)name {
    self = [super initWithStyle:GL_GROUPED_TABLE_STYLE];
    if (self) {
        _key = [key copy];
        _name = [name copy];
        _outputs = [ControllerButtonRemap remappableButtons];
        _mapping = [[ControllerButtonRemap mappingForControllerKey:key] mutableCopy];
        _swallowedPresses = [NSMutableSet set];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = _name;
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Reset"
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(resetTapped)];
    _highlightedRow = 0;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];

    _navigator = [[GLControllerNavigator alloc] initWithControllerKey:_key];
    _navigator.delegate = self;
    [_navigator attach];

    if (_navigator.hasController) {
        [self highlightRow:_highlightedRow];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self endCapture];
    [_navigator detach];
    _navigator = nil;
}

#pragma mark - Mapping model (stored as physical -> output; displayed output -> physical)

// What output a physical button currently emits (identity if not remapped).
- (int)outputForPhysical:(int)physical {
    NSNumber* target = _mapping[@(physical)];
    return target != nil ? target.intValue : physical;
}

// Which physical button currently produces a given output, or 0 if none.
- (int)physicalForOutput:(int)output {
    for (NSDictionary* button in _outputs) {
        int physical = [button[@"flag"] intValue];
        if ([self outputForPhysical:physical] == output) {
            return physical;
        }
    }
    return 0;
}

- (void)setPhysical:(int)physical toOutput:(int)output {
    if (output == physical) {
        [_mapping removeObjectForKey:@(physical)];   // identity
    } else {
        _mapping[@(physical)] = @(output);
    }
}

// Make `physical` produce `output`. To keep each output driven by a distinct
// physical button, swap targets with whatever physical currently produces it.
- (void)assignOutput:(int)output physical:(int)physical {
    if (physical == 0) {
        // Disable: whatever produces this output is turned off.
        int current = [self physicalForOutput:output];
        if (current != 0) {
            _mapping[@(current)] = @(0);
        }
    } else {
        int currentProducer = [self physicalForOutput:output];   // may be 0
        if (currentProducer == physical) {
            return; // already mapped
        }
        int displacedOutput = [self outputForPhysical:physical];  // what P emitted before
        [self setPhysical:physical toOutput:output];
        if (currentProducer != 0) {
            // Give the old producer P's previous output so nothing is lost.
            [self setPhysical:currentProducer toOutput:displacedOutput];
        }
    }

    [ControllerButtonRemap saveMapping:_mapping forControllerKey:_key];
    [self.tableView reloadData];
    [self highlightRow:_highlightedRow];
}

#pragma mark - Controller highlight

// Rows are numbered across both sections for controller navigation: the button
// rows first, then the controller type row (section 1) at index _outputs.count.
- (BOOL)isTypeRow:(NSInteger)row {
    return row == (NSInteger)_outputs.count;
}

- (void)highlightRow:(NSInteger)row {
    if (row < 0) row = 0;
    if (row > (NSInteger)_outputs.count) row = _outputs.count;
    _highlightedRow = row;

    NSIndexPath* indexPath = [self isTypeRow:row]
        ? [NSIndexPath indexPathForRow:0 inSection:1]
        : [NSIndexPath indexPathForRow:row inSection:0];
#if !TARGET_OS_TV
    // tvOS shows the focus instead (a selection would be a second highlight)
    [self.tableView selectRowAtIndexPath:indexPath
                                animated:NO
                          scrollPosition:UITableViewScrollPositionMiddle];
#else
    (void)indexPath;
#endif
}

#pragma mark - Capture mode

- (void)beginCaptureForRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)_outputs.count) {
        return;
    }
    _highlightedRow = row;
    _capturing = YES;
    _navigator.captureMode = YES;

    NSString* outputName = _outputs[row][@"name"];
    [self showCaptureOverlayForOutput:outputName];
}

- (void)endCapture {
    _capturing = NO;
    if (_navigator) {
        _navigator.captureMode = NO;
    }
    [self hideCaptureOverlay];
}

- (void)showCaptureOverlayForOutput:(NSString*)outputName {
    UIView* host = self.navigationController.view ?: self.view;

    _captureOverlay = [[UIView alloc] initWithFrame:host.bounds];
    _captureOverlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _captureOverlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.75];

    _captureLabel = [[UILabel alloc] init];
    _captureLabel.numberOfLines = 0;
    _captureLabel.textAlignment = NSTextAlignmentCenter;
    _captureLabel.textColor = [UIColor whiteColor];
    _captureLabel.font = GLFontTitle();
    _captureLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _captureLabel.text = [NSString stringWithFormat:@"Press the physical button for\n\"%@\"", outputName];
    [_captureOverlay addSubview:_captureLabel];

    UIButton* cancelButton = [GLButton pillWithTitle:@"Cancel" symbol:nil];
    [cancelButton addTarget:self action:@selector(captureCancelTapped) forControlEvents:UIControlEventPrimaryActionTriggered];
    [_captureOverlay addSubview:cancelButton];

    [host addSubview:_captureOverlay];

    [NSLayoutConstraint activateConstraints:@[
        [_captureLabel.centerXAnchor constraintEqualToAnchor:_captureOverlay.centerXAnchor],
        [_captureLabel.centerYAnchor constraintEqualToAnchor:_captureOverlay.centerYAnchor],
        [_captureLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:_captureOverlay.leadingAnchor constant:20],
        [_captureLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_captureOverlay.trailingAnchor constant:-20],

        [cancelButton.topAnchor constraintEqualToAnchor:_captureLabel.bottomAnchor constant:(GLStyleIsTV() ? 48 : 24)],
        [cancelButton.centerXAnchor constraintEqualToAnchor:_captureOverlay.centerXAnchor],
    ]];
}

- (void)hideCaptureOverlay {
    [_captureOverlay removeFromSuperview];
    _captureOverlay = nil;
    _captureLabel = nil;
}

- (void)captureCancelTapped {
    [self endCapture];
}

#if TARGET_OS_TV
// While waiting for a button, Select and Menu (the controller's A and B to the
// focus engine) are the answer, not a selection or Back. A press swallowed when
// it began is swallowed when it ends too, even though the captured button has
// ended the capture by then. Menu from the Siri Remote (which the capture does
// not see) cancels.
- (void)pressesBegan:(NSSet<UIPress*>*)presses withEvent:(UIPressesEvent*)event {
    NSMutableSet<UIPress*>* passOn = [NSMutableSet set];
    for (UIPress* press in presses) {
        if (_capturing && (press.type == UIPressTypeMenu || press.type == UIPressTypeSelect)) {
            [_swallowedPresses addObject:@(press.type)];
        } else {
            [passOn addObject:press];
        }
    }
    if (passOn.count > 0) {
        [super pressesBegan:passOn withEvent:event];
    }
}

- (NSSet<UIPress*>*)endSwallowedPresses:(NSSet<UIPress*>*)presses {
    NSMutableSet<UIPress*>* passOn = [NSMutableSet set];
    for (UIPress* press in presses) {
        if ([_swallowedPresses containsObject:@(press.type)]) {
            [_swallowedPresses removeObject:@(press.type)];
            if (_capturing && press.type == UIPressTypeMenu) {
                [self endCapture];
            }
        } else {
            [passOn addObject:press];
        }
    }
    return passOn;
}

- (void)pressesEnded:(NSSet<UIPress*>*)presses withEvent:(UIPressesEvent*)event {
    NSSet<UIPress*>* passOn = [self endSwallowedPresses:presses];
    if (passOn.count > 0) {
        [super pressesEnded:passOn withEvent:event];
    }
}

- (void)pressesCancelled:(NSSet<UIPress*>*)presses withEvent:(UIPressesEvent*)event {
    NSSet<UIPress*>* passOn = [self endSwallowedPresses:presses];
    if (passOn.count > 0) {
        [super pressesCancelled:passOn withEvent:event];
    }
}
#endif

#pragma mark - GLControllerNavigatorDelegate

- (void)navigatorMove:(int)delta {
    if (_capturing) {
        return;
    }
    [self highlightRow:_highlightedRow + delta];
}

- (void)navigatorConfirm {
    if (_capturing) {
        return;
    }
    if ([self isTypeRow:_highlightedRow]) {
        [self showTypePicker];
        return;
    }
    [self beginCaptureForRow:_highlightedRow];
}

- (void)navigatorCancel {
    if (_capturing) {
        [self endCapture];
    } else {
        [self.navigationController popViewControllerAnimated:YES];
    }
}

- (void)navigatorCapturedFlag:(int)flag {
    if (!_capturing) {
        return;
    }

    int output = [_outputs[_highlightedRow][@"flag"] intValue];
    [self endCapture];
    // flag is the pressed physical button's natural flag.
    [self assignOutput:output physical:flag];
}

- (void)resetTapped {
    UIAlertController* confirm =
        [UIAlertController alertControllerWithTitle:@"Reset Mapping"
                                            message:@"Restore all buttons and the controller type on this controller to their defaults?"
                                     preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Cancel"
                                                style:UIAlertActionStyleCancel
                                              handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Reset"
                                                style:UIAlertActionStyleDestructive
                                              handler:^(UIAlertAction* action) {
        [self->_mapping removeAllObjects];
        [ControllerButtonRemap clearMappingForControllerKey:self->_key];
        [ControllerButtonRemap saveTypeOverride:GLControllerTypeAuto forControllerKey:self->_key];
        [self.tableView reloadData];
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

#pragma mark - Controller type

// Name of the type detected for a connected controller with this key, or nil.
- (NSString *)detectedTypeName {
    for (GCController* controller in [GCController controllers]) {
        if ([[ControllerButtonRemap keyForGamepad:controller] isEqualToString:_key]) {
            uint8_t detected = [ControllerButtonRemap detectedTypeForGamepad:controller];
            return detected == LI_CTYPE_UNKNOWN ? @"Not recognised" : [ControllerButtonRemap nameForType:detected];
        }
    }
    return nil;
}

- (void)showTypePicker {
    GLControllerTypePickerViewController* picker =
        [[GLControllerTypePickerViewController alloc] initWithCurrentType:[ControllerButtonRemap typeOverrideForControllerKey:_key]
                                                             detectedName:[self detectedTypeName]];
    __weak GLControllerRemapViewController* weakSelf = self;
    picker.onPick = ^(NSInteger type) {
        GLControllerRemapViewController* strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        [ControllerButtonRemap saveTypeOverride:type forControllerKey:strongSelf->_key];
        [strongSelf.tableView reloadData];
    };
    [self.navigationController pushViewController:picker animated:YES];
}

#pragma mark - Table view

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? _outputs.count : 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"Output  ◄  Physical Button" : @"Host";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 1) {
        return @"Which controller the host emulates for this one.";
    }
    return @"Each row is a host output. With a controller: D-pad to move, A to "
            "select an output, then press the physical button that should trigger "
            "it. B cancels or goes back.";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 1) {
        static NSString* typeIdentifier = @"typeCell";
        UITableViewCell* cell = [tableView dequeueReusableCellWithIdentifier:typeIdentifier];
        if (cell == nil) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1
                                          reuseIdentifier:typeIdentifier];
        }
        NSInteger type = [ControllerButtonRemap typeOverrideForControllerKey:_key];
        cell.textLabel.text = @"Report to Host As";
        cell.detailTextLabel.text = [ControllerButtonRemap nameForType:type];
        cell.detailTextLabel.textColor = (type != GLControllerTypeAuto) ? [UIColor systemBlueColor] : [UIColor secondaryLabelColor];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }

    static NSString* identifier = @"outputCell";
    UITableViewCell* cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1
                                      reuseIdentifier:identifier];
    }

    NSDictionary* output = _outputs[indexPath.row];
    int outputFlag = [output[@"flag"] intValue];
    int physical = [self physicalForOutput:outputFlag];
    BOOL remapped = (physical != outputFlag);

    cell.textLabel.text = output[@"name"];   // left: desired output
    cell.detailTextLabel.text = [ControllerButtonRemap nameForFlag:physical]; // right: physical button
    cell.detailTextLabel.textColor = remapped ? [UIColor systemBlueColor] : [UIColor secondaryLabelColor];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    if (indexPath.section == 1) {
        _highlightedRow = _outputs.count;
        [self showTypePicker];
        return;
    }

    if (_capturing) {
        return;
    }
#if TARGET_OS_TV
    // With a controller: press the physical button (the focus engine's select
    // is the controller's A). With the remote only: pick from a list.
    if (_navigator.hasController) {
        [self beginCaptureForRow:indexPath.row];
        return;
    }
#endif

    int output = [_outputs[indexPath.row][@"flag"] intValue];

    GLButtonPickerViewController* picker =
        [[GLButtonPickerViewController alloc] initWithCurrentFlag:[self physicalForOutput:output]];
    __weak GLControllerRemapViewController* weakSelf = self;
    picker.onPick = ^(int physical) {
        GLControllerRemapViewController* strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        [strongSelf assignOutput:output physical:physical];
    };
    [self.navigationController pushViewController:picker animated:YES];
}


#if TARGET_OS_TV
// GameLink's look over the Settings backdrop (see GLStyle).
- (void)tableView:(UITableView*)tableView willDisplayCell:(UITableViewCell*)cell forRowAtIndexPath:(NSIndexPath*)indexPath {
    GLStyleCell(cell);
}

- (void)tableView:(UITableView*)tableView willDisplayHeaderView:(UIView*)view forSection:(NSInteger)section {
    GLStyleHeaderFooter(view, YES);
}

- (void)tableView:(UITableView*)tableView didUpdateFocusInContext:(UITableViewFocusUpdateContext*)context withAnimationCoordinator:(UIFocusAnimationCoordinator*)coordinator {
    GLStyleTableFocusChange(context);
}

- (void)tableView:(UITableView*)tableView willDisplayFooterView:(UIView*)view forSection:(NSInteger)section {
    GLStyleHeaderFooter(view, NO);
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    GLStyleTableView(self.tableView);
    self.view.backgroundColor = UIColor.clearColor;
}
#endif

@end

