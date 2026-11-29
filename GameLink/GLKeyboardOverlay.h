//
//  GLKeyboardOverlay.h
//  GameLink
//
//  Apple TV: a compact on-screen keyboard over the bottom of the stream,
//  instead of tvOS's full-screen keyboard, so what is typed shows on the host
//  while typing. Driven by the focus engine (Siri Remote swipes and click, a
//  controller's d-pad/stick and A). On a controller X is Backspace, Y Space
//  and Start Return; Back closes it. Every key goes to the host as a key press
//  (KeyboardSupport sendKeyTap:modifiers:).
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface GLKeyboardOverlay : NSObject

- (instancetype)initWithHostView:(UIView*)hostView;

@property (nonatomic, readonly) BOOL isShown;

// Called when the overlay goes away by itself (its Done key).
@property (nonatomic, copy, nullable) void (^onHide)(void);

// Its System Keyboard key: the overlay has hidden itself and the caller should
// show tvOS's own keyboard (full screen; dictation and typing from an iPhone).
@property (nonatomic, copy, nullable) void (^onSystemKeyboard)(void);

- (void)show;
- (void)hide;

// The key the focus engine should start on while shown.
- (nullable UIView*)preferredFocusView;

// Controller buttons pressed while the stream's input is captured
// (Limelight button flags): X Backspace, Y Space, Start Return.
- (void)controllerButtonsPressed:(int)buttons;

@end

NS_ASSUME_NONNULL_END
