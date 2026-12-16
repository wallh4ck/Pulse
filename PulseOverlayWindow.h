#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface PulseOverlayWindow : UIWindow
@property (nonatomic, weak, nullable) UIView *interactionView;
@property (nonatomic, assign) BOOL interactionEnabled;
@end

NS_ASSUME_NONNULL_END
