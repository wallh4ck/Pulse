#import "PulseMetrics.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>
#import <mach/host_info.h>
#import <mach/processor_info.h>
#import <mach/vm_statistics.h>
#import <mach/machine.h>
#import <sys/sysctl.h>
#import <dlfcn.h>
#import <math.h>
#import <IOKit/ps/IOPowerSources.h>
#import <IOKit/ps/IOPSKeys.h>

#define kPulseFrameRingCapacity 4096
#define kPulseFrameWindowSeconds 30.0
#define kPulseTickInterval 0.25
#define kPulseSensorDivider 2

typedef struct __IOHIDEventSystemClient *PulseIOHIDEventSystemClientRef;
typedef struct __IOHIDServiceClient *PulseIOHIDServiceClientRef;
typedef struct __IOHIDEvent *PulseIOHIDEventRef;

typedef PulseIOHIDEventSystemClientRef (*PulseHIDCreateFn)(CFAllocatorRef allocator);
typedef void (*PulseHIDSetMatchingFn)(PulseIOHIDEventSystemClientRef client, CFDictionaryRef matching);
typedef CFArrayRef (*PulseHIDCopyServicesFn)(PulseIOHIDEventSystemClientRef client);
typedef PulseIOHIDEventRef (*PulseHIDCopyEventFn)(PulseIOHIDServiceClientRef service, int64_t type, int32_t matchFlags, int64_t timestamp);
typedef double (*PulseHIDGetFloatFn)(PulseIOHIDEventRef event, int32_t field);

static int PulseCompareFrameDesc(const void *a, const void *b) {
    double da = *(const double *)a;
    double db = *(const double *)b;
    if (da < db) return 1;
    if (da > db) return -1;
    return 0;
}

@interface PulseMetrics () {
    CADisplayLink *_displayLink;
    NSTimer *_timer;

    BOOL _running;
    NSUInteger _tickCounter;

    CFTimeInterval _lastDisplayTimestamp;
    double _accumFrameMs;
    NSUInteger _accumFrameCount;
    BOOL _hasFrameSample;
    double _currentFPS;
    double _currentFrameTimeMs;
    double _fps1Low;
    double _fps01Low;
    BOOL _fps1LowValid;
    BOOL _fps01LowValid;

    double _frameRingMs[kPulseFrameRingCapacity];
    CFTimeInterval _frameRingTs[kPulseFrameRingCapacity];
    NSUInteger _frameRingWrite;

    uint32_t _prevCPU[CPU_STATE_MAX * 32];
    natural_t _prevCPUCount;
    BOOL _hasPrevCPU;
    double _cpuPercent;
    BOOL _cpuValid;

    double _ramPercent;
    BOOL _ramValid;

    double _tempCelsius;
    BOOL _tempValid;
    BOOL _tempHasValid;
    double _lastValidTemp;

    double _batteryPercent;
    BOOL _batteryValid;

    BOOL _hidFunctionsLoaded;
    PulseHIDCreateFn _hidCreate;
    PulseHIDSetMatchingFn _hidSetMatching;
    PulseHIDCopyServicesFn _hidCopyServices;
    PulseHIDCopyEventFn _hidCopyEvent;
    PulseHIDGetFloatFn _hidGetFloat;
    PulseIOHIDEventSystemClientRef _hidClient;
    CFArrayRef _tempServices;
    CFTimeInterval _tempServicesTimestamp;
    BOOL _tempAttempted;
    CFTimeInterval _tempLastAttempt;
    NSInteger _tempRetryCount;
    NSUInteger _lastTempServiceCount;
    BOOL _loggedFirstSummary;
    NSUInteger _temperatureSensorCount;
}
@end

@implementation PulseMetrics

- (instancetype)init {
    self = [super init];
    if (self) {
        _running = NO;
        _prevCPUCount = 0;
        _hasPrevCPU = NO;
        _hidClient = NULL;
        _tempServices = NULL;
        _tempServicesTimestamp = 0;
        _tempAttempted = NO;
        [self _loadHIDFunctions];
    }
    return self;
}

