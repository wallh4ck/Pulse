#import "PulseMetrics.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <stdatomic.h>
#import <mach/mach.h>
#import <mach/host_info.h>
#import <mach/processor_info.h>
#import <sys/types.h>
#import <sys/socket.h>
#import <ifaddrs.h>
#import <net/if.h>
#import <net/if_dl.h>

NSString *const PulseMetricShortLabels[PulseMetricCount] = {
    @"FPS", @"FT", @"1% LOW", @"0.1% LOW", @"CPU", @"RAM", @"NET", @"BAT", @"TEMP"
};

static NSString *const PulseMetricKeys[PulseMetricCount] = {
    @"showFPS", @"showFrametime", @"show1PercentLow", @"show01PercentLow",
    @"showCPU", @"showRAM", @"showNetwork", @"showBattery", @"showCPUTemp"
};

static NSString *const PulseGraphKeys[PulseMetricCount] = {
    @"graphFPS", @"graphFrametime", @"graph1PercentLow", @"graph01PercentLow",
    @"graphCPU", @"graphRAM", @"graphNetwork", @"graphBattery", @"graphCPUTemp"
};

#define PULSE_FRAME_CAPACITY 1000
#define PULSE_HISTORY_CAPACITY 120
#define PULSE_TICK_INTERVAL 0.25

typedef struct {
    _Atomic(uint64_t) sequence;
    _Atomic(double) values[PULSE_FRAME_CAPACITY];
    double previousTimestamp;
} PulseFrameClock;

static PulseFrameClock gFrameClock;

static inline void PulseFrameClockReset(void) {
    gFrameClock.previousTimestamp = 0.0;
    atomic_store_explicit(&gFrameClock.sequence, 0, memory_order_release);
}

static inline void PulseFrameClockPush(CFTimeInterval timestamp) {
    const double previous = gFrameClock.previousTimestamp;
    gFrameClock.previousTimestamp = timestamp;
    const double delta = timestamp - previous;
    if (previous > 0.0 && delta > 0.0001 && delta < 1.0) {
        const uint64_t sequence = atomic_load_explicit(&gFrameClock.sequence, memory_order_relaxed);
        atomic_store_explicit(&gFrameClock.values[sequence % PULSE_FRAME_CAPACITY], delta, memory_order_relaxed);
        atomic_store_explicit(&gFrameClock.sequence, sequence + 1, memory_order_release);
    }
}

typedef struct {
    double *samples;
    size_t count;
    uint64_t next;
} PulseHistory;

typedef struct {
    double fps;
    double frametime;
    double low1;
    double low01;
} PulseFrameStats;

static void PulseSwap(double *a, double *b) {
    const double temporary = *a;
    *a = *b;
    *b = temporary;
}

// Iterative quickselect: the k slowest values occupy values[0..k-1].
static void PulseSelectSlowest(double *values, size_t count, size_t k) {
    if (count < 2 || k == 0 || k >= count) {
        return;
    }
    size_t left = 0;
    size_t right = count - 1;
    const size_t target = k - 1;
    while (left < right) {
        const double pivot = values[(left + right) >> 1];
        size_t i = left;
        size_t j = right;
        while (i <= j) {
            while (values[i] > pivot) { i++; }
            while (values[j] < pivot) {
                if (j == 0) { break; }
                j--;
            }
            if (i <= j) {
                PulseSwap(&values[i], &values[j]);
                i++;
                if (j == 0) { break; }
                j--;
            }
        }
        if (target <= j) {
            right = j;
        } else if (target >= i) {
            left = i;
        } else {
            return;
        }
    }
}

static double PulseAverage(const double *values, size_t count) {
    double sum = 0.0;
    for (size_t i = 0; i < count; i++) {
        sum += values[i];
    }
    return count ? sum / (double)count : 0.0;
}

