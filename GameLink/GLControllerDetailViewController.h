//
//  GLControllerDetailViewController.h
//  GameLink
//
//  One physical controller: its name, its place in the player order, Identify
//  (rumble and blink), "This Is..." when two controllers of the same model may
//  be mixed up, its buttons and host type (GLControllerRemapViewController),
//  and Forget.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface GLControllerDetailViewController : UITableViewController

- (instancetype)initWithRecordIdentifier:(NSString*)identifier;

@end

NS_ASSUME_NONNULL_END
