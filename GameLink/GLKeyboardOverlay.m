//
//  GLKeyboardOverlay.m
//  GameLink
//

#import "GLKeyboardOverlay.h"
#import "GLStyle.h"
#import "KeyboardSupport.h"

#include <Limelight.h>

// Windows virtual-key codes for the keys that type no character.
static const u_short kVKBackspace = 0x08;
static const u_short kVKTab = 0x09;
static const u_short kVKReturn = 0x0D;
static const u_short kVKEscape = 0x1B;
static const u_short kVKLeft = 0x25;
static const u_short kVKRight = 0x27;

typedef NS_ENUM(NSInteger, GLKeyKind) {
    GLKeyKindCharacter,
    GLKeyKindSpecial,  // a virtual key (Backspace, Return, ...)
    GLKeyKindShift,
    GLKeyKindDone,
    GLKeyKindSystem,   // switch to tvOS's own keyboard (dictation, typing from an iPhone)
};

#pragma mark - Key

@interface GLKeyButton : UIButton
@property (nonatomic) GLKeyKind kind;
@property (nonatomic) unichar character;   // lower case for letters
@property (nonatomic) u_short virtualKey;
@property (nonatomic) BOOL latched;        // Shift on
@end

@implementation GLKeyButton

- (instancetype)init {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        self.layer.cornerRadius = 10;
        self.titleLabel.font = [UIFont systemFontOfSize:28 weight:UIFontWeightMedium];
        [self updateLook:NO];
    }
    return self;
}

- (void)setLatched:(BOOL)latched {
    _latched = latched;
    [self updateLook:self.focused];
}

- (void)updateLook:(BOOL)focused {
    UIColor* fill = focused ? GLColorLit() : (_latched ? [UIColor colorWithWhite:1 alpha:0.35] : GLColorFill());
    self.backgroundColor = fill;
    [self setTitleColor:(focused ? GLColorLitText() : GLColorText()) forState:UIControlStateNormal];
    self.tintColor = focused ? GLColorLitText() : GLColorText();
    self.transform = focused ? CGAffineTransformMakeScale(1.12, 1.12) : CGAffineTransformIdentity;
    self.layer.zPosition = focused ? 1 : 0;
}

- (void)didUpdateFocusInContext:(UIFocusUpdateContext*)context withAnimationCoordinator:(UIFocusAnimationCoordinator*)coordinator {
    BOOL focused = context.nextFocusedView == self;
    [coordinator addCoordinatedAnimations:^{
        [self updateLook:focused];
    } completion:nil];
}

@end

#pragma mark - Overlay

@implementation GLKeyboardOverlay {
    __weak UIView* _hostView;
    UIView* _panel;
    NSMutableArray<GLKeyButton*>* _letterKeys;
    GLKeyButton* _shiftKey;
    GLKeyButton* _firstKey;
    BOOL _shift;
    BOOL _shown;
}

- (instancetype)initWithHostView:(UIView*)hostView {
    self = [super init];
    if (self) {
        _hostView = hostView;
        _letterKeys = [NSMutableArray array];
    }
    return self;
}

- (BOOL)isShown {
    return _shown;
}

- (GLKeyButton*)keyWithTitle:(NSString*)title kind:(GLKeyKind)kind width:(CGFloat)width {
    GLKeyButton* key = [[GLKeyButton alloc] init];
    key.kind = kind;
    [key setTitle:title forState:UIControlStateNormal];
    key.translatesAutoresizingMaskIntoConstraints = NO;
    [key.widthAnchor constraintEqualToConstant:width].active = YES;
    [key.heightAnchor constraintEqualToConstant:60].active = YES;
    [key addTarget:self action:@selector(keyPressed:) forControlEvents:UIControlEventPrimaryActionTriggered];
    return key;
}

// tvOS's own keyboard (dictation, typing from an iPhone): a keyboard symbol.
- (GLKeyButton*)systemKeyboardKey {
    GLKeyButton* key = [self keyWithTitle:@"" kind:GLKeyKindSystem width:100];
    UIImageSymbolConfiguration* config = [UIImageSymbolConfiguration configurationWithPointSize:30 weight:UIImageSymbolWeightMedium];
    [key setImage:[UIImage systemImageNamed:@"keyboard" withConfiguration:config] forState:UIControlStateNormal];
    key.accessibilityLabel = @"System Keyboard";
    return key;
}

- (GLKeyButton*)characterKey:(unichar)character {
    GLKeyButton* key = [self keyWithTitle:[NSString stringWithCharacters:&character length:1] kind:GLKeyKindCharacter width:68];
    key.character = character;
    if (character >= 'a' && character <= 'z') {
        [_letterKeys addObject:key];
    }
    return key;
}

- (GLKeyButton*)specialKey:(NSString*)title virtualKey:(u_short)virtualKey width:(CGFloat)width {
    GLKeyButton* key = [self keyWithTitle:title kind:GLKeyKindSpecial width:width];
    key.virtualKey = virtualKey;
    return key;
}

- (UIStackView*)rowOf:(NSArray<UIView*>*)keys {
    UIStackView* row = [[UIStackView alloc] initWithArrangedSubviews:keys];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.spacing = 10;
    row.alignment = UIStackViewAlignmentCenter;
    return row;
}

- (NSArray<UIView*>*)charactersOf:(NSString*)characters {
    NSMutableArray* keys = [NSMutableArray array];
    for (NSUInteger i = 0; i < characters.length; i++) {
        [keys addObject:[self characterKey:[characters characterAtIndex:i]]];
    }
    return keys;
}