static BOOL PulseReadFrameStats(PulseFrameStats *stats) {
    double values[PULSE_FRAME_CAPACITY];
    const uint64_t end = atomic_load_explicit(&gFrameClock.sequence, memory_order_acquire);
    const size_t count = (size_t)MIN(end, (uint64_t)PULSE_FRAME_CAPACITY);
    if (!count) {
        return NO;
    }
    const uint64_t start = end - count;
    for (size_t i = 0; i < count; i++) {
        values[i] = atomic_load_explicit(&gFrameClock.values[(start + i) % PULSE_FRAME_CAPACITY], memory_order_relaxed);
    }

    double recentTime = 0.0;
    size_t recentFrames = 0;
    for (size_t i = count; i > 0 && recentTime < 1.0; i--) {
        recentTime += values[i - 1];
        recentFrames++;
    }
    stats->fps = recentTime > 0.0 ? (double)recentFrames / recentTime : 0.0;
    stats->frametime = values[count - 1] * 1000.0;

    const size_t low1Count = MAX((size_t)1, (size_t)ceil((double)count * 0.01));
    const size_t low01Count = MAX((size_t)1, (size_t)ceil((double)count * 0.001));
    PulseSelectSlowest(values, count, low1Count);
    const double low1Time = PulseAverage(values, low1Count);
    PulseSelectSlowest(values, low1Count, low01Count);
    const double low01Time = PulseAverage(values, low01Count);
    stats->low1 = low1Time > 0.0 ? 1.0 / low1Time : 0.0;
    stats->low01 = low01Time > 0.0 ? 1.0 / low01Time : 0.0;
    return YES;
}

static double PulseReadCPU(host_cpu_load_info_data_t *previous, BOOL *hasPrevious) {
    host_cpu_load_info_data_t load;
    processor_info_array_t rawInfo = NULL;
    natural_t processorCount = 0;
    mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
    const kern_return_t result = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
        &processorCount, &rawInfo, &count);
    if (result != KERN_SUCCESS || !rawInfo || count < HOST_CPU_LOAD_INFO_COUNT) {
        return 0.0;
    }
    memcpy(&load, rawInfo, sizeof(load));
    vm_deallocate(mach_task_self(), (vm_address_t)rawInfo, count * sizeof(integer_t));
    if (!*hasPrevious) {
        *previous = load;
        *hasPrevious = YES;
        return 0.0;
    }
    double total = 0.0;
    double idle = (double)(load.cpu_ticks[CPU_STATE_IDLE] - previous->cpu_ticks[CPU_STATE_IDLE]);
    for (size_t i = 0; i < CPU_STATE_MAX; i++) {
        total += (double)(load.cpu_ticks[i] - previous->cpu_ticks[i]);
    }
    *previous = load;
    if (total <= 0.0) {
        return 0.0;
    }
    return MAX(0.0, MIN(100.0, (total - idle) * 100.0 / total));
}

static double PulseReadRAM(void) {
    vm_statistics64_data_t statistics;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64,
                          (host_info64_t)&statistics, &count) != KERN_SUCCESS) {
        return 0.0;
    }
    static vm_size_t pageSize;
    static uint64_t physicalMemory;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        host_page_size(mach_host_self(), &pageSize);
        physicalMemory = NSProcessInfo.processInfo.physicalMemory;
    });
    if (!physicalMemory || !pageSize) {
        return 0.0;
    }
    const uint64_t pages = (uint64_t)statistics.active_count +
                           (uint64_t)statistics.wire_count +
                           (uint64_t)statistics.compressor_page_count;
    const double used = (double)pages * (double)pageSize;
    return MAX(0.0, MIN(100.0, used * 100.0 / (double)physicalMemory));
}

static void PulseReadNetwork(double *download, double *upload,
                             uint64_t *previousDown, uint64_t *previousUp,
                             CFTimeInterval *previousTime, CFTimeInterval now) {
    struct ifaddrs *interfaces = NULL;
    if (getifaddrs(&interfaces) != 0) {
        return;
    }
    uint64_t down = 0;
    uint64_t up = 0;
    for (struct ifaddrs *item = interfaces; item; item = item->ifa_next) {
        if (!item->ifa_addr || item->ifa_addr->sa_family != AF_LINK || !item->ifa_data ||
            !(item->ifa_flags & IFF_UP) || !(item->ifa_flags & IFF_RUNNING)) {
            continue;
        }
        if (strcmp(item->ifa_name, "en0") != 0 && strcmp(item->ifa_name, "pdp_ip0") != 0) {
            continue;
        }
        const struct if_data *data = (const struct if_data *)item->ifa_data;
        down += data->ifi_ibytes;
        up += data->ifi_obytes;
    }
    freeifaddrs(interfaces);
    const CFTimeInterval elapsed = now - *previousTime;
    if (*previousTime > 0.0 && elapsed > 0.0 && down >= *previousDown && up >= *previousUp) {
        *download = (double)(down - *previousDown) / elapsed / 1024.0;
        *upload = (double)(up - *previousUp) / elapsed / 1024.0;
    }
    *previousDown = down;
    *previousUp = up;
    *previousTime = now;
}

