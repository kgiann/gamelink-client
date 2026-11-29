//
//  GLControllerListViewController.m
//  GameLink
//

#import "GLControllerListViewController.h"
#import "GLControllerDetailViewController.h"
#import "GLControllerTracker.h"
#import "GLControllerNavigator.h"
#import "GLStyle.h"

@import GameController;

#if TARGET_OS_TV
#define GL_GROUPED_TABLE_STYLE UITableViewStyleGrouped
#else
#define GL_GROUPED_TABLE_STYLE UITableViewStyleInsetGrouped
#endif

@interface GLControllerListViewController () <GLControllerNavigatorDelegate>
@end

// Section 0: connected controllers in player order. Section 1: the others.
@implementation GLControllerListViewController {
    NSArray<NSArray<GLControllerRecord*>*>* _sections;
    GLControllerNavigator* _navigator;
    NSInteger _highlightedRow;          // flat index for controller navigation
    NSString* _pressedIdentifier;       // the record whose pad was just used ("this one")
    NSIndexPath* _preferredFocus;
}

- (instancetype)init {
    return [super initWithStyle:GL_GROUPED_TABLE_STYLE];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Controllers";
#if TARGET_OS_TV
    self.tableView.remembersLastFocusedIndexPath = YES;
#endif
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload)
                                                 name:GLControllerTrackerDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(padUsed:)
                                                 name:GLControllerTrackerPadUsedNotification object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [[GLControllerTracker sharedTracker] start];
    [self reload];

    _navigator = [[GLControllerNavigator alloc] initWithControllerKey:nil];
    _navigator.delegate = self;
    [_navigator attach];
    if (_navigator.hasController && [self flatRows].count > 0) {
        [self highlightRow:_highlightedRow];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_navigator detach];
    _navigator = nil;
}

#pragma mark - Model

- (void)reload {
    GLControllerTracker* tracker = [GLControllerTracker sharedTracker];
    NSMutableArray<GLControllerRecord*>* connected = [NSMutableArray array];
    for (GCController* controller in tracker.connectedControllersInPlayerOrder) {
        GLControllerRecord* record = [tracker recordForController:controller];
        if (record != nil) {
            [connected addObject:record];
        }
    }
    NSMutableArray<GLControllerRecord*>* others = [NSMutableArray array];
    for (GLControllerRecord* record in [GLControllerRegistry sharedRegistry].records) {
        if (![connected containsObject:record]) {
            [others addObject:record];
        }
    }
    _sections = @[ connected, others ];
    [self.tableView reloadData];
}

- (NSArray<NSIndexPath*>*)flatRows {
    NSMutableArray* rows = [NSMutableArray array];
    for (NSUInteger s = 0; s < _sections.count; s++) {
        for (NSUInteger r = 0; r < _sections[s].count; r++) {
            [rows addObject:[NSIndexPath indexPathForRow:r inSection:s]];
        }
    }
    return rows;
}

- (BOOL)isEmpty {
    return _sections[0].count + _sections[1].count == 0;
}

// The user pressed a button on a pad other than the one in use: show its row.
- (void)padUsed:(NSNotification*)note {
    if (self.view.window == nil || self.navigationController.topViewController != self) {
        return;
    }
    GLControllerRecord* record = [[GLControllerTracker sharedTracker] recordForController:note.object];
    NSUInteger row = [_sections[0] indexOfObject:record];
    if (record == nil || row == NSNotFound) {
        return;
    }
    _pressedIdentifier = record.identifier;
    NSIndexPath* path = [NSIndexPath indexPathForRow:row inSection:0];
    [self.tableView reloadRowsAtIndexPaths:@[ path ] withRowAnimation:UITableViewRowAnimationNone];
    _highlightedRow = row;
#if TARGET_OS_TV
    _preferredFocus = path;
    [self.tableView setNeedsFocusUpdate];
    [self.tableView updateFocusIfNeeded];
#else
    [self.tableView selectRowAtIndexPath:path animated:YES scrollPosition:UITableViewScrollPositionMiddle];
#endif
    NSString* identifier = record.identifier;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if ([self->_pressedIdentifier isEqualToString:identifier]) {
            self->_pressedIdentifier = nil;
            [self reload];
        }
    });
}

#pragma mark - Controller navigation

