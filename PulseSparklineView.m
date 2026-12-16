#import "PulseSparklineView.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <float.h>

#define kPulseSparklineMaxSamples 128

@interface PulseSparklineView () {
    double _values[kPulseSparklineMaxSamples];
    NSUInteger _count;
}
- (void)rebuildPath;
@end

@implementation PulseSparklineView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
        self.opaque = NO;
        self.contentMode = UIViewContentModeRedraw;
        _lineLayer = [CAShapeLayer layer];
        _lineLayer.fillColor = nil;
        _lineLayer.lineWidth = 1.2;
        _lineLayer.lineJoin = kCALineJoinRound;
        _lineLayer.lineCap = kCALineCapRound;
        _lineLayer.contentsScale = [UIScreen mainScreen].scale;
        [self.layer addSublayer:_lineLayer];
        _count = 0;
        _lineColor = [UIColor colorWithRed:0.25 green:0.85 blue:1.0 alpha:1.0];
        _lineLayer.strokeColor = _lineColor.CGColor;
    }
    return self;
}

- (void)setLineColor:(UIColor *)lineColor {
    _lineColor = lineColor;
    _lineLayer.strokeColor = lineColor.CGColor;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self rebuildPath];
}

- (void)rebuildPath {
    if (_count == 0) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _lineLayer.path = nil;
        [CATransaction commit];
        return;
    }

    double minValue = DBL_MAX;
    double maxValue = -DBL_MAX;
    NSUInteger finiteCount = 0;
    for (NSUInteger i = 0; i < _count; i++) {
        double v = _values[i];
        if (isfinite(v)) {
            if (v < minValue) minValue = v;
            if (v > maxValue) maxValue = v;
            finiteCount++;
        }
    }
    if (finiteCount == 0) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _lineLayer.path = nil;
        [CATransaction commit];
        return;
    }

    if (fabs(maxValue - minValue) < 1e-9) {
        double padding = fmax(fabs(maxValue) * 0.12, 1.0);
        minValue -= padding;
        maxValue += padding;
    } else {
        double padding = (maxValue - minValue) * 0.12;
        minValue -= padding;
        maxValue += padding;
    }

    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat height = CGRectGetHeight(self.bounds);
    if (width <= 0.0 || height <= 0.0) {
        return;
    }

    CGFloat insetX = 1.0;
    CGFloat insetY = 1.5;
    CGFloat plotWidth = width - insetX * 2.0;
    CGFloat plotHeight = height - insetY * 2.0;
    if (plotWidth <= 0.0 || plotHeight <= 0.0) {
        return;
    }

    double range = maxValue - minValue;
    if (range <= 0.0) {
        range = 1.0;
    }

    UIBezierPath *path = [UIBezierPath bezierPath];
    BOOL hasCurrentPoint = NO;
    for (NSUInteger i = 0; i < _count; i++) {
        double v = _values[i];
        if (!isfinite(v)) {
            hasCurrentPoint = NO;
            continue;
        }
        CGFloat x = (CGFloat)i / (CGFloat)(_count > 1 ? (_count - 1) : 1);
        CGFloat yRatio = (CGFloat)(1.0 - ((v - minValue) / range));
        if (yRatio < 0.0) yRatio = 0.0;
        if (yRatio > 1.0) yRatio = 1.0;
        CGPoint point = CGPointMake(insetX + x * plotWidth, insetY + yRatio * plotHeight);
        if (!hasCurrentPoint) {
            [path moveToPoint:point];
            hasCurrentPoint = YES;
        } else {
            [path addLineToPoint:point];
        }
    }

    if (finiteCount == 1) {
        [path addLineToPoint:CGPointMake(insetX + plotWidth, insetY + plotHeight * 0.5)];
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _lineLayer.path = path.CGPath;
    [CATransaction commit];
}

- (void)updateWithValues:(const double *)values count:(NSUInteger)count {
    NSUInteger copyCount = MIN(count, kPulseSparklineMaxSamples);
    if (copyCount > 0 && values) {
        memcpy(_values, values, sizeof(double) * copyCount);
    }
    _count = copyCount;
    [self rebuildPath];
}

@end