// Private IOKit declarations are kept local so no private SDK headers are required.
typedef struct __IOHIDEventSystemClient *IOHIDEventSystemClientRef;
typedef struct __IOHIDServiceClient *IOHIDServiceClientRef;
extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
extern void IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef client, CFDictionaryRef matching);
extern CFArrayRef IOHIDEventSystemClientCopyServices(IOHIDEventSystemClientRef client);
extern CFTypeRef IOHIDServiceClientCopyProperty(IOHIDServiceClientRef service, CFStringRef key);

static CFDictionaryRef PulseThermalMatching(void) {
    static CFDictionaryRef matching;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        matching = CFBridgingRetain(@{@"PrimaryUsagePage": @(0xFF00), @"PrimaryUsage": @(0x0005)});
    });
    return matching;
}

static double PulseReadTemperature(IOHIDEventSystemClientRef client) {
    if (!client) {
        return NAN;
    }
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    if (!services) {
        return NAN;
    }
    double maximum = NAN;
    const CFIndex count = CFArrayGetCount(services);
    for (CFIndex i = 0; i < count; i++) {
        IOHIDServiceClientRef service = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, i);
        CFTypeRef property = IOHIDServiceClientCopyProperty(service, CFSTR("Temperature"));
        if (property && CFGetTypeID(property) == CFNumberGetTypeID()) {
            double value = 0.0;
            CFNumberGetValue(property, kCFNumberDoubleType, &value);
            if (value > 200.0) {
                value /= 100.0;
            }
            if (value > 0.0 && value < 120.0 && (!isfinite(maximum) || value > maximum)) {
                maximum = value;
            }
        }
        if (property) {
            CFRelease(property);
        }
    }
    CFRelease(services);
    return maximum;
}

static double PulseThermalFallback(void) {
    switch (NSProcessInfo.processInfo.thermalState) {
        case NSProcessInfoThermalStateNominal: return 28.0;
        case NSProcessInfoThermalStateFair: return 38.0;
        case NSProcessInfoThermalStateSerious: return 48.0;
        case NSProcessInfoThermalStateCritical: return 58.0;
    }
    return NAN;
}

static NSString *PulseFormatSpeed(double kilobytes) {
    if (kilobytes >= 1024.0) {
        return [NSString stringWithFormat:@"%.2f MB/s", kilobytes / 1024.0];
    }
    return [NSString stringWithFormat:@"%.0f KB/s", MAX(0.0, kilobytes)];
}

static NSString *PulseFormatCLISpeed(double kilobytes) {
    if (kilobytes >= 1024.0) {
        return [NSString stringWithFormat:@"%.1f MB/s", kilobytes / 1024.0];
    }
    return [NSString stringWithFormat:@"%.0f KB/s", MAX(0.0, kilobytes)];
}

static void PulseHistorySetEnabled(PulseHistory *history, BOOL enabled) {
    if (enabled && !history->samples) {
        history->samples = calloc(PULSE_HISTORY_CAPACITY, sizeof(double));
    } else if (!enabled && history->samples) {
        free(history->samples);
        history->samples = NULL;
    }
    if (!enabled) {
        history->count = 0;
        history->next = 0;
    }
}

static inline void PulseHistoryAdd(PulseHistory *history, double value) {
    if (!history->samples) {
        return;
    }
    history->samples[history->next % PULSE_HISTORY_CAPACITY] = value;
    history->next++;
    history->count = MIN(history->count + 1, (size_t)PULSE_HISTORY_CAPACITY);
}