- (void)dealloc {
    [self stop];
    if (_tempServices) {
        CFRelease(_tempServices);
        _tempServices = NULL;
    }
    if (_hidClient) {
        CFRelease((CFTypeRef)_hidClient);
        _hidClient = NULL;
    }
}

- (BOOL)isRunning {
    return _running;
}

- (NSUInteger)temperatureSensorCount {
    return _temperatureSensorCount;
}

- (void)_loadHIDFunctions {
    if (_hidFunctionsLoaded) {
        return;
    }
    _hidFunctionsLoaded = YES;

    void *handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY | RTLD_LOCAL);
    void *symbol = dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientCreate");
    if (!symbol && handle) symbol = dlsym(handle, "IOHIDEventSystemClientCreate");
    _hidCreate = (PulseHIDCreateFn)symbol;

    symbol = dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientSetMatching");
    if (!symbol && handle) symbol = dlsym(handle, "IOHIDEventSystemClientSetMatching");
    _hidSetMatching = (PulseHIDSetMatchingFn)symbol;

    symbol = dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientCopyServices");
    if (!symbol && handle) symbol = dlsym(handle, "IOHIDEventSystemClientCopyServices");
    _hidCopyServices = (PulseHIDCopyServicesFn)symbol;

    symbol = dlsym(RTLD_DEFAULT, "IOHIDServiceClientCopyEvent");
    if (!symbol && handle) symbol = dlsym(handle, "IOHIDServiceClientCopyEvent");
    _hidCopyEvent = (PulseHIDCopyEventFn)symbol;

    symbol = dlsym(RTLD_DEFAULT, "IOHIDEventGetFloatValue");
    if (!symbol && handle) symbol = dlsym(handle, "IOHIDEventGetFloatValue");
    _hidGetFloat = (PulseHIDGetFloatFn)symbol;
}

- (void)_ensureHIDClient {
    if (_hidClient) {
        return;
    }
    CFTimeInterval now = CACurrentMediaTime();
    if (_tempAttempted && (now - _tempLastAttempt) < 5.0) {
        return;
    }
    _tempAttempted = YES;
    _tempLastAttempt = now;

    if (!_hidCreate || !_hidCopyServices || !_hidCopyEvent || !_hidGetFloat) {
        return;
    }
    PulseIOHIDEventSystemClientRef client = _hidCreate(kCFAllocatorDefault);
    if (!client) {
        return;
    }
    _hidClient = client;

    if (_hidSetMatching) {
        NSDictionary *matching = @{
            @"PrimaryUsagePage": @(0xff00),
            @"PrimaryUsage": @(0x0005)
        };
        _hidSetMatching(_hidClient, (__bridge CFDictionaryRef)matching);
    }
}

- (void)_refreshTempServicesIfNeeded {
    CFTimeInterval now = CACurrentMediaTime();
    if (_tempServices && (now - _tempServicesTimestamp) < 30.0) {
        return;
    }
    if (_tempServices) {
        CFRelease(_tempServices);
        _tempServices = NULL;
    }
    [self _ensureHIDClient];
    if (!_hidClient || !_hidCopyServices) {
        return;
    }
    _tempServicesTimestamp = now;

    CFArrayRef services = _hidCopyServices(_hidClient);
    if (services && CFArrayGetCount(services) == 0) {
        CFRelease(services);
        services = NULL;
    }
    if (!services && _hidSetMatching) {
        NSDictionary *fallbackMatching = @{@"PrimaryUsagePage": @(0xff00)};
        _hidSetMatching(_hidClient, (__bridge CFDictionaryRef)fallbackMatching);
        services = _hidCopyServices(_hidClient);
        if (services && CFArrayGetCount(services) == 0) {
            CFRelease(services);
            services = NULL;
        }
        if (services) {
            NSDictionary *restoreMatching = @{
                @"PrimaryUsagePage": @(0xff00),
                @"PrimaryUsage": @(0x0005)
            };
            _hidSetMatching(_hidClient, (__bridge CFDictionaryRef)restoreMatching);
        }
    }
    _tempServices = services;
    _lastTempServiceCount = services ? (NSUInteger)CFArrayGetCount(services) : 0;
}

