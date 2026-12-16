#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface PulseOverlayViewController : UIViewController
@property (nonatomic, assign, getter=isActive) BOOL active;
- (void)applyPreferences:(NSDictionary<NSString *, id> *)preferences;
@end

NS_ASSUME_NONNULL_END
