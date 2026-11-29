//
//  GLControllerDetailViewController.m
//  GameLink
//

#import "GLControllerDetailViewController.h"
#import "GLControllerRemapViewController.h"
#import "GLControllerNavigator.h"
#import "GLControllerTracker.h"
#import "GLStyle.h"
#import "ControllerButtonRemap.h"

#if TARGET_OS_TV
#define GL_GROUPED_TABLE_STYLE UITableViewStyleGrouped
#else
#define GL_GROUPED_TABLE_STYLE UITableViewStyleInsetGrouped
#endif

typedef NS_ENUM(NSInteger, GLDetailRow) {
    GLDetailRowName,
    GLDetailRowPlayer,
    GLDetailRowIdentify,
    GLDetailRowThisIs,
    GLDetailRowButtons,
    GLDetailRowForget,
};

@interface GLControllerDetailViewController () <GLControllerNavigatorDelegate>
@end

@implementation GLControllerDetailViewController {
    NSString* _identifier;
    NSArray<NSArray<NSNumber*>*>* _sections;   // GLDetailRow per row
    GLControllerNavigator* _navigator;
    NSInteger _highlighted;                    // flat row index for controller navigation
}

- (instancetype)initWithRecordIdentifier:(NSString*)identifier {
    self = [super initWithStyle:GL_GROUPED_TABLE_STYLE];
    if (self) {
        _identifier = [identifier copy];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload)
                                                 name:GLControllerTrackerDidChangeNotification object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reload];
    _navigator = [[GLControllerNavigator alloc] initWithControllerKey:nil];
    _navigator.delegate = self;
    [_navigator attach];
    if (_navigator.hasController) {
        [self highlight:_highlighted];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_navigator detach];
    _navigator = nil;
}

#pragma mark - Model

- (GLControllerRecord*)record {
    return [[GLControllerRegistry sharedRegistry] recordWithIdentifier:_identifier];
}

- (GCController*)controller {
    return [[GLControllerTracker sharedTracker] controllerForRecord:_identifier];
}

- (void)reload {
    GLControllerRecord* record = [self record];
    if (record == nil) {
        // Forgotten
        if (self.navigationController.topViewController == self) {
            [self.navigationController popViewControllerAnimated:YES];
        }
        return;
    }
    self.title = record.name;

    NSMutableArray* first = [@[ @(GLDetailRowName), @(GLDetailRowPlayer) ] mutableCopy];
    if ([self controller] != nil) {
        [first addObject:@(GLDetailRowIdentify)];
        // Only when the app may have mixed it up with another of the same model
        BOOL exact = record.deviceID.length > 0 &&
            [[GLControllerTracker sharedTracker] matchKindForController:[self controller]] != GLControllerMatchGuess;
        if (!exact && [[GLControllerRegistry sharedRegistry] recordsLike:record].count > 0) {
            [first addObject:@(GLDetailRowThisIs)];
        }
    }
    _sections = @[ first, @[ @(GLDetailRowButtons) ], @[ @(GLDetailRowForget) ] ];
    [self.tableView reloadData];
}

- (GLDetailRow)rowAt:(NSIndexPath*)indexPath {
    return (GLDetailRow)[_sections[indexPath.section][indexPath.row] integerValue];
}

- (NSUInteger)playerOrderIndex {
    NSArray<GLControllerRecord*>* records = [GLControllerRegistry sharedRegistry].records;
    for (NSUInteger i = 0; i < records.count; i++) {
        if ([records[i].identifier isEqualToString:_identifier]) {
            return i;
        }
    }
    return 0;
}

- (NSString*)statusText {
    GLControllerRecord* record = [self record];
    GCController* controller = [self controller];
    if (controller == nil) {
        NSString* seen = @"";
        if (record.lastSeen != nil) {
            seen = [NSString stringWithFormat:@" Last used %@.",
                    [NSDateFormatter localizedStringFromDate:record.lastSeen dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterNoStyle]];
        }
        return [NSString stringWithFormat:@"Not connected.%@ Player order decides who is player 1, 2 and so on "
                "among the controllers connected when a stream starts.", seen];
    }
    GLControllerTracker* tracker = [GLControllerTracker sharedTracker];
    NSString* recognised;
    GLControllerMatchKind kind = [tracker matchKindForController:controller];
    if (record.deviceID.length > 0 && kind != GLControllerMatchGuess) {
        kind = GLControllerMatchDevice;   // a new or model match that has learned its device id
    }
    switch (kind) {
        case GLControllerMatchDevice:
            recognised = @"Recognised exactly (by its Bluetooth address).";
            break;
        case GLControllerMatchModel:
        case GLControllerMatchNew:
            recognised = @"Recognised by its model (the only one of this model).";
            break;
        case GLControllerMatchGuess:
            recognised = @"A guess: another controller of the same model is known and the app cannot tell them "
                          "apart. If this is the wrong one, use This Is.";
            break;
    }
    return [NSString stringWithFormat:@"Connected as player %lu. %@",
            (unsigned long)[tracker playerNumberForRecord:_identifier], recognised];
}