- (double)_readCPUTemperatureWithValidFlag:(BOOL *)validFlag {
    _temperatureSensorCount = 0;
    if (validFlag) *validFlag = NO;
    [self _refreshTempServicesIfNeeded];
    if (!_hidClient || !_tempServices || !_hidCopyEvent || !_hidGetFloat) {
        if (_tempHasValid) {
            if (validFlag) *validFlag = YES;
            return _lastValidTemp;
        }
        return NAN;
    }

    CFIndex count = CFArrayGetCount(_tempServices);
    if (count <= 0) {
        if (_tempHasValid) {
            if (validFlag) *validFlag = YES;
            return _lastValidTemp;
        }
        return NAN;
    }

    double sum = 0.0;
    NSUInteger validCount = 0;
    for (CFIndex i = 0; i < count; i++) {
        PulseIOHIDServiceClientRef service = (PulseIOHIDServiceClientRef)CFArrayGetValueAtIndex(_tempServices, i);
        if (!service) {
            continue;
        }
        PulseIOHIDEventRef event = _hidCopyEvent(service, 15, 0, 0);
        if (!event) {
            continue;
        }
        double temp = _hidGetFloat(event, (int32_t)(15 << 16));
        CFRelease((CFTypeRef)event);
        if (!isfinite(temp)) {
            continue;
        }
        if (temp > 150.0 && temp < 15000.0) {
            temp /= 100.0;
        }
        if (temp > 5.0 && temp < 130.0) {
            sum += temp;
            validCount++;
        }
    }

    if (validCount > 0) {
        double average = sum / (double)validCount;
        _lastValidTemp = average;
        _tempHasValid = YES;
        _temperatureSensorCount = validCount;
        if (validFlag) *validFlag = YES;
        return average;
    }
    if (_tempHasValid) {
        if (validFlag) *validFlag = YES;
        return _lastValidTemp;
    }
    return NAN;
}

- (void)_sampleCPUUsage {
    natural_t numCPUs = 0;
    processor_info_array_t cpuInfo = NULL;
    mach_msg_type_number_t cpuInfoCount = 0;
    kern_return_t kr = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCPUs, &cpuInfo, &cpuInfoCount);
    if (kr != KERN_SUCCESS || !cpuInfo || numCPUs == 0) {
        if (!_cpuValid) {
            _cpuPercent = 0.0;
            _cpuValid = YES;
        }
        return;
    }
    if (numCPUs > 32) {
        numCPUs = 32;
    }

    if (_hasPrevCPU && _prevCPUCount == numCPUs) {
        uint64_t busyDelta = 0;
        uint64_t totalDelta = 0;
        for (natural_t i = 0; i < numCPUs; i++) {
            integer_t *cpu = &cpuInfo[i * CPU_STATE_MAX];
            uint32_t user = (uint32_t)cpu[CPU_STATE_USER];
            uint32_t system = (uint32_t)cpu[CPU_STATE_SYSTEM];
            uint32_t nice = (uint32_t)cpu[CPU_STATE_NICE];
            uint32_t idle = (uint32_t)cpu[CPU_STATE_IDLE];

            uint32_t prevUser = _prevCPU[i * CPU_STATE_MAX + CPU_STATE_USER];
            uint32_t prevSystem = _prevCPU[i * CPU_STATE_MAX + CPU_STATE_SYSTEM];
            uint32_t prevNice = _prevCPU[i * CPU_STATE_MAX + CPU_STATE_NICE];
            uint32_t prevIdle = _prevCPU[i * CPU_STATE_MAX + CPU_STATE_IDLE];

            uint32_t dUser = user - prevUser;
            uint32_t dSystem = system - prevSystem;
            uint32_t dNice = nice - prevNice;
            uint32_t dIdle = idle - prevIdle;

            busyDelta += (uint64_t)dUser + (uint64_t)dSystem + (uint64_t)dNice;
            totalDelta += (uint64_t)dUser + (uint64_t)dSystem + (uint64_t)dNice + (uint64_t)dIdle;
        }
        if (totalDelta > 0) {
            double pct = (double)busyDelta * 100.0 / (double)totalDelta;
            if (pct < 0.0) pct = 0.0;
            if (pct > 100.0) pct = 100.0;
            _cpuPercent = pct;
            _cpuValid = YES;
        }
    }

    for (natural_t i = 0; i < numCPUs; i++) {
        integer_t *cpu = &cpuInfo[i * CPU_STATE_MAX];
        for (int state = 0; state < CPU_STATE_MAX; state++) {
            _prevCPU[i * CPU_STATE_MAX + state] = (uint32_t)cpu[state];
        }
    }
    _prevCPUCount = numCPUs;
    _hasPrevCPU = YES;

    vm_deallocate(mach_task_self(), (vm_address_t)cpuInfo, cpuInfoCount * sizeof(integer_t));

    if (!_cpuValid) {
        _cpuPercent = 0.0;
        _cpuValid = YES;
    }
}