- (void)buildIfNeeded {
    if (_panel != nil) {
        return;
    }
    UIStackView* rows = [[UIStackView alloc] init];
    rows.axis = UILayoutConstraintAxisVertical;
    rows.spacing = 10;
    rows.alignment = UIStackViewAlignmentCenter;
    rows.translatesAutoresizingMaskIntoConstraints = NO;

    NSMutableArray* row1 = [[self charactersOf:@"1234567890"] mutableCopy];
    [row1 addObject:[self specialKey:@"⌫" virtualKey:kVKBackspace width:120]];
    NSMutableArray* row2 = [[self charactersOf:@"qwertyuiop"] mutableCopy];
    [row2 addObject:[self characterKey:'-']];
    NSMutableArray* row3 = [[self charactersOf:@"asdfghjkl"] mutableCopy];
    [row3 addObject:[self specialKey:@"Return" virtualKey:kVKReturn width:120]];
    _shiftKey = [self keyWithTitle:@"⇧" kind:GLKeyKindShift width:120];
    NSMutableArray* row4 = [NSMutableArray arrayWithObject:_shiftKey];
    [row4 addObjectsFromArray:[self charactersOf:@"zxcvbnm,."]];
    NSArray* row5 = @[ [self specialKey:@"Esc" virtualKey:kVKEscape width:104],
                       [self specialKey:@"Tab" virtualKey:kVKTab width:104],
                       [self systemKeyboardKey],
                       [self specialKey:@"Space" virtualKey:' ' width:340],
                       [self specialKey:@"←" virtualKey:kVKLeft width:88],
                       [self specialKey:@"→" virtualKey:kVKRight width:88],
                       [self keyWithTitle:@"Done" kind:GLKeyKindDone width:128] ];
    for (NSArray* keys in @[row1, row2, row3, row4, row5]) {
        [rows addArrangedSubview:[self rowOf:keys]];
    }
    _firstKey = _letterKeys.firstObject;

    UIVisualEffectView* panel = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
    panel.layer.cornerRadius = 24;
    panel.clipsToBounds = YES;  // round corners; keys keep a margin for their focus growth
    panel.translatesAutoresizingMaskIntoConstraints = NO;
    [panel.contentView addSubview:rows];
    [NSLayoutConstraint activateConstraints:@[
        [rows.topAnchor constraintEqualToAnchor:panel.contentView.topAnchor constant:22],
        [rows.bottomAnchor constraintEqualToAnchor:panel.contentView.bottomAnchor constant:-22],
        [rows.leadingAnchor constraintEqualToAnchor:panel.contentView.leadingAnchor constant:26],
        [rows.trailingAnchor constraintEqualToAnchor:panel.contentView.trailingAnchor constant:-26],
    ]];
    _panel = panel;
}

- (void)show {
    UIView* host = _hostView;
    if (host == nil || _shown) {
        return;
    }
    [self buildIfNeeded];
    _shown = YES;
    [self setShift:NO];
    [host addSubview:_panel];
    [NSLayoutConstraint activateConstraints:@[
        [_panel.centerXAnchor constraintEqualToAnchor:host.centerXAnchor],
        [_panel.bottomAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.bottomAnchor constant:-20],
    ]];
    _panel.alpha = 0;
    [UIView animateWithDuration:0.2 animations:^{ self->_panel.alpha = 1; }];
}

- (void)hide {
    if (!_shown) {
        return;
    }
    _shown = NO;
    UIView* panel = _panel;
    [UIView animateWithDuration:0.2 animations:^{ panel.alpha = 0; } completion:^(BOOL finished) {
        if (!self->_shown) {
            [panel removeFromSuperview];
        }
    }];
}

- (UIView*)preferredFocusView {
    return _shown ? _firstKey : nil;
}

- (void)setShift:(BOOL)shift {
    _shift = shift;
    _shiftKey.latched = shift;
    for (GLKeyButton* key in _letterKeys) {
        unichar c = shift ? (unichar)toupper(key.character) : key.character;
        [key setTitle:[NSString stringWithCharacters:&c length:1] forState:UIControlStateNormal];
    }
}

- (void)sendVirtualKey:(u_short)virtualKey {
    struct KeyEvent event = { .keycode = virtualKey, .modifierKeycode = 0, .modifier = 0 };
    [KeyboardSupport sendKeyTap:event];
}

- (void)keyPressed:(GLKeyButton*)key {
    switch (key.kind) {
        case GLKeyKindCharacter: {
            unichar c = key.character;
            if (_shift && c >= 'a' && c <= 'z') {
                c = (unichar)toupper(c);
            }
            [KeyboardSupport sendCharacterTap:c];
            if (_shift) {
                // One letter per Shift, like the system keyboards
                [self setShift:NO];
            }
            break;
        }
        case GLKeyKindSpecial:
            if (key.virtualKey == ' ') {
                [KeyboardSupport sendCharacterTap:' '];
            } else {
                [self sendVirtualKey:key.virtualKey];
            }
            break;
        case GLKeyKindShift:
            [self setShift:!_shift];
            break;
        case GLKeyKindDone:
            [self hide];
            if (self.onHide != nil) {
                self.onHide();
            }
            break;
        case GLKeyKindSystem:
            [self hide];
            if (self.onSystemKeyboard != nil) {
                self.onSystemKeyboard();
            }
            break;
    }
}

- (void)controllerButtonsPressed:(int)buttons {
    if (buttons & X_FLAG) {
        [self sendVirtualKey:kVKBackspace];
    }
    if (buttons & Y_FLAG) {
        [KeyboardSupport sendCharacterTap:' '];
    }
    if (buttons & PLAY_FLAG) {
        [self sendVirtualKey:kVKReturn];
    }
}

@end
