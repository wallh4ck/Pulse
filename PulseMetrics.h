#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, PulseMetric) {
    PulseMetricFPS = 0,
    PulseMetricFrametime,
    PulseMetric1PercentLow,
    PulseMetric01PercentLow,
    PulseMetricCPU,
    PulseMetricRAM,
    PulseMetricNetwork,
    PulseMetricBattery,
    PulseMetricCPUTemp,
    PulseMetricCount
};

FOUNDATION_EXPORT NSString *const _Nonnull PulseMetricShortLabels[PulseMetricCount];

@interface PulseMetricUpdate : NSObject
@property (nonatomic, copy) NSDictionary<NSNumber *, NSString *> *values;
@property (nonatomic, copy) NSDictionary<NSNumber *, id> *graphPaths;
@property (nonatomic, copy) NSString *cliText;
@property (nonatomic, assign) NSUInteger cliLineCount;
@end

typedef void (^PulseMetricsUpdateHandler)(PulseMetricUpdate *update);

@interface PulseMetrics : NSObject
@property (nonatomic, copy, nullable) PulseMetricsUpdateHandler updateHandler;
- (void)configureWithPreferences:(NSDictionary<NSString *, id> *)preferences;
- (void)updateBatteryLevel:(float)level;
- (void)start;
- (void)stop;
@end

NS_ASSUME_NONNULL_END