- (void)_sampleRAMUsage {
    vm_statistics64_data_t vmStats;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    kern_return_t kr = host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&vmStats, &count);
    if (kr != KERN_SUCCESS) {
        if (!_ramValid) {
            _ramPercent = 0.0;
            _ramValid = YES;
        }
        return;
    }

    vm_size_t pageSize = 0;
    host_page_size(mach_host_self(), &pageSize);
    if (pageSize == 0) {
        pageSize = 16384;
    }

    int64_t memsize = 0;
    size_t memsizeLen = sizeof(memsize);
    uint64_t total = 0;
    if (sysctlbyname("hw.memsize", &memsize, &memsizeLen, NULL, 0) == 0 && memsize > 0) {
        total = (uint64_t)memsize;
    } else {
        total = (uint64_t)[NSProcessInfo processInfo].physicalMemory;
    }
    if (total == 0) {
        _ramValid = NO;
        return;
    }

    uint64_t usedPages = (uint64_t)vmStats.active_count
                       + (uint64_t)vmStats.wire_count
                       + (uint64_t)vmStats.compressor_page_count;
    uint64_t usedBytes = usedPages * (uint64_t)pageSize;
    if (usedBytes > total) {
        usedBytes = total;
    }
    _ramPercent = (double)usedBytes * 100.0 / (double)total;
    _ramValid = YES;
}

- (double)_readBatteryFromIOPS {
    double result = NAN;
    CFTypeRef blob = IOPSCopyPowerSourcesInfo();
    if (!blob) {
        return NAN;
    }
    CFArrayRef list = IOPSCopyPowerSourcesList(blob);
    if (list) {
        CFIndex count = CFArrayGetCount(list);
        for (CFIndex i = 0; i < count; i++) {
            CFTypeRef ps = CFArrayGetValueAtIndex(list, i);
            CFDictionaryRef desc = IOPSGetPowerSourceDescription(blob, ps);
            if (!desc) {
                continue;
            }
            NSDictionary *dictionary = (__bridge NSDictionary *)desc;
            NSNumber *current = dictionary[[NSString stringWithUTF8String:kIOPSCurrentCapacityKey]];
            NSNumber *maximum = dictionary[[NSString stringWithUTF8String:kIOPSMaxCapacityKey]];
            if ([current isKindOfClass:[NSNumber class]] && [maximum isKindOfClass:[NSNumber class]] && [maximum doubleValue] > 0.0) {
                result = [current doubleValue] / [maximum doubleValue] * 100.0;
                break;
            }
        }
        CFRelease(list);
    }
    CFRelease(blob);
    return result;
}

- (void)_sampleBattery {
    UIDevice *device = [UIDevice currentDevice];
    if (!device.batteryMonitoringEnabled) {
        device.batteryMonitoringEnabled = YES;
    }
    float level = device.batteryLevel;
    double pct = NAN;
    if (level >= 0.0f && level <= 1.0f) {
        pct = (double)level * 100.0;
    } else {
        pct = [self _readBatteryFromIOPS];
    }
    if (isfinite(pct)) {
        if (pct < 0.0) pct = 0.0;
        if (pct > 100.0) pct = 100.0;
        _batteryPercent = pct;
        _batteryValid = YES;
    } else if (!_batteryValid) {
        _batteryPercent = 0.0;
        _batteryValid = NO;
    }
}

