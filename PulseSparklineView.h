#import <UIKit/UIKit.h>

@interface PulseSparklineView : UIView

@property (nonatomic, strong, readonly) CAShapeLayer *lineLayer;
@property (nonatomic, strong) UIColor *lineColor;

- (void)updateWithValues:(const double *)values count:(NSUInteger)count;

@end
