#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface PulseSparklineView : UIView
- (void)setStrokeColor:(UIColor *)color;
- (void)setGraphPath:(nullable CGPathRef)path;
- (void)setContentsScale:(CGFloat)scale;
@end

NS_ASSUME_NONNULL_END