static CGPathRef PulseCreateGraphPath(PulseHistory *history, PulseMetric metric) {
    if (!history->samples || !history->count) {
        return NULL;
    }
    double maximum = 0.0;
    const size_t start = (size_t)((history->next + PULSE_HISTORY_CAPACITY - history->count) %
                                  PULSE_HISTORY_CAPACITY);
    for (size_t i = 0; i < history->count; i++) {
        const double value = history->samples[(start + i) % PULSE_HISTORY_CAPACITY];
        maximum = MAX(maximum, value);
    }
    double minimum = 0.0;
    if (metric == PulseMetricCPU || metric == PulseMetricRAM || metric == PulseMetricBattery ||
        metric == PulseMetricCPUTemp) {
        maximum = 100.0;
    } else if (metric == PulseMetricFPS || metric == PulseMetric1PercentLow || metric == PulseMetric01PercentLow) {
        maximum = MAX(60.0, maximum * 1.05);
    } else if (metric == PulseMetricFrametime) {
        maximum = MAX(16.7, maximum * 1.10);
    } else {
        maximum = MAX(1.0, maximum * 1.10);
    }
    const double range = MAX(0.001, maximum - minimum);
    const CGFloat width = 56.0;
    const CGFloat height = 14.0;
    CGMutablePathRef path = CGPathCreateMutable();
    for (size_t i = 0; i < history->count; i++) {
        const double value = history->samples[(start + i) % PULSE_HISTORY_CAPACITY];
        const CGFloat x = width * (CGFloat)(PULSE_HISTORY_CAPACITY - history->count + i) /
                          (CGFloat)(PULSE_HISTORY_CAPACITY - 1);
        const CGFloat y = height - (CGFloat)((value - minimum) / range) * height;
        if (i == 0) {
            CGPathMoveToPoint(path, NULL, x, y);
        } else {
            CGPathAddLineToPoint(path, NULL, x, y);
        }
    }
    return path;
}

@implementation PulseMetricUpdate
@end

@implementation PulseMetrics {
    CADisplayLink *_displayLink;
    dispatch_source_t _timer;
    dispatch_queue_t _queue;
    BOOL _timerSuspended;
    BOOL _show[PulseMetricCount];
    BOOL _graphs[PulseMetricCount];
    PulseHistory _history[PulseMetricCount];
    host_cpu_load_info_data_t _previousCPU;
    BOOL _hasPreviousCPU;
    uint64_t _previousDown;
    uint64_t _previousUp;
    CFTimeInterval _previousNetworkTime;
    double _cpu;
    double _ram;
    double _download;
    double _upload;
    double _temperature;
    uint64_t _tickCount;
    IOHIDEventSystemClientRef _thermalClient;
    _Atomic BOOL _running;
    _Atomic int _batteryLevel;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _temperature = NAN;
        atomic_store(&_batteryLevel, -1);
        _queue = dispatch_queue_create("com.astro.pulse.metrics", DISPATCH_QUEUE_SERIAL);
        dispatch_set_target_queue(_queue, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
        _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(pulse_frame:)];
        _displayLink.paused = YES;
        [_displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
        _timerSuspended = YES;
        dispatch_source_set_timer(_timer,
            dispatch_time(DISPATCH_TIME_NOW, (int64_t)(PULSE_TICK_INTERVAL * NSEC_PER_SEC)),
            (uint64_t)(PULSE_TICK_INTERVAL * NSEC_PER_SEC), (uint64_t)(0.05 * NSEC_PER_SEC));
        __weak typeof(self) weakSelf = self;
        dispatch_source_set_event_handler(_timer, ^{
            [weakSelf pulse_tick];
        });
    }
    return self;
}

// CADisplayLink enters here, but the hot path itself contains no Objective-C sends,
// allocations, locks or formatting: only CACurrentMediaTime and raw C arithmetic/atomics.
- (void)pulse_frame:(CADisplayLink *)displayLink {
    (void)displayLink;
    PulseFrameClockPush(CACurrentMediaTime());
}

- (void)configureWithPreferences:(NSDictionary<NSString *, id> *)preferences {
    dispatch_async(_queue, ^{
        const BOOL cliMode = [preferences[@"cliMode"] boolValue];
        for (PulseMetric i = 0; i < PulseMetricCount; i++) {
            self->_show[i] = [preferences[PulseMetricKeys[i]] boolValue];
            self->_graphs[i] = self->_show[i] && !cliMode && [preferences[PulseGraphKeys[i]] boolValue];
            PulseHistorySetEnabled(&self->_history[i], self->_graphs[i]);
        }
        if (!self->_show[PulseMetricCPUTemp] && self->_thermalClient) {
            CFRelease(self->_thermalClient);
            self->_thermalClient = NULL;
        }
    });
}

- (void)updateBatteryLevel:(float)level {
    atomic_store(&_batteryLevel, level < 0.0 ? -1 : (int)lroundf(level * 100.0f));
}