- (void)_sampleSensorsIfNeeded {
    if (_tickCounter % kPulseSensorDivider != 0) {
        return;
    }

    [self _sampleCPUUsage];
    [self _sampleRAMUsage];

    BOOL tempValid = NO;
    double temp = [self _readCPUTemperatureWithValidFlag:&tempValid];
    if (tempValid && isfinite(temp)) {
        _tempCelsius = temp;
        _tempValid = YES;
    } else if (_tempHasValid) {
        _tempCelsius = _lastValidTemp;
        _tempValid = YES;
    } else {
        _tempCelsius = 0.0;
        _tempValid = NO;
    }

    [self _sampleBattery];
}

- (void)_handleDisplayLink:(CADisplayLink *)link {
    CFTimeInterval timestamp = link.timestamp;
    if (timestamp <= 0.0) {
        timestamp = CACurrentMediaTime();
    }
    if (_lastDisplayTimestamp > 0.0) {
        double deltaMs = (timestamp - _lastDisplayTimestamp) * 1000.0;
        if (deltaMs > 0.1 && deltaMs < 1000.0) {
            _accumFrameMs += deltaMs;
            _accumFrameCount++;
            _hasFrameSample = YES;

            NSUInteger index = _frameRingWrite % kPulseFrameRingCapacity;
            _frameRingMs[index] = deltaMs;
            _frameRingTs[index] = timestamp;
            _frameRingWrite = (index + 1) % kPulseFrameRingCapacity;
        }
    }
    _lastDisplayTimestamp = timestamp;
}

- (void)_computeLowStats {
    CFTimeInterval now = CACurrentMediaTime();
    double *samples = (double *)malloc(sizeof(double) * kPulseFrameRingCapacity);
    if (!samples) {
        _fps1LowValid = NO;
        _fps01LowValid = NO;
        return;
    }
    NSUInteger count = 0;
    for (NSUInteger i = 0; i < kPulseFrameRingCapacity; i++) {
        CFTimeInterval timestamp = _frameRingTs[i];
        double ms = _frameRingMs[i];
        if (timestamp > 0.0 && ms > 0.0 && (now - timestamp) <= kPulseFrameWindowSeconds) {
            samples[count++] = ms;
        }
    }
    if (count == 0) {
        free(samples);
        _fps1LowValid = NO;
        _fps01LowValid = NO;
        return;
    }

    qsort(samples, count, sizeof(double), PulseCompareFrameDesc);

    NSUInteger count1 = (NSUInteger)ceil((double)count * 0.01);
    if (count1 < 1) count1 = 1;
    if (count1 > count) count1 = count;
    double sum1 = 0.0;
    for (NSUInteger i = 0; i < count1; i++) {
        sum1 += samples[i];
    }
    double avg1 = sum1 / (double)count1;
    _fps1Low = (avg1 > 0.0) ? (1000.0 / avg1) : 0.0;
    _fps1LowValid = YES;

    NSUInteger count01 = (NSUInteger)ceil((double)count * 0.001);
    if (count01 < 1) count01 = 1;
    if (count01 > count) count01 = count;
    double sum01 = 0.0;
    for (NSUInteger i = 0; i < count01; i++) {
        sum01 += samples[i];
    }
    double avg01 = sum01 / (double)count01;
    _fps01Low = (avg01 > 0.0) ? (1000.0 / avg01) : 0.0;
    _fps01LowValid = YES;

    free(samples);
}

