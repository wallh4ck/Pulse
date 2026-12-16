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
    PulseMetricNetDown = 8,   // bytes/s
    PulseMetricNetUp = 9,     // bytes/s
    PulseMetricPing = 10,     // ms
    PulseMetricCount = 11
};

typedef NS_ENUM(NSInteger, PulseNetworkStatus) {
    PulseNetworkStatusOffline = 0,
    PulseNetworkStatusWiFi = 1,
    PulseNetworkStatusCellular = 2
};

@class PulseMetrics;

@protocol PulseMetricsDelegate <NSObject>
/// Called on `PulseMetrics.workQueue` (a serial QOS_CLASS_UTILITY queue), NEVER on the main thread.
- (void)pulseMetrics:(PulseMetrics *)metrics
     didUpdateValues:(const double *)values
               valid:(const BOOL *)valid
       networkStatus:(PulseNetworkStatus)status;
@end

@interface PulseMetrics : NSObject

@property (nonatomic, weak) id<PulseMetricsDelegate> delegate;
/// Serial background queue that owns all sampling state and receives delegate callbacks.
@property (nonatomic, strong, readonly) dispatch_queue_t workQueue;
@property (nonatomic, readonly, getter=isRunning) BOOL running;
@property (nonatomic, readonly) NSUInteger temperatureSensorCount;

/// `active` has PulseMetricCount entries. Metrics that are not active are not sampled at all.
- (void)setActiveMetrics:(const BOOL *)active;

/// start / stop must be called on the main thread (they manage CADisplayLink / UIDevice state).
- (void)start;
- (void)stop;

@end
