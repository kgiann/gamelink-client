//
//  GLAwayVPNViewController.m
//  GameLink
//

#import "GLAwayVPNViewController.h"

#if !TARGET_OS_TV

#import "GLAwayVPN.h"
#import "GLStyle.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static const int awayBitrates[] = { 2000, 4000, 6000, 8000, 10000, 15000, 20000, 30000 };

@interface GLAwayVPNViewController () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate, UIDocumentPickerDelegate>
@end

@implementation GLAwayVPNViewController {
    UITableView* _tableView;
    NSArray<NSDictionary*>* _sections;
    NSMutableDictionary<NSString*, UITableViewCell*>* _cells;

    GLVPNProfile* _profile;          // what the screen shows and saves
    BOOL _hasSavedCertificate;
    UITextField* _serverField;
    UITextField* _remoteIDField;
    UITextField* _localIDField;
    UITextField* _usernameField;
    UITextField* _passwordField;
    UITextField* _secretField;
    UITextField* _certPasswordField;
    BOOL _pickingProfile;            // the document picker is for a profile, not a .p12
    BOOL _saving;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Away";
    self.view.backgroundColor = UIColor.clearColor;
    _cells = [NSMutableDictionary dictionary];

    _profile = [[GLAwayVPN shared].profile copy] ?: [GLVPNProfile defaultProfile];
    _hasSavedCertificate = [GLAwayVPN shared].hasCertificate;

    _serverField = [self field:@"vpn.example.com" secure:NO];
    _remoteIDField = [self field:@"Same as the server" secure:NO];
    _localIDField = [self field:@"Optional" secure:NO];
    _usernameField = [self field:@"Required" secure:NO];
    _passwordField = [self field:@"Required" secure:YES];
    _secretField = [self field:@"Required" secure:YES];
    _certPasswordField = [self field:@"Optional" secure:YES];
    _serverField.keyboardType = UIKeyboardTypeURL;
    [self fillFields];

    _tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _tableView.translatesAutoresizingMaskIntoConstraints = NO;
    _tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    _tableView.dataSource = self;
    _tableView.delegate = self;
    GLStyleTableView(_tableView);
    [self.view addSubview:_tableView];
    [NSLayoutConstraint activateConstraints:@[
        [_tableView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
    ]];
    [self rebuild];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(vpnChanged)
                                                 name:GLAwayVPNDidChangeNotification object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    GLStyleTableView(_tableView);
}

- (void)vpnChanged {
    [_cells removeObjectForKey:@"status"];
    [_cells removeObjectForKey:@"remove"];
    [self rebuild];
}

#pragma mark Model

- (UITextField*)field:(NSString*)placeholder secure:(BOOL)secure {
    UITextField* field = [[UITextField alloc] init];
    field.placeholder = placeholder;
    field.secureTextEntry = secure;
    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    field.borderStyle = UITextBorderStyleNone;
    field.textAlignment = NSTextAlignmentRight;
    field.font = GLFontBody();
    field.adjustsFontForContentSizeCategory = YES;
    field.textColor = GLColorSecondaryText();
    field.clearButtonMode = UITextFieldViewModeWhileEditing;
    field.keyboardAppearance = UIKeyboardAppearanceDark;
    field.returnKeyType = UIReturnKeyDone;
    field.delegate = self;
    return field;
}

- (void)fillFields {
    _serverField.text = _profile.server;
    _remoteIDField.text = _profile.remoteID;
    _localIDField.text = _profile.localID;
    _usernameField.text = _profile.username;
    // Secrets are never shown; empty keeps the saved one.
    BOOL saved = [GLAwayVPN shared].state != GLAwayVPNStateNotSetUp;
    _passwordField.text = _profile.password;
    _passwordField.placeholder = saved ? @"Saved" : @"Required";
    _secretField.text = _profile.sharedSecret;
    _secretField.placeholder = saved ? @"Saved" : @"Required";
    _certPasswordField.text = _profile.certificatePassword;
}

- (void)readFields {
    NSCharacterSet* ws = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    _profile.server = [_serverField.text stringByTrimmingCharactersInSet:ws] ?: @"";
    _profile.remoteID = [_remoteIDField.text stringByTrimmingCharactersInSet:ws] ?: @"";
    _profile.localID = [_localIDField.text stringByTrimmingCharactersInSet:ws] ?: @"";
    _profile.username = [_usernameField.text stringByTrimmingCharactersInSet:ws];
    _profile.password = _passwordField.text.length ? _passwordField.text : nil;
    _profile.sharedSecret = _secretField.text.length ? _secretField.text : nil;
    _profile.certificatePassword = _certPasswordField.text.length ? _certPasswordField.text : nil;
}

- (NSString*)statusText {
    switch ([GLAwayVPN shared].state) {
        case GLAwayVPNStateNotSetUp: return @"Not Set Up";
        case GLAwayVPNStateOff: return @"Ready";
        case GLAwayVPNStateConnecting: return @"Connecting…";
        case GLAwayVPNStateConnected: return @"Connected";
        case GLAwayVPNStateDisconnecting: return @"Disconnecting…";
    }
}

- (void)rebuild {
    NSMutableArray* auth = [@[ @"auth" ] mutableCopy];
    switch (_profile.auth) {
        case GLVPNAuthUsername: [auth addObjectsFromArray:@[ @"username", @"password" ]]; break;
        case GLVPNAuthCertificate: [auth addObjectsFromArray:@[ @"certificate", @"certPassword" ]]; break;
        case GLVPNAuthSharedSecret: [auth addObject:@"secret"]; break;
    }
    NSMutableArray* actions = [@[ @"save" ] mutableCopy];
    if ([GLAwayVPN shared].state != GLAwayVPNStateNotSetUp) {
        [actions addObject:@"remove"];
    }
    _sections = @[
        @{ @"title": @"Away VPN", @"rows": @[ @"status", @"import" ],
           @"footer": @"When the host isn't on the network you're on, GameLink connects this IKEv2 VPN to your home network first, and disconnects it when the stream ends. At home it connects over Wi-Fi or Ethernet only, never cellular." },
        @{ @"title": @"Server", @"rows": @[ @"server", @"remoteID", @"localID" ] },
        @{ @"title": @"Authentication", @"rows": auth },
        @{ @"title": @"Proposal", @"rows": @[ @"encryption", @"integrity", @"dhGroup" ],
           @"footer": @"Must match the router's IKEv2 proposal. Importing a profile fills these in." },
        @{ @"title": @"Over a VPN", @"rows": @[ @"bitrate" ],
           @"footer": @"The most the stream uses over any VPN. The Bitrate setting still applies when it's lower." },
        @{ @"rows": actions },
    ];
    [_tableView reloadData];
}

#pragma mark Table

- (NSInteger)numberOfSectionsInTableView:(UITableView*)tableView {
    return _sections.count;
}

- (NSInteger)tableView:(UITableView*)tableView numberOfRowsInSection:(NSInteger)section {
    return [_sections[section][@"rows"] count];
}

- (NSString*)tableView:(UITableView*)tableView titleForHeaderInSection:(NSInteger)section {
    return _sections[section][@"title"];
}

- (NSString*)tableView:(UITableView*)tableView titleForFooterInSection:(NSInteger)section {
    return _sections[section][@"footer"];
}

- (void)tableView:(UITableView*)tableView willDisplayHeaderView:(UIView*)view forSection:(NSInteger)section {
    GLStyleHeaderFooter(view, YES);
}

- (void)tableView:(UITableView*)tableView willDisplayFooterView:(UIView*)view forSection:(NSInteger)section {
    GLStyleHeaderFooter(view, NO);
}

- (UITableViewCell*)tableView:(UITableView*)tableView cellForRowAtIndexPath:(NSIndexPath*)indexPath {
    NSString* row = _sections[indexPath.section][@"rows"][indexPath.row];
    UITableViewCell* cell = _cells[row];
    if (cell == nil) {
        cell = [self makeCell:row];
        _cells[row] = cell;
    }
    GLStyleCell(cell);
    return cell;
}

- (UITableViewCell*)plainCell:(NSString*)title {
    UITableViewCell* cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.textLabel.text = title;
    cell.textLabel.font = GLFontBody();
    cell.textLabel.adjustsFontForContentSizeCategory = YES;
    cell.textLabel.textColor = GLColorText();
    cell.detailTextLabel.font = GLFontBody();
    cell.detailTextLabel.textColor = GLColorSecondaryText();
    return cell;
}

- (UITableViewCell*)fieldCell:(NSString*)title field:(UITextField*)field {
    UITableViewCell* cell = [self plainCell:nil];
    UILabel* label = [[UILabel alloc] init];
    label.text = title;
    label.font = GLFontBody();
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = GLColorText();
    [label setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [label setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [field setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    field.translatesAutoresizingMaskIntoConstraints = NO;
    [cell.contentView addSubview:label];
    [cell.contentView addSubview:field];
    UILayoutGuide* margins = cell.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
        [label.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
        [field.leadingAnchor constraintEqualToAnchor:label.trailingAnchor constant:16],
        [field.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
        [field.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor],
        [field.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor],
        [cell.contentView.heightAnchor constraintGreaterThanOrEqualToConstant:44],
    ]];
    return cell;
}

// A row whose value is a pop-up menu.
- (UITableViewCell*)menuCell:(NSString*)title choices:(NSArray<NSString*>*)choices selected:(NSInteger)selected onPick:(void (^)(NSInteger))onPick {
    UITableViewCell* cell = [self plainCell:nil];
    NSMutableArray* actions = [NSMutableArray array];
    for (NSUInteger i = 0; i < choices.count; i++) {
        UIAction* action = [UIAction actionWithTitle:choices[i] image:nil identifier:nil handler:^(UIAction* a) {
            onPick((NSInteger)i);
        }];
        action.state = (NSInteger)i == selected ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:action];
    }
    GLStyleValueRow(cell, title, GLStyleMenuButton(title, actions));
    return cell;
}

- (UITableViewCell*)buttonCell:(NSString*)title destructive:(BOOL)destructive {
    UITableViewCell* cell = [self plainCell:title];
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.textLabel.textColor = destructive ? GLColorDestructive() : self.view.tintColor;
    return cell;
}

- (UITableViewCell*)makeCell:(NSString*)row {
    __weak typeof(self) weakSelf = self;
    if ([row isEqualToString:@"status"]) {
        UITableViewCell* cell = [self plainCell:@"Status"];
        cell.detailTextLabel.text = [self statusText];
        return cell;
    }
    if ([row isEqualToString:@"import"]) return [self buttonCell:@"Import Configuration Profile…" destructive:NO];
    if ([row isEqualToString:@"server"]) return [self fieldCell:@"Server" field:_serverField];
    if ([row isEqualToString:@"remoteID"]) return [self fieldCell:@"Remote ID" field:_remoteIDField];
    if ([row isEqualToString:@"localID"]) return [self fieldCell:@"Local ID" field:_localIDField];
    if ([row isEqualToString:@"username"]) return [self fieldCell:@"User Name" field:_usernameField];
    if ([row isEqualToString:@"password"]) return [self fieldCell:@"Password" field:_passwordField];
    if ([row isEqualToString:@"secret"]) return [self fieldCell:@"Shared Secret" field:_secretField];
    if ([row isEqualToString:@"certPassword"]) return [self fieldCell:@"Certificate Password" field:_certPasswordField];
    if ([row isEqualToString:@"certificate"]) {
        UITableViewCell* cell = [self buttonCell:@"Certificate" destructive:NO];
        cell.textLabel.textColor = GLColorText();
        cell.detailTextLabel.text = _profile.certificate ? @"Chosen" : (_hasSavedCertificate ? @"Saved" : @"Choose .p12…");
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if ([row isEqualToString:@"auth"]) {
        return [self menuCell:@"Authentication" choices:@[ @"User Name", @"Certificate", @"Shared Secret" ]
                     selected:_profile.auth onPick:^(NSInteger i) {
            [weakSelf readFields];
            [weakSelf profile].auth = (GLVPNAuth)i;
            [weakSelf rebuild];
        }];
    }
    if ([row isEqualToString:@"encryption"]) {
        NSArray* choices = [GLVPNProfile encryptionChoices];
        return [self menuCell:@"Encryption" choices:choices selected:[choices indexOfObject:_profile.encryption]
                       onPick:^(NSInteger i) { [weakSelf profile].encryption = choices[i]; }];
    }
    if ([row isEqualToString:@"integrity"]) {
        NSArray* choices = [GLVPNProfile integrityChoices];
        return [self menuCell:@"Integrity" choices:choices selected:[choices indexOfObject:_profile.integrity]
                       onPick:^(NSInteger i) { [weakSelf profile].integrity = choices[i]; }];
    }
    if ([row isEqualToString:@"dhGroup"]) {
        NSArray<NSNumber*>* groups = [GLVPNProfile dhGroupChoices];
        NSMutableArray* titles = [NSMutableArray array];
        for (NSNumber* g in groups) [titles addObject:[NSString stringWithFormat:@"Group %@", g]];
        return [self menuCell:@"Diffie-Hellman" choices:titles selected:[groups indexOfObject:@(_profile.dhGroup)]
                       onPick:^(NSInteger i) { [weakSelf profile].dhGroup = groups[i].integerValue; }];
    }
    if ([row isEqualToString:@"bitrate"]) {
        NSInteger current = [[NSUserDefaults standardUserDefaults] integerForKey:kGLAwayBitrate] ?: kGLAwayBitrateDefault;
        NSMutableArray* titles = [NSMutableArray array];
        NSInteger selected = -1;
        for (int i = 0; i < (int)(sizeof(awayBitrates) / sizeof(*awayBitrates)); i++) {
            [titles addObject:[NSString stringWithFormat:@"%d Mbps", awayBitrates[i] / 1000]];
            if (awayBitrates[i] == current) selected = i;
        }
        return [self menuCell:@"Bitrate" choices:titles selected:selected onPick:^(NSInteger i) {
            [[NSUserDefaults standardUserDefaults] setInteger:awayBitrates[i] forKey:kGLAwayBitrate];
        }];
    }
    if ([row isEqualToString:@"save"]) return [self buttonCell:@"Save VPN" destructive:NO];
    if ([row isEqualToString:@"remove"]) return [self buttonCell:@"Remove VPN" destructive:YES];
    return [self plainCell:row];
}

- (GLVPNProfile*)profile {
    return _profile;
}

- (BOOL)tableView:(UITableView*)tableView shouldHighlightRowAtIndexPath:(NSIndexPath*)indexPath {
    NSString* row = _sections[indexPath.section][@"rows"][indexPath.row];
    return [@[ @"import", @"certificate", @"save", @"remove" ] containsObject:row];
}

- (void)tableView:(UITableView*)tableView didSelectRowAtIndexPath:(NSIndexPath*)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString* row = _sections[indexPath.section][@"rows"][indexPath.row];
    if ([row isEqualToString:@"import"]) {
        [self pickFile:YES];
    } else if ([row isEqualToString:@"certificate"]) {
        [self pickFile:NO];
    } else if ([row isEqualToString:@"save"]) {
        [self save];
    } else if ([row isEqualToString:@"remove"]) {
        [self confirmRemove];
    }
}

- (BOOL)textFieldShouldReturn:(UITextField*)textField {
    [textField resignFirstResponder];
    return YES;
}

#pragma mark Files

- (void)pickFile:(BOOL)profile {
    [self.view endEditing:YES];
    [self readFields];
    _pickingProfile = profile;
    NSMutableArray* types = [NSMutableArray array];
    UTType* type = profile ? [UTType typeWithFilenameExtension:@"mobileconfig"] : [UTType typeWithFilenameExtension:@"p12"];
    if (type != nil) [types addObject:type];
    if (!profile && [UTType typeWithIdentifier:@"com.rsa.pkcs-12"] != nil) [types addObject:[UTType typeWithIdentifier:@"com.rsa.pkcs-12"]];
    [types addObject:UTTypeData]; // the extension may not map to a type everywhere
    UIDocumentPickerViewController* picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController*)controller didPickDocumentsAtURLs:(NSArray<NSURL*>*)urls {
    NSData* data = urls.firstObject ? [NSData dataWithContentsOfURL:urls.firstObject] : nil;
    if (data == nil) {
        return;
    }
    if (!_pickingProfile) {
        _profile.certificate = data;
        [_cells removeObjectForKey:@"certificate"];
        [self rebuild];
        return;
    }
    NSString* error = nil;
    GLVPNProfile* imported = [GLVPNProfile profileFromMobileConfig:data error:&error];
    if (imported == nil) {
        [self alert:@"Can't Import" message:error];
        return;
    }
    _profile = imported;
    [self fillFields];
    [_cells removeAllObjects];
    [self rebuild];
    NSString* missing = nil;
    if (imported.auth == GLVPNAuthUsername && imported.password.length == 0) missing = @"Enter the password, then Save VPN.";
    else if (imported.auth == GLVPNAuthCertificate && imported.certificate == nil) missing = @"The profile has no certificate: choose the .p12, then Save VPN.";
    else if (imported.auth == GLVPNAuthCertificate && imported.certificatePassword.length == 0) missing = @"Enter the certificate password if it has one, then Save VPN.";
    else if (imported.auth == GLVPNAuthSharedSecret && imported.sharedSecret.length == 0) missing = @"Enter the shared secret, then Save VPN.";
    [self alert:@"Profile Imported" message:missing ?: @"Check the settings, then Save VPN."];
}

#pragma mark Save and remove

- (void)save {
    if (_saving) return;
    [self.view endEditing:YES];
    [self readFields];
    if (_profile.server.length == 0) {
        [self alert:@"Can't Save" message:@"Enter the VPN server."];
        return;
    }
    _saving = YES;
    [[GLAwayVPN shared] save:_profile completion:^(NSString* error) {
        self->_saving = NO;
        if (error != nil) {
            [self alert:@"Can't Save" message:error];
            return;
        }
        // Saved: secrets now live in the system; don't keep copies here.
        self->_hasSavedCertificate = [GLAwayVPN shared].hasCertificate;
        self->_profile.password = nil;
        self->_profile.sharedSecret = nil;
        self->_profile.certificate = nil;
        self->_profile.certificatePassword = nil;
        [self fillFields];
        [self->_cells removeAllObjects];
        [self rebuild];
    }];
}

- (void)confirmRemove {
    UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"Remove the Away VPN?"
                                                                   message:@"GameLink will only reach the host on your home network."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Remove" style:UIAlertActionStyleDestructive handler:^(UIAlertAction* a) {
        [[GLAwayVPN shared] removeWithCompletion:^{
            self->_profile = [GLVPNProfile defaultProfile];
            self->_hasSavedCertificate = NO;
            [self fillFields];
            [self->_cells removeAllObjects];
            [self rebuild];
        }];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)alert:(NSString*)title message:(NSString*)message {
    UIAlertController* alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

#else

@implementation GLAwayVPNViewController
@end

#endif