- (void)_tick {
    if (!_running) {
        return;
    }

    double frameMs = _currentFrameTimeMs;
    double fps = _currentFPS;
    if (_accumFrameCount > 0) {
        frameMs = _accumFrameMs / (double)_accumFrameCount;
        fps = (_accumFrameMs > 0.0) ? ((double)_accumFrameCount * 1000.0 / _accumFrameMs) : 0.0;
        _currentFrameTimeMs = frameMs;
        _currentFPS = fps;
        _accumFrameMs = 0.0;
        _accumFrameCount = 0;
    }

    [self _computeLowStats];
    [self _sampleSensorsIfNeeded];
    _tickCounter++;

    double values[PulseMetricCount];
    BOOL valid[PulseMetricCount];
    memset(values, 0, sizeof(values));
    memset(valid, 0, sizeof(valid));

    values[PulseMetricFPS] = fps;
    valid[PulseMetricFPS] = _hasFrameSample;
    values[PulseMetricTemp] = _tempCelsius;
    valid[PulseMetricTemp] = _tempValid;
    values[PulseMetricRAM] = _ramPercent;
    valid[PulseMetricRAM] = _ramValid;
    values[PulseMetricCPU] = _cpuPercent;
    valid[PulseMetricCPU] = _cpuValid;
    values[PulseMetricFrameTime] = frameMs;
    valid[PulseMetricFrameTime] = _hasFrameSample;
    values[PulseMetricFPS1Low] = _fps1Low;
    valid[PulseMetricFPS1Low] = _fps1LowValid;
    values[PulseMetricFPS01Low] = _fps01Low;
    valid[PulseMetricFPS01Low] = _fps01LowValid;
    values[PulseMetricBattery] = _batteryPercent;
    valid[PulseMetricBattery] = _batteryValid;

    id<PulseMetricsDelegate> delegate = self.delegate;
    if (delegate && [delegate respondsToSelector:@selector(pulseMetrics:didUpdateValues:valid:)]) {
        [delegate pulseMetrics:self didUpdateValues:values valid:valid];
    }

    if (!_loggedFirstSummary && _hasFrameSample && (_ramValid || _cpuValid)) {
        _loggedFirstSummary = YES;
        NSLog(@"[Pulse] metrics ready: %@", [self diagnosticSummary]);
    }
}

- (void)start {
    if (_running) {
        return;
    }
    _running = YES;
    _lastDisplayTimestamp = 0.0;
    _accumFrameMs = 0.0;
    _accumFrameCount = 0;
    _hasFrameSample = NO;
    _tickCounter = 0;
    _hasPrevCPU = NO;
    _prevCPUCount = 0;
    _cpuValid = NO;
    _ramValid = NO;
    _tempValid = NO;
    _batteryValid = NO;
    _fps1LowValid = NO;
    _fps01LowValid = NO;
    _frameRingWrite = 0;
    memset(_frameRingMs, 0, sizeof(_frameRingMs));
    memset(_frameRingTs, 0, sizeof(_frameRingTs));
    _loggedFirstSummary = NO;
    _temperatureSensorCount = 0;

    _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(_handleDisplayLink:)];
    if (@available(iOS 15.0, *)) {
        _displayLink.preferredFrameRateRange = CAFrameRateRangeMake(15.0, 120.0, 60.0);
    }
    [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];

    _timer = [NSTimer timerWithTimeInterval:kPulseTickInterval
                                     target:self
                                   selector:@selector(_tick)
                                   userInfo:nil
                                    repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)stop {
    if (!_running) {
        return;
    }
    _running = NO;
    [_displayLink invalidate];
    _displayLink = nil;
    [_timer invalidate];
    _timer = nil;
    _hasPrevCPU = NO;
    _prevCPUCount = 0;
    [UIDevice currentDevice].batteryMonitoringEnabled = NO;
}

- (NSString *)diagnosticSummary {
    NSString *tempString = _tempValid ? [NSString stringWithFormat:@"%.1f°C", _tempCelsius] : @"N/A";
    NSString *batteryString = _batteryValid ? [NSString stringWithFormat:@"%.0f%%", _batteryPercent] : @"N/A";
    return [NSString stringWithFormat:@"FPS=%.1f frame=%.2fms 1%%=%.1f 0.1%%=%.1f CPU=%.1f%% RAM=%.1f%% Temp=%@ battery=%@ HID=%@ services=%lu sensorCount=%lu",
            _currentFPS,
            _currentFrameTimeMs,
            _fps1Low,
            _fps01Low,
            _cpuPercent,
            _ramPercent,
            tempString,
            batteryString,
            (_hidClient != NULL) ? @"yes" : @"no",
            (unsigned long)_lastTempServiceCount,
            (unsigned long)_temperatureSensorCount];
}

@end
