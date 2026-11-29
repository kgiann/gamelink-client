//
//  GLStyle.h
//  GameLink
//
//  GameLink's look in one place: text roles (system text styles, so each
//  platform gets its own sizes), colours, metrics, and the controls every screen
//  shares. GameLink's focus look: white with black text, slightly raised.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

BOOL GLStyleIsTV(void);

// A system text style at a given weight (sizes follow the platform: tvOS's are
// made for the 10-foot view).
UIFont* GLStyleFont(UIFontTextStyle style, UIFontWeight weight);

// Text roles.
UIFont* GLFontHero(void);       // the state on the launch screen
UIFont* GLFontTitle(void);      // panel titles
UIFont* GLFontButton(void);     // capsule buttons
UIFont* GLFontRowTitle(void);   // rows of menus and lists
UIFont* GLFontRowDetail(void);  // the line under a row title, values
UIFont* GLFontBody(void);       // explanations under a title
UIFont* GLFontEyebrow(void);    // small upper-case labels ("GAMELINK", section names)

// Colours (GameLink is always dark).
UIColor* GLColorText(void);
UIColor* GLColorSecondaryText(void);
UIColor* GLColorTertiaryText(void);
UIColor* GLColorFill(void);            // a row or button at rest
UIColor* GLColorLit(void);             // a focused or selected row or button
UIColor* GLColorLitText(void);
UIColor* GLColorLitSecondaryText(void);
UIColor* GLColorDestructive(void);
UIColor* GLColorDestructiveLit(void);  // destructive text on GLColorLit
UIColor* GLColorWarning(void);
UIColor* GLColorBackground(void);      // behind everything (deep blue-black)

// Metrics.
CGFloat GLMetricGutter(void);          // padding inside panels
CGFloat GLMetricRowSpacing(void);
CGFloat GLMetricRowHeight(void);
CGFloat GLMetricRowRadius(void);
CGFloat GLMetricPanelRadius(void);
CGFloat GLMetricButtonHeight(void);
CGFloat GLMetricFocusScale(void);      // how much a focused control grows

// A capsule (title, optional SF Symbol) or a circle (SF Symbol only). On tvOS
// it draws its own focus look instead of the system's rounded rectangle.
@interface GLButton : UIButton
+ (instancetype)pillWithTitle:(NSString*)title symbol:(nullable NSString*)symbol;
+ (instancetype)circleWithSymbol:(NSString*)symbol label:(NSString*)accessibilityLabel;
- (void)setPillTitle:(NSString*)title;
@end

// A full-width row with a title and an optional detail line: the stream menu's
// rows and anything built like them.
@interface GLRowButton : UIButton
@property (nonatomic) BOOL destructive;
@property (nonatomic) BOOL selectedRow;  // controller/keyboard selection (iOS, Mac)
@property (nonatomic, copy, nullable) void (^onFocus)(GLRowButton* row);
- (void)setTitle:(NSString*)title detail:(nullable NSString*)detail;
- (void)setSymbol:(nullable NSString*)symbol;
@end

// The launch art behind GameLink's screens, darkened so text stays readable.
typedef NS_ENUM(NSInteger, GLBackdropStyle) {
    GLBackdropStyleDimmed,   // evenly darkened (text in the middle)
    GLBackdropStyleLeading,  // dark at the leading edge and bottom, art shows on the right
    GLBackdropStyleBlurred,  // blurred and dark (lists over it)
};

@interface GLBackdropView : UIView
- (instancetype)initWithStyle:(GLBackdropStyle)style;
@end

// GameLink's look for system tables (settings lists). Call from
// viewWillLayoutSubviews too: on iPad and Mac it keeps the rows to a readable width.
void GLStyleTableView(UITableView* tableView);
// Call when a row is configured (cellForRow or willDisplayCell)...
void GLStyleCell(UITableViewCell* cell);
// ...and from tableView:didUpdateFocusInContext:withAnimationCoordinator:, so the
// focused row's text is dark on GameLink's white focus.
void GLStyleTableFocusChange(UIFocusUpdateContext* context);
void GLStyleCellFocus(UITableViewCell* cell, BOOL focused);
// A section header or footer view in GameLink's look.
void GLStyleHeaderFooter(UIView* view, BOOL header);

#if !TARGET_OS_TV
// A pop-up menu button that shows the chosen action's title, for a settings row.
UIButton* GLStyleMenuButton(NSString* accessibilityLabel, NSArray<UIAction*>* actions);
// Lays out a settings row: `title` on the left, `value` on the right. The value
// stays on one line at its full width and resizes with what it shows (a new
// choice, a text size change); the title wraps instead.
void GLStyleValueRow(UITableViewCell* cell, NSString* title, UIView* value);
#endif

#if TARGET_OS_MACCATALYST
// Mac: the window showing `window` resizes only at `aspectRatio` (width,
// height; any scale) and is reshaped to it now, keeping its width and top
// edge. CGSizeZero lets it resize freely again. Through the window's AppKit
// object, which Mac Catalyst doesn't expose.
void GLSetWindowAspectRatio(UIWindow* _Nullable window, CGSize aspectRatio);
#endif

NS_ASSUME_NONNULL_END
