#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, PulseMetricIndex) {
    PulseMetricFPS = 0,
    PulseMetricTemp = 1,
    PulseMetricRAM = 2,
    PulseMetricCPU = 3,
    PulseMetricFrameTime = 4,
    PulseMetricFPS1Low = 5,
    PulseMetricFPS01Low = 6,
    PulseMetricBattery = 7,
    PulseMetricCount = 8
};

@class PulseMetrics;

@protocol PulseMetricsDelegate <NSObject>
- (void)pulseMetrics:(PulseMetrics *)metrics didUpdateValues:(const double *)values valid:(const BOOL *)valid;
@end

@interface PulseMetrics : NSObject

@property (nonatomic, weak) id<PulseMetricsDelegate> delegate;
@property (nonatomic, readonly, getter=isRunning) BOOL running;
@property (nonatomic, readonly) NSUInteger temperatureSensorCount;

- (void)start;
- (void)stop;
- (NSString *)diagnosticSummary;

@end