#pragma mark - Actions

- (void)rename {
    GLControllerRecord* record = [self record];
    UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"Controller Name"
                                                                   message:@"Shown in GameLink's lists and the stream menu, and sent to the host. Leave empty for the name the controller gives itself."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField* field) {
        field.text = record.hasCustomName ? record.name : @"";
        field.placeholder = record.defaultName;
        field.autocapitalizationType = UITextAutocapitalizationTypeWords;
        field.returnKeyType = UIReturnKeyDone;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController* weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction* action) {
        [[GLControllerRegistry sharedRegistry] renameRecord:self->_identifier to:weakAlert.textFields.firstObject.text];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)choosePlayerOrderFrom:(NSIndexPath*)indexPath {
    NSUInteger count = [GLControllerRegistry sharedRegistry].records.count;
    UIAlertController* sheet = [UIAlertController alertControllerWithTitle:@"Player Order"
                                                                   message:@"Among the controllers connected when a stream starts, the one first in this order is player 1."
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    NSUInteger current = [self playerOrderIndex];
    for (NSUInteger i = 0; i < count; i++) {
        NSString* title = [NSString stringWithFormat:@"%lu%@", (unsigned long)(i + 1), i == current ? @" (now)" : @""];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction* action) {
            [[GLControllerRegistry sharedRegistry] moveRecord:self->_identifier toIndex:i];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentSheet:sheet from:indexPath];
}

- (void)chooseThisIsFrom:(NSIndexPath*)indexPath {
    GLControllerRecord* record = [self record];
    GCController* controller = [self controller];
    if (controller == nil) {
        return;
    }
    UIAlertController* sheet = [UIAlertController alertControllerWithTitle:@"Which controller is this?"
                                                                   message:[NSString stringWithFormat:@"The controller now called \"%@\" is really:", record.name]
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (GLControllerRecord* other in [[GLControllerRegistry sharedRegistry] recordsLike:record]) {
        NSString* identifier = other.identifier;
        [sheet addAction:[UIAlertAction actionWithTitle:other.name style:UIAlertActionStyleDefault handler:^(UIAlertAction* action) {
            [[GLControllerTracker sharedTracker] setController:controller isRecord:identifier];
            // Follow the physical controller to its record's screen
            self->_identifier = [identifier copy];
            [self reload];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentSheet:sheet from:indexPath];
}

- (void)confirmForget {
    GLControllerRecord* record = [self record];
    UIAlertController* alert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Forget %@?", record.name]
                                                                   message:@"Its name, player order, button mapping and host type are removed. If it is connected it is added again as a new controller."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Forget" style:UIAlertActionStyleDestructive handler:^(UIAlertAction* action) {
        [[GLControllerRegistry sharedRegistry] forgetRecord:self->_identifier];
        [self.navigationController popViewControllerAnimated:YES];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)presentSheet:(UIAlertController*)sheet from:(NSIndexPath*)indexPath {
    UITableViewCell* cell = [self.tableView cellForRowAtIndexPath:indexPath];
    sheet.popoverPresentationController.sourceView = cell ?: self.view;
    sheet.popoverPresentationController.sourceRect = cell ? cell.bounds : self.view.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)activate:(NSIndexPath*)indexPath {
    switch ([self rowAt:indexPath]) {
        case GLDetailRowName:
            [self rename];
            break;
        case GLDetailRowPlayer:
            [self choosePlayerOrderFrom:indexPath];
            break;
        case GLDetailRowIdentify:
            [[GLControllerTracker sharedTracker] identifyController:[self controller]];
            break;
        case GLDetailRowThisIs:
            [self chooseThisIsFrom:indexPath];
            break;
        case GLDetailRowButtons: {
            GLControllerRemapViewController* vc =
                [[GLControllerRemapViewController alloc] initWithControllerKey:_identifier displayName:[self record].name];
            [self.navigationController pushViewController:vc animated:YES];
            break;
        }
        case GLDetailRowForget:
            [self confirmForget];
            break;
    }
}

#pragma mark - Controller navigation (iOS, Mac)

- (NSArray<NSIndexPath*>*)flatRows {
    NSMutableArray* rows = [NSMutableArray array];
    for (NSUInteger s = 0; s < _sections.count; s++) {
        for (NSUInteger r = 0; r < _sections[s].count; r++) {
            [rows addObject:[NSIndexPath indexPathForRow:r inSection:s]];
        }
    }
    return rows;
}

- (void)highlight:(NSInteger)index {
    NSArray<NSIndexPath*>* rows = [self flatRows];
    if (rows.count == 0) {
        return;
    }
    _highlighted = MAX(0, MIN(index, (NSInteger)rows.count - 1));
#if !TARGET_OS_TV
    // tvOS shows the focus instead (a selection would be a second highlight)
    [self.tableView selectRowAtIndexPath:rows[_highlighted] animated:NO scrollPosition:UITableViewScrollPositionMiddle];
#endif
}

- (void)navigatorMove:(int)delta {
    [self highlight:_highlighted + delta];
}

- (void)navigatorConfirm {
    NSArray<NSIndexPath*>* rows = [self flatRows];
    if (_highlighted < (NSInteger)rows.count && self.presentedViewController == nil) {
        [self activate:rows[_highlighted]];
    }
}

- (void)navigatorCancel {
    if (self.presentedViewController == nil) {
        [self.navigationController popViewControllerAnimated:YES];
    }
}

- (void)navigatorCapturedFlag:(int)flag {
}

#pragma mark - Table view

- (NSInteger)numberOfSectionsInTableView:(UITableView*)tableView {
    return _sections.count;
}

- (NSInteger)tableView:(UITableView*)tableView numberOfRowsInSection:(NSInteger)section {
    return _sections[section].count;
}

- (NSString*)tableView:(UITableView*)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return [self statusText];
    }
    if (section == 2) {
        GCController* controller = [self controller];
        GLControllerRecord* record = [self record];
        NSString* text = [NSString stringWithFormat:@"Model: %@ (%@).", record.vendorName,
                          record.productCategory.length > 0 ? record.productCategory : @"no category"];
        if (controller != nil) {
            text = [text stringByAppendingFormat:@"\n%@", [[GLControllerTracker sharedTracker] deviceIDDiagnosticsForController:controller]];
        } else if (record.deviceID.length > 0) {
            text = [text stringByAppendingFormat:@"\n%@", [GLControllerTracker describeDeviceID:record.deviceID]];
        }
        return text;
    }
    return nil;
}

- (UITableViewCell*)tableView:(UITableView*)tableView cellForRowAtIndexPath:(NSIndexPath*)indexPath {
    static NSString* identifier = @"detailCell";
    UITableViewCell* cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:identifier];
    }
    GLControllerRecord* record = [self record];
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.detailTextLabel.text = nil;
#if TARGET_OS_TV
    cell.textLabel.textColor = GLColorText();
    cell.detailTextLabel.textColor = GLColorSecondaryText();
#else
    cell.textLabel.textColor = [UIColor labelColor];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
#endif
    switch ([self rowAt:indexPath]) {
        case GLDetailRowName:
            cell.textLabel.text = @"Name";
            cell.detailTextLabel.text = record.name;
            break;
        case GLDetailRowPlayer:
            cell.textLabel.text = @"Player Order";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu", (unsigned long)[self playerOrderIndex] + 1];
            break;
        case GLDetailRowIdentify:
            cell.textLabel.text = @"Identify";
            cell.detailTextLabel.text = @"Rumble and blink";
            break;
        case GLDetailRowThisIs:
            cell.textLabel.text = @"This Is…";
            cell.detailTextLabel.text = [[GLControllerTracker sharedTracker] matchKindForController:[self controller]] == GLControllerMatchGuess
                ? @"Not sure" : nil;
            break;
        case GLDetailRowButtons: {
            cell.textLabel.text = @"Buttons and Host Type";
            NSInteger type = [ControllerButtonRemap typeOverrideForControllerKey:_identifier];
            cell.detailTextLabel.text = [ControllerButtonRemap nameForType:type];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;
        }
        case GLDetailRowForget:
            cell.textLabel.text = @"Forget This Controller";
#if TARGET_OS_TV
            cell.textLabel.textColor = GLColorDestructive();
#else
            cell.textLabel.textColor = [UIColor systemRedColor];
#endif
            break;
    }
    return cell;
}

- (void)tableView:(UITableView*)tableView didSelectRowAtIndexPath:(NSIndexPath*)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSUInteger flat = 0;
    for (NSInteger s = 0; s < indexPath.section; s++) {
        flat += _sections[s].count;
    }
    _highlighted = flat + indexPath.row;
    [self activate:indexPath];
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
