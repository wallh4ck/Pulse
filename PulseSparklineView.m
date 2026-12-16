#import "PulseSparklineView.h"
#import <QuartzCore/QuartzCore.h>

@implementation PulseSparklineView {
    CAShapeLayer *_shapeLayer;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = UIColor.clearColor;
        self.opaque = NO;
        self.userInteractionEnabled = NO;
        _shapeLayer = [CAShapeLayer layer];
        _shapeLayer.fillColor = UIColor.clearColor.CGColor;
        _shapeLayer.lineWidth = 1.25;
        _shapeLayer.lineCap = kCALineCapRound;
        _shapeLayer.lineJoin = kCALineJoinRound;
        static NSDictionary *shapeActions;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            shapeActions = @{@"path": NSNull.null, @"strokeColor": NSNull.null};
        });
        _shapeLayer.actions = shapeActions;
        _shapeLayer.frame = self.bounds;
        [self.layer addSublayer:_shapeLayer];
    }
    return self;
}

- (void)setStrokeColor:(UIColor *)color {
    CGColorRef newColor = color.CGColor;
    if (_shapeLayer.strokeColor && CGColorEqualToColor(_shapeLayer.strokeColor, newColor)) {
        return;
    }
    _shapeLayer.strokeColor = newColor;
}

- (void)setGraphPath:(CGPathRef)path {
    if ((!path && !_shapeLayer.path) ||
        (path && _shapeLayer.path && CGPathEqualToPath(path, _shapeLayer.path))) {
        return;
    }
    _shapeLayer.path = path;
}

- (void)setContentsScale:(CGFloat)scale {
    _shapeLayer.frame = self.bounds;
    self.contentScaleFactor = scale;
    self.layer.contentsScale = scale;
    _shapeLayer.contentsScale = scale;
}

@end