- (void)highlightRow:(NSInteger)row {
    NSArray<NSIndexPath*>* rows = [self flatRows];
    if (rows.count == 0) {
        return;
    }
    _highlightedRow = MAX(0, MIN(row, (NSInteger)rows.count - 1));
#if !TARGET_OS_TV
    // tvOS shows the focus instead (a selection would be a second highlight)
    [self.tableView selectRowAtIndexPath:rows[_highlightedRow]
                                animated:NO
                          scrollPosition:UITableViewScrollPositionMiddle];
#endif
}

- (void)openRecord:(GLControllerRecord*)record {
    GLControllerDetailViewController* vc = [[GLControllerDetailViewController alloc] initWithRecordIdentifier:record.identifier];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)navigatorMove:(int)delta {
    [self highlightRow:_highlightedRow + delta];
}

- (void)navigatorConfirm {
    NSArray<NSIndexPath*>* rows = [self flatRows];
    if (_highlightedRow < (NSInteger)rows.count) {
        NSIndexPath* path = rows[_highlightedRow];
        [self openRecord:_sections[path.section][path.row]];
    }
}

- (void)navigatorCancel {
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)navigatorCapturedFlag:(int)flag {
    // Not used on this screen.
}

#pragma mark - Table view

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return [self isEmpty] ? 1 : 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if ([self isEmpty]) {
        return 1;
    }
    return _sections[section].count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if ([self isEmpty]) {
        return nil;
    }
    if (section == 0) {
        return _sections[0].count > 0 ? @"Players" : nil;
    }
    return _sections[1].count > 0 ? @"Not Connected" : nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    // Under the last section with rows (once: section 1 is there even when empty).
    if ([self isEmpty] || (section == 1 && _sections[1].count > 0) || (section == 0 && _sections[1].count == 0)) {
        return @"Each controller keeps its own name, button mapping and host type. When a stream starts, the "
                "connected controllers become players in the order shown; change it in a controller's Player Order. "
                "Press a button on a controller to find its row.";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString* identifier = @"controllerCell";
    UITableViewCell* cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:identifier];
    }
#if TARGET_OS_TV
    cell.textLabel.textColor = GLColorText();
#else
    cell.textLabel.textColor = [UIColor labelColor];
#endif

    if ([self isEmpty]) {
        cell.textLabel.text = @"No controllers yet";
        cell.detailTextLabel.text = @"Connect a controller to name and configure it.";
#if TARGET_OS_TV
        cell.detailTextLabel.textColor = GLColorSecondaryText();
#else
        cell.textLabel.textColor = [UIColor secondaryLabelColor];
#endif
        cell.accessoryType = UITableViewCellAccessoryNone;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    GLControllerRecord* record = _sections[indexPath.section][indexPath.row];
    GLControllerTracker* tracker = [GLControllerTracker sharedTracker];
    NSString* model = record.hasCustomName ? record.vendorName : nil;
    if (indexPath.section == 0) {
        GCController* controller = [tracker controllerForRecord:record.identifier];
        BOOL guess = controller != nil && [tracker matchKindForController:controller] == GLControllerMatchGuess;
        NSMutableArray* parts = [NSMutableArray arrayWithObject:[NSString stringWithFormat:@"Player %lu", (unsigned long)(indexPath.row + 1)]];
        if (model.length > 0) [parts addObject:model];
        if (guess) [parts addObject:@"not sure which one"];
        if ([_pressedIdentifier isEqualToString:record.identifier]) [parts addObject:@"this one"];
        cell.textLabel.text = record.name;
        cell.detailTextLabel.text = [parts componentsJoinedByString:@" · "];
        cell.detailTextLabel.textColor = guess ? [UIColor systemOrangeColor] : [UIColor systemGreenColor];
    } else {
        cell.textLabel.text = record.name;
        cell.detailTextLabel.text = model.length > 0 ? [model stringByAppendingString:@" · Not connected"] : @"Not connected";
#if TARGET_OS_TV
        cell.detailTextLabel.textColor = GLColorSecondaryText();
#else
        cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
#endif
    }
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if ([self isEmpty]) {
        return;
    }
    [self openRecord:_sections[indexPath.section][indexPath.row]];
}

#if TARGET_OS_TV
- (NSIndexPath*)indexPathForPreferredFocusedViewInTableView:(UITableView*)tableView {
    NSIndexPath* path = _preferredFocus;
    _preferredFocus = nil;
    return path;
}
#endif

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

@end
