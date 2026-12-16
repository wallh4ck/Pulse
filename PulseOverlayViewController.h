#import <UIKit/UIKit.h>
#import "PulseMetrics.h"

@interface PulseOverlayViewController : UIViewController

@property (nonatomic, strong, readonly) UIView *panelView;

- (void)setOverlayActive:(BOOL)active;
- (void)applySettings;
- (void)refreshEnabledState;
- (void)refreshLayout;

@end