- (void)start {
    if (atomic_exchange(&_running, YES)) {
        return;
    }
    PulseFrameClockReset();
    if (_timerSuspended) {
        _timerSuspended = NO;
        dispatch_resume(_timer);
    }
    _displayLink.paused = NO;
}

- (void)stop {
    atomic_store(&_running, NO);
    _displayLink.paused = YES;
    if (!_timerSuspended) {
        _timerSuspended = YES;
        dispatch_suspend(_timer);
    }
    PulseFrameClockReset();
}

- (void)pulse_tick {
    if (!atomic_load_explicit(&_running, memory_order_acquire)) {
        return;
    }
    _tickCount++;
    const CFTimeInterval now = CACurrentMediaTime();
    double current[PulseMetricCount] = {0};
    BOOL valid[PulseMetricCount] = {NO};

    if (_show[PulseMetricFPS] || _show[PulseMetricFrametime] ||
        _show[PulseMetric1PercentLow] || _show[PulseMetric01PercentLow]) {
        PulseFrameStats stats;
        if (PulseReadFrameStats(&stats)) {
            current[PulseMetricFPS] = stats.fps;
            current[PulseMetricFrametime] = stats.frametime;
            current[PulseMetric1PercentLow] = stats.low1;
            current[PulseMetric01PercentLow] = stats.low01;
            valid[PulseMetricFPS] = valid[PulseMetricFrametime] = YES;
            valid[PulseMetric1PercentLow] = valid[PulseMetric01PercentLow] = YES;
        }
    }
    if (_show[PulseMetricCPU] && (_tickCount % 2 == 0 || _tickCount == 1)) {
        _cpu = PulseReadCPU(&_previousCPU, &_hasPreviousCPU);
    }
    if (_show[PulseMetricRAM] && (_tickCount % 4 == 0 || _tickCount == 1)) {
        _ram = PulseReadRAM();
    }
    if (_show[PulseMetricNetwork] && (_tickCount % 2 == 0 || _tickCount == 1)) {
        PulseReadNetwork(&_download, &_upload, &_previousDown, &_previousUp,
                         &_previousNetworkTime, now);
    }
    if (_show[PulseMetricCPUTemp] && (_tickCount % 4 == 0 || _tickCount == 1)) {
        if (!_thermalClient) {
            _thermalClient = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
            if (_thermalClient) {
                IOHIDEventSystemClientSetMatching(_thermalClient, PulseThermalMatching());
            }
        }
        _temperature = PulseReadTemperature(_thermalClient);
        if (!isfinite(_temperature)) {
            _temperature = PulseThermalFallback();
        }
    }

    current[PulseMetricCPU] = _cpu;
    current[PulseMetricRAM] = _ram;
    current[PulseMetricNetwork] = _download + _upload;
    current[PulseMetricCPUTemp] = _temperature;
    valid[PulseMetricCPU] = YES;
    valid[PulseMetricRAM] = YES;
    valid[PulseMetricNetwork] = YES;
    valid[PulseMetricCPUTemp] = isfinite(_temperature);
    const int battery = atomic_load_explicit(&_batteryLevel, memory_order_relaxed);
    current[PulseMetricBattery] = battery;
    valid[PulseMetricBattery] = battery >= 0;

    NSMutableDictionary<NSNumber *, NSString *> *values = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *cliLines = [NSMutableArray array];
    for (PulseMetric i = 0; i < PulseMetricCount; i++) {
        if (!_show[i]) {
            continue;
        }
        NSString *value = @"—";
        if (valid[i]) {
            switch (i) {
                case PulseMetricFPS:
                case PulseMetric1PercentLow:
                case PulseMetric01PercentLow:
                    value = [NSString stringWithFormat:@"%.0f", current[i]];
                    break;
                case PulseMetricFrametime:
                    value = [NSString stringWithFormat:@"%.1f ms", current[i]];
                    break;
                case PulseMetricCPU:
                case PulseMetricRAM:
                    value = [NSString stringWithFormat:@"%.0f%%", current[i]];
                    break;
                case PulseMetricNetwork:
                    value = [NSString stringWithFormat:@"↓%@ ↑%@",
                             PulseFormatSpeed(_download), PulseFormatSpeed(_upload)];
                    break;
                case PulseMetricBattery:
                    value = [NSString stringWithFormat:@"%d%%", battery];
                    break;
                case PulseMetricCPUTemp:
                    value = [NSString stringWithFormat:@"%.0f °C", current[i]];
                    break;
                default:
                    break;
            }
        }
        values[@(i)] = value;
    }

    NSMutableArray<NSString *> *line1 = [NSMutableArray arrayWithCapacity:4];
    NSMutableArray<NSString *> *line2 = [NSMutableArray arrayWithCapacity:4];
    if (_show[PulseMetricFPS]) {
        [line1 addObject:[NSString stringWithFormat:@"FPS:%d",
            (int)lround(valid[PulseMetricFPS] ? current[PulseMetricFPS] : 0.0)]];
    }
    if (_show[PulseMetricFrametime]) {
        [line1 addObject:[NSString stringWithFormat:@"FT:%.1f ms",
            valid[PulseMetricFrametime] ? current[PulseMetricFrametime] : 0.0]];
    }
    if (_show[PulseMetricCPU]) {
        [line1 addObject:[NSString stringWithFormat:@"CPU:%d%%", (int)lround(_cpu)]];
    }
    if (_show[PulseMetricRAM]) {
        [line1 addObject:[NSString stringWithFormat:@"RAM:%d%%", (int)lround(_ram)]];
    }
    if (_show[PulseMetric1PercentLow]) {
        [line2 addObject:[NSString stringWithFormat:@"1%% LOW:%d",
            (int)lround(valid[PulseMetric1PercentLow] ? current[PulseMetric1PercentLow] : 0.0)]];
    }
    if (_show[PulseMetric01PercentLow]) {
        [line2 addObject:[NSString stringWithFormat:@"0.1%% LOW:%d",
            (int)lround(valid[PulseMetric01PercentLow] ? current[PulseMetric01PercentLow] : 0.0)]];
    }
    if (_show[PulseMetricBattery]) {
        [line2 addObject:[NSString stringWithFormat:@"BAT:%d%%", valid[PulseMetricBattery] ? battery : 0]];
    }
    if (_show[PulseMetricCPUTemp]) {
        NSString *temperature;
        if (valid[PulseMetricCPUTemp]) {
            temperature = [NSString stringWithFormat:@"%d°C", (int)lround(current[PulseMetricCPUTemp])];
        } else {
            switch (NSProcessInfo.processInfo.thermalState) {
                case NSProcessInfoThermalStateNominal: temperature = @"THERMAL:NOMINAL"; break;
                case NSProcessInfoThermalStateFair: temperature = @"THERMAL:FAIR"; break;
                case NSProcessInfoThermalStateSerious: temperature = @"THERMAL:SERIOUS"; break;
                case NSProcessInfoThermalStateCritical: temperature = @"THERMAL:CRITICAL"; break;
            }
        }
        [line2 addObject:temperature];
    }
    if (line1.count) {
        [cliLines addObject:[line1 componentsJoinedByString:@"  "]];
    }
    if (line2.count) {
        [cliLines addObject:[line2 componentsJoinedByString:@"  "]];
    }
    if (_show[PulseMetricNetwork]) {
        [cliLines addObject:[NSString stringWithFormat:@"NET: ↓%@ ↑%@",
            PulseFormatCLISpeed(_download), PulseFormatCLISpeed(_upload)]];
    }

    NSMutableDictionary<NSNumber *, id> *paths = [NSMutableDictionary dictionary];
    for (PulseMetric i = 0; i < PulseMetricCount; i++) {
        if (!_graphs[i]) {
            continue;
        }
        if (valid[i]) {
            PulseHistoryAdd(&_history[i], current[i]);
        }
        CGPathRef path = PulseCreateGraphPath(&_history[i], i);
        if (path) {
            paths[@(i)] = (__bridge id)path;
            CGPathRelease(path);
        }
    }

    PulseMetricUpdate *update = [[PulseMetricUpdate alloc] init];
    update.values = values;
    update.graphPaths = paths;
    update.cliText = [cliLines componentsJoinedByString:@"\n"];
    update.cliLineCount = cliLines.count;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        PulseMetrics *strongSelf = weakSelf;
        if (!strongSelf || !atomic_load_explicit(&strongSelf->_running, memory_order_relaxed)) {
            return;
        }
        PulseMetricsUpdateHandler handler = strongSelf.updateHandler;
        if (handler) {
            handler(update);
        }
    });
}

@end
