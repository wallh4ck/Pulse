#import "PulseMetrics.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>
#import <mach/host_info.h>
#import <mach/processor_info.h>
#import <mach/vm_statistics.h>
#import <sys/sysctl.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <net/if.h>
#import <net/if_dl.h>
#import <ifaddrs.h>
#import <poll.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>
#import <dlfcn.h>
#import <math.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <IOKit/ps/IOPowerSources.h>
#import <IOKit/ps/IOPSKeys.h>

// All sampling runs on a dedicated serial QOS_CLASS_UTILITY queue. The only thing that runs on the main
// thread is the CADisplayLink callback, which just records one frame delta under an unfair lock.

#define kPulseFrameRingCapacity 4096          // power of two, > 120 fps * 30 s
#define kPulseFrameWindowSeconds 30.0
#define kPulseTickInterval 0.25               // UI/graph cadence
#define kPulseCPURAMDivider 2                 // 0.5 s
#define kPulseTempDivider 4                   // 1 s
#define kPulseNetDivider 4                    // 1 s (speed averaged over the real elapsed time)
#define kPulseLowDivider 4                    // 1 s (percentiles over 30 s barely move)
#define kPulsePingDivider 20                  // 5 s
#define kPulseBatteryFallbackDivider 40       // 10 s (IOPS fallback only if UIDevice has no value)
#define kPulseMaxCPUs 32
#define kPulseMaxInterfaces 8
#define kPulsePingTimeoutMs 1000

#define PULSE_BIT(m) (1u << (unsigned)(m))

typedef struct __IOHIDEventSystemClient *PulseIOHIDEventSystemClientRef;
typedef struct __IOHIDServiceClient *PulseIOHIDServiceClientRef;
typedef struct __IOHIDEvent *PulseIOHIDEventRef;

typedef PulseIOHIDEventSystemClientRef (*PulseHIDCreateFn)(CFAllocatorRef allocator);
typedef void (*PulseHIDSetMatchingFn)(PulseIOHIDEventSystemClientRef client, CFDictionaryRef matching);
typedef CFArrayRef (*PulseHIDCopyServicesFn)(PulseIOHIDEventSystemClientRef client);
typedef PulseIOHIDEventRef (*PulseHIDCopyEventFn)(PulseIOHIDServiceClientRef service, int64_t type, int32_t matchFlags, int64_t timestamp);
typedef double (*PulseHIDGetFloatFn)(PulseIOHIDEventRef event, int32_t field);

#pragma mark - Static helpers

static int PulseCompareFrameDesc(const void *a, const void *b) {
    double da = *(const double *)a;
    double db = *(const double *)b;
    if (da < db) return 1;
    if (da > db) return -1;
    return 0;
}

// mach_host_self() adds a send-right reference on EVERY call. Cache it once instead of leaking a right per tick.
static mach_port_t PulseHostPort(void) {
    static mach_port_t port = MACH_PORT_NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ port = mach_host_self(); });
    return port;
}

static uint64_t PulseTotalMemoryBytes(void) {
    static uint64_t total = 0;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        int64_t memsize = 0;
        size_t len = sizeof(memsize);
        if (sysctlbyname("hw.memsize", &memsize, &len, NULL, 0) == 0 && memsize > 0) {
            total = (uint64_t)memsize;
        } else {
            total = (uint64_t)[NSProcessInfo processInfo].physicalMemory;
        }
    });
    return total;
}

static uint64_t PulsePageSize(void) {
    static uint64_t pageSize = 0;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        vm_size_t size = 0;
        host_page_size(PulseHostPort(), &size);
        pageSize = size ? (uint64_t)size : 16384;
    });
    return pageSize;
}

static uint16_t PulseICMPChecksum(const uint8_t *data, size_t len) {
    uint32_t sum = 0;
    for (size_t i = 0; i + 1 < len; i += 2) {
        sum += (uint32_t)((data[i] << 8) | data[i + 1]);
    }
    if (len & 1) {
        sum += (uint32_t)(data[len - 1] << 8);
    }
    while (sum >> 16) {
        sum = (sum & 0xFFFF) + (sum >> 16);
    }
    return (uint16_t)(~sum);
}

static void PulseFillTarget(struct sockaddr_in *addr, uint16_t port) {
    memset(addr, 0, sizeof(*addr));
    addr->sin_len = sizeof(*addr);
    addr->sin_family = AF_INET;
    addr->sin_port = htons(port);
    inet_pton(AF_INET, "1.1.1.1", &addr->sin_addr);
}

// Unprivileged ICMP echo (SOCK_DGRAM / IPPROTO_ICMP). Returns RTT in ms, -1 on timeout, -2 if unsupported.
// Runs only on the dedicated ping queue and uses poll() with a hard timeout, so it can never block anything else.
static double PulseICMPPing(uint16_t sequence) {
    int fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP);
    if (fd < 0) {
        return -2.0;
    }
    struct sockaddr_in addr;
    PulseFillTarget(&addr, 0);

    uint8_t packet[16];
    memset(packet, 0, sizeof(packet));
    packet[0] = 8;                                   // echo request
    packet[4] = (uint8_t)((getpid() >> 8) & 0xFF);   // identifier (kernel may rewrite it)
    packet[5] = (uint8_t)(getpid() & 0xFF);
    packet[6] = (uint8_t)(sequence >> 8);
    packet[7] = (uint8_t)(sequence & 0xFF);
    uint16_t checksum = PulseICMPChecksum(packet, sizeof(packet));
    packet[2] = (uint8_t)(checksum >> 8);
    packet[3] = (uint8_t)(checksum & 0xFF);

    CFTimeInterval start = CACurrentMediaTime();
    if (sendto(fd, packet, sizeof(packet), 0, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        int err = errno;
        close(fd);
        return (err == EPERM || err == EACCES || err == EPROTONOSUPPORT) ? -2.0 : -1.0;
    }

    double result = -1.0;
    for (;;) {
        double elapsed = (CACurrentMediaTime() - start) * 1000.0;
        int remaining = (int)(kPulsePingTimeoutMs - elapsed);
        if (remaining <= 0) {
            break;
        }
        struct pollfd pfd = { .fd = fd, .events = POLLIN, .revents = 0 };
        if (poll(&pfd, 1, remaining) <= 0) {
            break;
        }
        uint8_t buffer[128];
        ssize_t n = recv(fd, buffer, sizeof(buffer), 0);
        if (n <= 0) {
            break;
        }
        size_t offset = 0;
        if ((buffer[0] >> 4) == 4) {                 // IPv4 header is included on Darwin
            offset = (size_t)(buffer[0] & 0x0F) * 4;
        }
        if ((size_t)n < offset + 8) {
            continue;
        }
        if (buffer[offset] == 0) {                   // echo reply
            uint16_t replySeq = (uint16_t)((buffer[offset + 6] << 8) | buffer[offset + 7]);
            if (replySeq == sequence) {
                result = (CACurrentMediaTime() - start) * 1000.0;
                break;
            }
        }
    }
    close(fd);
    return result;
}

// Fallback when ICMP sockets are not permitted: time a non-blocking TCP handshake. Returns ms or -1.
static double PulseTCPConnectRTT(void) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        return -1.0;
    }
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
    int flags = fcntl(fd, F_GETFL, 0);
    fcntl(fd, F_SETFL, flags | O_NONBLOCK);

    struct sockaddr_in addr;
    PulseFillTarget(&addr, 443);

    double result = -1.0;
    CFTimeInterval start = CACurrentMediaTime();
    int rc = connect(fd, (struct sockaddr *)&addr, sizeof(addr));
    if (rc == 0) {
        result = (CACurrentMediaTime() - start) * 1000.0;
    } else if (errno == EINPROGRESS) {
        struct pollfd pfd = { .fd = fd, .events = POLLOUT, .revents = 0 };
        if (poll(&pfd, 1, kPulsePingTimeoutMs) > 0) {
            int err = 0;
            socklen_t len = sizeof(err);
            if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len) == 0 && err == 0) {
                result = (CACurrentMediaTime() - start) * 1000.0;
            }
        }
    }
    close(fd);
    return result;
}

#pragma mark - Class extension

typedef struct {
    uint32_t index;
    uint32_t inBytes;
    uint32_t outBytes;
} PulseIfaceCounters;

@interface PulseMetrics () {
    dispatch_queue_t _workQueue;
    dispatch_queue_t _pingQueue;
    dispatch_source_t _timer;                      // work queue only
    CADisplayLink *_displayLink;                   // main thread only
    id _linkProxy;                                 // main thread only

    atomic_bool _running;
    atomic_uint _generation;
    atomic_uint _activeMask;

    // --- frame ring, shared between main (writer) and work queue (reader), guarded by _frameLock
    os_unfair_lock _frameLock;
    double _ringMs[kPulseFrameRingCapacity];
    CFTimeInterval _ringTs[kPulseFrameRingCapacity];
    uint32_t _ringWrite;
    double _accumMs;
    uint32_t _accumCount;
    CFTimeInterval _lastLinkTimestamp;

    // --- everything below is touched ONLY on the work queue
    NSUInteger _tickCounter;
    double _lowScratch[kPulseFrameRingCapacity];
    BOOL _hasFrameSample;
    double _currentFPS;
    double _currentFrameMs;
    double _fps1Low, _fps01Low;
    BOOL _fps1LowValid, _fps01LowValid;

    uint32_t _prevCPU[CPU_STATE_MAX * kPulseMaxCPUs];
    natural_t _prevCPUCount;
    BOOL _hasPrevCPU;
    double _cpuPercent;
    BOOL _cpuValid;

    double _ramPercent;
    BOOL _ramValid;

    double _tempCelsius;
    BOOL _tempValid;
    double _lastValidTemp;
    BOOL _tempHasValid;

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
    _Atomic NSUInteger _temperatureSensorCount;

    PulseIfaceCounters _netPrev[kPulseMaxInterfaces];
    NSUInteger _netPrevCount;
    CFTimeInterval _netPrevTime;
    BOOL _netHasPrev;
    double _netDownBps, _netUpBps;
    BOOL _netValid;
    PulseNetworkStatus _netStatus;

    // battery: written on main (UIDevice notification) or work queue (IOPS fallback), read on work queue
    atomic_int _batteryTenths;                     // percent * 10, -1 = unknown
    BOOL _batteryWasMonitored;

    // ping: written on ping queue, read on work queue
    atomic_int _pingTenths;                        // ms * 10, -1 = unknown
    atomic_bool _pingInFlight;
    BOOL _pingUseTCP;
    uint16_t _pingSequence;
}
- (void)_handleDisplayLink:(CADisplayLink *)link;
@end

// CADisplayLink retains its target; a weak proxy avoids a PulseMetrics <-> CADisplayLink retain cycle.
@interface PulseLinkProxy : NSObject
@property (nonatomic, weak) PulseMetrics *owner;
- (void)handle:(CADisplayLink *)link;
@end

@implementation PulseLinkProxy
- (void)handle:(CADisplayLink *)link {
    [self.owner _handleDisplayLink:link];
}
@end

#pragma mark - PulseMetrics

@implementation PulseMetrics

- (instancetype)init {
    self = [super init];
    if (self) {
        dispatch_queue_attr_t utility = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0);
        _workQueue = dispatch_queue_create("com.astro.pulse.metrics", utility);
        _pingQueue = dispatch_queue_create("com.astro.pulse.ping", utility);
        _frameLock = OS_UNFAIR_LOCK_INIT;
        atomic_init(&_running, false);
        atomic_init(&_generation, 0);
        atomic_init(&_activeMask, 0);
        atomic_init(&_temperatureSensorCount, 0);
        atomic_init(&_batteryTenths, -1);
        atomic_init(&_pingTenths, -1);
        atomic_init(&_pingInFlight, false);
        _hidClient = NULL;
        _tempServices = NULL;
        _netStatus = PulseNetworkStatusOffline;
        _pingSequence = (uint16_t)(arc4random() & 0x7FFF);
    }
    return self;
}

- (void)dealloc {
    [self stop];
    if (_timer) {                                   // no block can still reference self here
        dispatch_source_cancel(_timer);
        _timer = nil;
    }
    if (_tempServices) {
        CFRelease(_tempServices);
        _tempServices = NULL;
    }
    if (_hidClient) {
        CFRelease((CFTypeRef)_hidClient);
        _hidClient = NULL;
    }
}

- (dispatch_queue_t)workQueue {
    return _workQueue;
}

- (BOOL)isRunning {
    return atomic_load(&_running);
}

- (NSUInteger)temperatureSensorCount {
    return atomic_load(&_temperatureSensorCount);
}

- (void)setActiveMetrics:(const BOOL *)active {
    uint32_t mask = 0;
    if (active) {
        for (NSUInteger i = 0; i < PulseMetricCount; i++) {
            if (active[i]) {
                mask |= PULSE_BIT(i);
            }
        }
    }
    atomic_store(&_activeMask, mask);
}

#pragma mark Lifecycle (main thread)

- (void)start {
    if (atomic_load(&_running)) {
        return;
    }
    atomic_store(&_running, true);
    unsigned generation = atomic_fetch_add(&_generation, 1) + 1;

    os_unfair_lock_lock(&_frameLock);
    memset(_ringMs, 0, sizeof(_ringMs));
    memset(_ringTs, 0, sizeof(_ringTs));
    _ringWrite = 0;
    _accumMs = 0.0;
    _accumCount = 0;
    _lastLinkTimestamp = 0.0;
    os_unfair_lock_unlock(&_frameLock);

    // Battery: UIDevice is a main-thread API. Read it here once, then follow its notification.
    UIDevice *device = [UIDevice currentDevice];
    _batteryWasMonitored = device.batteryMonitoringEnabled;
    if (!_batteryWasMonitored) {
        device.batteryMonitoringEnabled = YES;
    }
    [self _updateBatteryFromDevice];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(_batteryChanged:)
                                                 name:UIDeviceBatteryLevelDidChangeNotification
                                               object:nil];

    PulseLinkProxy *proxy = [[PulseLinkProxy alloc] init];
    proxy.owner = self;
    _linkProxy = proxy;
    _displayLink = [CADisplayLink displayLinkWithTarget:proxy selector:@selector(handle:)];
    if (@available(iOS 15.0, *)) {
        _displayLink.preferredFrameRateRange = CAFrameRateRangeMake(15.0, 120.0, 60.0);
    }
    [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];

    __weak typeof(self) weakSelf = self;
    dispatch_async(_workQueue, ^{
        [weakSelf _beginOnWorkQueueWithGeneration:generation];
    });
}

- (void)stop {
    if (!atomic_exchange(&_running, false)) {
        return;
    }
    atomic_fetch_add(&_generation, 1);

    [_displayLink invalidate];
    _displayLink = nil;
    _linkProxy = nil;

    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:UIDeviceBatteryLevelDidChangeNotification
                                                  object:nil];
    if (!_batteryWasMonitored) {                    // restore whatever the host app had
        [UIDevice currentDevice].batteryMonitoringEnabled = NO;
    }

    __weak typeof(self) weakSelf = self;
    dispatch_async(_workQueue, ^{
        PulseMetrics *strongSelf = weakSelf;
        if (strongSelf && strongSelf->_timer) {
            dispatch_source_cancel(strongSelf->_timer);
            strongSelf->_timer = nil;
        }
    });
}

- (void)_beginOnWorkQueueWithGeneration:(unsigned)generation {
    if (generation != atomic_load(&_generation) || !atomic_load(&_running)) {
        return;
    }
    if (_timer) {
        dispatch_source_cancel(_timer);
        _timer = nil;
    }
    _tickCounter = 0;
    _hasFrameSample = NO;
    _hasPrevCPU = NO;
    _prevCPUCount = 0;
    _cpuValid = NO;
    _ramValid = NO;
    _tempValid = NO;
    _fps1LowValid = NO;
    _fps01LowValid = NO;
    _netHasPrev = NO;
    _netValid = NO;
    _netPrevCount = 0;
    atomic_store(&_pingTenths, -1);

    uint64_t interval = (uint64_t)(kPulseTickInterval * NSEC_PER_SEC);
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _workQueue);
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(interval / 2)), interval, interval / 5);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(timer, ^{
        [weakSelf _tick];
    });
    _timer = timer;
    dispatch_resume(timer);
}

#pragma mark Frame timing (main thread, a few instructions)

- (void)_handleDisplayLink:(CADisplayLink *)link {
    CFTimeInterval timestamp = link.timestamp;
    if (timestamp <= 0.0) {
        timestamp = CACurrentMediaTime();
    }
    os_unfair_lock_lock(&_frameLock);
    if (_lastLinkTimestamp > 0.0) {
        double deltaMs = (timestamp - _lastLinkTimestamp) * 1000.0;
        if (deltaMs > 0.1 && deltaMs < 1000.0) {
            uint32_t index = _ringWrite & (kPulseFrameRingCapacity - 1);
            _ringMs[index] = deltaMs;
            _ringTs[index] = timestamp;
            _ringWrite = index + 1;
            _accumMs += deltaMs;
            _accumCount++;
        }
    }
    _lastLinkTimestamp = timestamp;
    os_unfair_lock_unlock(&_frameLock);
}

#pragma mark Battery

- (void)_updateBatteryFromDevice {
    float level = [UIDevice currentDevice].batteryLevel;
    if (level >= 0.0f && level <= 1.0f) {
        atomic_store(&_batteryTenths, (int)lrintf(level * 1000.0f));
    }
}

- (void)_batteryChanged:(NSNotification *)note {
    (void)note;
    [self _updateBatteryFromDevice];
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
            CFTypeRef source = CFArrayGetValueAtIndex(list, i);
            CFDictionaryRef description = IOPSGetPowerSourceDescription(blob, source);
            if (!description) {
                continue;
            }
            NSDictionary *dictionary = (__bridge NSDictionary *)description;
            NSNumber *current = dictionary[@(kIOPSCurrentCapacityKey)];
            NSNumber *maximum = dictionary[@(kIOPSMaxCapacityKey)];
            if ([current isKindOfClass:[NSNumber class]] && [maximum isKindOfClass:[NSNumber class]] && maximum.doubleValue > 0.0) {
                result = current.doubleValue / maximum.doubleValue * 100.0;
                break;
            }
        }
        CFRelease(list);
    }
    CFRelease(blob);
    return result;
}

#pragma mark Temperature (IOHID)

- (void)_loadHIDFunctions {
    if (_hidFunctionsLoaded) {
        return;
    }
    _hidFunctionsLoaded = YES;
    void *handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY | RTLD_LOCAL);
    void *(^lookup)(const char *) = ^void *(const char *name) {
        void *symbol = dlsym(RTLD_DEFAULT, name);
        if (!symbol && handle) {
            symbol = dlsym(handle, name);
        }
        return symbol;
    };
    _hidCreate = (PulseHIDCreateFn)lookup("IOHIDEventSystemClientCreate");
    _hidSetMatching = (PulseHIDSetMatchingFn)lookup("IOHIDEventSystemClientSetMatching");
    _hidCopyServices = (PulseHIDCopyServicesFn)lookup("IOHIDEventSystemClientCopyServices");
    _hidCopyEvent = (PulseHIDCopyEventFn)lookup("IOHIDServiceClientCopyEvent");
    _hidGetFloat = (PulseHIDGetFloatFn)lookup("IOHIDEventGetFloatValue");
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
    [self _loadHIDFunctions];
    if (!_hidCreate || !_hidCopyServices || !_hidCopyEvent || !_hidGetFloat) {
        return;
    }
    PulseIOHIDEventSystemClientRef client = _hidCreate(kCFAllocatorDefault);
    if (!client) {
        return;
    }
    _hidClient = client;
    if (_hidSetMatching) {
        NSDictionary *matching = @{@"PrimaryUsagePage": @(0xff00), @"PrimaryUsage": @(0x0005)};
        _hidSetMatching(_hidClient, (__bridge CFDictionaryRef)matching);
    }
}

- (void)_refreshTempServicesIfNeeded {
    CFTimeInterval now = CACurrentMediaTime();
    if (_tempServices && (now - _tempServicesTimestamp) < 30.0) {
        return;
    }
    [self _ensureHIDClient];
    if (!_hidClient || !_hidCopyServices) {
        return;
    }
    if (_tempServices) {
        CFRelease(_tempServices);
        _tempServices = NULL;
    }
    _tempServicesTimestamp = now;

    CFArrayRef services = _hidCopyServices(_hidClient);
    if (services && CFArrayGetCount(services) == 0) {
        CFRelease(services);
        services = NULL;
    }
    if (!services && _hidSetMatching) {
        NSDictionary *fallback = @{@"PrimaryUsagePage": @(0xff00)};
        _hidSetMatching(_hidClient, (__bridge CFDictionaryRef)fallback);
        services = _hidCopyServices(_hidClient);
        if (services && CFArrayGetCount(services) == 0) {
            CFRelease(services);
            services = NULL;
        }
        if (services) {
            NSDictionary *restore = @{@"PrimaryUsagePage": @(0xff00), @"PrimaryUsage": @(0x0005)};
            _hidSetMatching(_hidClient, (__bridge CFDictionaryRef)restore);
        }
    }
    _tempServices = services;
}

- (void)_sampleTemperature {
    [self _refreshTempServicesIfNeeded];
    double average = NAN;
    NSUInteger validCount = 0;
    if (_hidClient && _tempServices && _hidCopyEvent && _hidGetFloat) {
        CFIndex count = CFArrayGetCount(_tempServices);
        double sum = 0.0;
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
            average = sum / (double)validCount;
        }
    }
    atomic_store(&_temperatureSensorCount, validCount);
    if (isfinite(average)) {
        _lastValidTemp = average;
        _tempHasValid = YES;
    }
    if (_tempHasValid) {
        _tempCelsius = _lastValidTemp;
        _tempValid = YES;
    } else {
        _tempCelsius = 0.0;
        _tempValid = NO;
    }
}

#pragma mark CPU / RAM

- (void)_sampleCPUUsage {
    natural_t numCPUs = 0;
    processor_info_array_t cpuInfo = NULL;
    mach_msg_type_number_t cpuInfoCount = 0;
    kern_return_t kr = host_processor_info(PulseHostPort(), PROCESSOR_CPU_LOAD_INFO, &numCPUs, &cpuInfo, &cpuInfoCount);
    if (kr != KERN_SUCCESS || !cpuInfo || numCPUs == 0) {
        return;
    }
    natural_t usable = numCPUs > kPulseMaxCPUs ? kPulseMaxCPUs : numCPUs;

    if (_hasPrevCPU && _prevCPUCount == usable) {
        uint64_t busy = 0;
        uint64_t total = 0;
        for (natural_t i = 0; i < usable; i++) {
            const integer_t *cpu = &cpuInfo[i * CPU_STATE_MAX];
            const uint32_t *prev = &_prevCPU[i * CPU_STATE_MAX];
            uint64_t dUser = (uint32_t)((uint32_t)cpu[CPU_STATE_USER] - prev[CPU_STATE_USER]);
            uint64_t dSystem = (uint32_t)((uint32_t)cpu[CPU_STATE_SYSTEM] - prev[CPU_STATE_SYSTEM]);
            uint64_t dNice = (uint32_t)((uint32_t)cpu[CPU_STATE_NICE] - prev[CPU_STATE_NICE]);
            uint64_t dIdle = (uint32_t)((uint32_t)cpu[CPU_STATE_IDLE] - prev[CPU_STATE_IDLE]);
            busy += dUser + dSystem + dNice;
            total += dUser + dSystem + dNice + dIdle;
        }
        if (total > 0) {
            double pct = (double)busy * 100.0 / (double)total;
            _cpuPercent = fmin(fmax(pct, 0.0), 100.0);
            _cpuValid = YES;
        }
    }
    for (natural_t i = 0; i < usable; i++) {
        for (int state = 0; state < CPU_STATE_MAX; state++) {
            _prevCPU[i * CPU_STATE_MAX + state] = (uint32_t)cpuInfo[i * CPU_STATE_MAX + state];
        }
    }
    _prevCPUCount = usable;
    _hasPrevCPU = YES;

    vm_deallocate(mach_task_self(), (vm_address_t)cpuInfo, cpuInfoCount * sizeof(integer_t));
}

- (void)_sampleRAMUsage {
    vm_statistics64_data_t vmStats;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    if (host_statistics64(PulseHostPort(), HOST_VM_INFO64, (host_info64_t)&vmStats, &count) != KERN_SUCCESS) {
        return;
    }
    uint64_t total = PulseTotalMemoryBytes();
    if (total == 0) {
        return;
    }
    uint64_t usedPages = (uint64_t)vmStats.active_count + (uint64_t)vmStats.wire_count + (uint64_t)vmStats.compressor_page_count;
    uint64_t usedBytes = usedPages * PulsePageSize();
    if (usedBytes > total) {
        usedBytes = total;
    }
    _ramPercent = (double)usedBytes * 100.0 / (double)total;
    _ramValid = YES;
}

#pragma mark Network (getifaddrs)

- (void)_sampleNetwork {
    struct ifaddrs *list = NULL;
    if (getifaddrs(&list) != 0 || !list) {
        return;
    }
    PulseIfaceCounters current[kPulseMaxInterfaces];
    NSUInteger currentCount = 0;
    BOOL hasWiFi = NO;
    BOOL hasCell = NO;

    for (struct ifaddrs *ifa = list; ifa != NULL; ifa = ifa->ifa_next) {
        if (!ifa->ifa_name || !ifa->ifa_addr) {
            continue;
        }
        BOOL isWiFi = (strncmp(ifa->ifa_name, "en", 2) == 0);
        BOOL isCell = (strncmp(ifa->ifa_name, "pdp_ip", 6) == 0);
        if (!isWiFi && !isCell) {
            continue;
        }
        if ((ifa->ifa_flags & (IFF_UP | IFF_RUNNING)) != (IFF_UP | IFF_RUNNING)) {
            continue;
        }
        sa_family_t family = ifa->ifa_addr->sa_family;
        if (family == AF_LINK) {
            if (ifa->ifa_data && currentCount < kPulseMaxInterfaces) {
                const struct if_data *data = (const struct if_data *)ifa->ifa_data;
                const struct sockaddr_dl *dl = (const struct sockaddr_dl *)ifa->ifa_addr;
                current[currentCount].index = dl->sdl_index;
                current[currentCount].inBytes = data->ifi_ibytes;
                current[currentCount].outBytes = data->ifi_obytes;
                currentCount++;
            }
        } else if (family == AF_INET) {
            const struct sockaddr_in *sin = (const struct sockaddr_in *)ifa->ifa_addr;
            uint32_t host = ntohl(sin->sin_addr.s_addr);
            BOOL linkLocal = ((host & 0xFFFF0000u) == 0xA9FE0000u);   // 169.254.x.x
            if (!linkLocal) {
                if (isWiFi) hasWiFi = YES;
                if (isCell) hasCell = YES;
            }
        } else if (family == AF_INET6 && isCell) {
            hasCell = YES;
        }
    }
    freeifaddrs(list);                              // never leaked, every path above falls through to here

    _netStatus = hasWiFi ? PulseNetworkStatusWiFi : (hasCell ? PulseNetworkStatusCellular : PulseNetworkStatusOffline);

    CFTimeInterval now = CACurrentMediaTime();
    if (_netHasPrev) {
        double dt = now - _netPrevTime;
        if (dt > 0.05) {
            uint64_t inDelta = 0;
            uint64_t outDelta = 0;
            for (NSUInteger i = 0; i < currentCount; i++) {
                for (NSUInteger j = 0; j < _netPrevCount; j++) {
                    if (_netPrev[j].index != current[i].index) {
                        continue;
                    }
                    // if_data counters are 32-bit: modular subtraction handles a genuine wrap, a reset gives 0.
                    uint32_t dIn = current[i].inBytes - _netPrev[j].inBytes;
                    uint32_t dOut = current[i].outBytes - _netPrev[j].outBytes;
                    if (current[i].inBytes < _netPrev[j].inBytes && _netPrev[j].inBytes < 0xC0000000u) dIn = 0;
                    if (current[i].outBytes < _netPrev[j].outBytes && _netPrev[j].outBytes < 0xC0000000u) dOut = 0;
                    inDelta += dIn;
                    outDelta += dOut;
                    break;
                }
            }
            _netDownBps = (double)inDelta / dt;
            _netUpBps = (double)outDelta / dt;
            _netValid = YES;
        }
    }
    memcpy(_netPrev, current, sizeof(PulseIfaceCounters) * currentCount);
    _netPrevCount = currentCount;
    _netPrevTime = now;
    _netHasPrev = YES;
}

- (void)_schedulePingIfNeeded {
    if (atomic_exchange(&_pingInFlight, true)) {
        return;
    }
    uint16_t sequence = ++_pingSequence;
    BOOL useTCP = _pingUseTCP;
    __weak typeof(self) weakSelf = self;
    dispatch_async(_pingQueue, ^{
        double rtt = useTCP ? PulseTCPConnectRTT() : PulseICMPPing(sequence);
        BOOL switchToTCP = NO;
        if (!useTCP && rtt <= -1.5) {               // ICMP sockets unavailable: try TCP once right away
            rtt = PulseTCPConnectRTT();
            switchToTCP = YES;
        }
        PulseMetrics *strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        atomic_store(&strongSelf->_pingTenths, rtt >= 0.0 ? (int)lrint(rtt * 10.0) : -1);
        if (switchToTCP) {
            dispatch_async(strongSelf->_workQueue, ^{
                [strongSelf _markTCPFallback];
            });
        }
        atomic_store(&strongSelf->_pingInFlight, false);
    });
}

- (void)_markTCPFallback {
    _pingUseTCP = YES;
}

#pragma mark Percentiles

- (void)_computeLowStats {
    CFTimeInterval now = CACurrentMediaTime();
    NSUInteger count = 0;
    os_unfair_lock_lock(&_frameLock);
    for (NSUInteger i = 0; i < kPulseFrameRingCapacity; i++) {
        CFTimeInterval timestamp = _ringTs[i];
        if (timestamp > 0.0 && (now - timestamp) <= kPulseFrameWindowSeconds) {
            _lowScratch[count++] = _ringMs[i];
        }
    }
    os_unfair_lock_unlock(&_frameLock);

    if (count == 0) {
        _fps1LowValid = NO;
        _fps01LowValid = NO;
        return;
    }
    qsort(_lowScratch, count, sizeof(double), PulseCompareFrameDesc);

    NSUInteger count1 = (NSUInteger)ceil((double)count * 0.01);
    count1 = MIN(MAX(count1, (NSUInteger)1), count);
    double sum1 = 0.0;
    for (NSUInteger i = 0; i < count1; i++) sum1 += _lowScratch[i];
    double avg1 = sum1 / (double)count1;
    _fps1Low = avg1 > 0.0 ? 1000.0 / avg1 : 0.0;
    _fps1LowValid = YES;

    NSUInteger count01 = (NSUInteger)ceil((double)count * 0.001);
    count01 = MIN(MAX(count01, (NSUInteger)1), count);
    double sum01 = 0.0;
    for (NSUInteger i = 0; i < count01; i++) sum01 += _lowScratch[i];
    double avg01 = sum01 / (double)count01;
    _fps01Low = avg01 > 0.0 ? 1000.0 / avg01 : 0.0;
    _fps01LowValid = YES;
}

#pragma mark Tick (work queue)

- (void)_tick {
    if (!atomic_load(&_running)) {
        return;
    }
    const uint32_t active = atomic_load(&_activeMask);
    const NSUInteger tick = _tickCounter++;

    // --- frame timing
    os_unfair_lock_lock(&_frameLock);
    if (_accumCount > 0 && _accumMs > 0.0) {
        _currentFrameMs = _accumMs / (double)_accumCount;
        _currentFPS = (double)_accumCount * 1000.0 / _accumMs;
        _hasFrameSample = YES;
    }
    _accumMs = 0.0;
    _accumCount = 0;
    os_unfair_lock_unlock(&_frameLock);

    if ((active & (PULSE_BIT(PulseMetricFPS1Low) | PULSE_BIT(PulseMetricFPS01Low))) && (tick % kPulseLowDivider) == 0) {
        [self _computeLowStats];
    }

    // --- CPU / RAM
    if (active & PULSE_BIT(PulseMetricCPU)) {
        if ((tick % kPulseCPURAMDivider) == 0) [self _sampleCPUUsage];
    } else {
        _hasPrevCPU = NO;
        _cpuValid = NO;
    }
    if ((active & PULSE_BIT(PulseMetricRAM)) && (tick % kPulseCPURAMDivider) == 0) {
        [self _sampleRAMUsage];
    }

    // --- temperature
    if ((active & PULSE_BIT(PulseMetricTemp)) && (tick % kPulseTempDivider) == 0) {
        [self _sampleTemperature];
    }

    // --- network
    BOOL wantNet = (active & (PULSE_BIT(PulseMetricNetDown) | PULSE_BIT(PulseMetricNetUp) | PULSE_BIT(PulseMetricPing))) != 0;
    if (wantNet) {
        if ((tick % kPulseNetDivider) == 0) [self _sampleNetwork];
    } else {
        _netHasPrev = NO;
        _netValid = NO;
    }

    // --- ping (own queue, hard 1 s timeout, nothing waits for it)
    if (active & PULSE_BIT(PulseMetricPing)) {
        if ((tick % kPulsePingDivider) == 0) {
            if (_netStatus == PulseNetworkStatusOffline) {
                atomic_store(&_pingTenths, -1);
            } else {
                [self _schedulePingIfNeeded];
            }
        }
    }

    // --- battery fallback (only when UIDevice reports "unknown")
    if ((active & PULSE_BIT(PulseMetricBattery)) && atomic_load(&_batteryTenths) < 0 && (tick % kPulseBatteryFallbackDivider) == 0) {
        double pct = [self _readBatteryFromIOPS];
        if (isfinite(pct)) {
            atomic_store(&_batteryTenths, (int)lrint(fmin(fmax(pct, 0.0), 100.0) * 10.0));
        }
    }

    // --- publish
    double values[PulseMetricCount];
    BOOL valid[PulseMetricCount];
    memset(values, 0, sizeof(values));
    memset(valid, 0, sizeof(valid));

    values[PulseMetricFPS] = _currentFPS;                valid[PulseMetricFPS] = _hasFrameSample;
    values[PulseMetricFrameTime] = _currentFrameMs;      valid[PulseMetricFrameTime] = _hasFrameSample;
    values[PulseMetricFPS1Low] = _fps1Low;               valid[PulseMetricFPS1Low] = _fps1LowValid;
    values[PulseMetricFPS01Low] = _fps01Low;             valid[PulseMetricFPS01Low] = _fps01LowValid;
    values[PulseMetricCPU] = _cpuPercent;                valid[PulseMetricCPU] = _cpuValid;
    values[PulseMetricRAM] = _ramPercent;                valid[PulseMetricRAM] = _ramValid;
    values[PulseMetricTemp] = _tempCelsius;              valid[PulseMetricTemp] = _tempValid;
    values[PulseMetricNetDown] = _netDownBps;            valid[PulseMetricNetDown] = _netValid;
    values[PulseMetricNetUp] = _netUpBps;                valid[PulseMetricNetUp] = _netValid;
    int battery = atomic_load(&_batteryTenths);
    values[PulseMetricBattery] = battery >= 0 ? battery / 10.0 : 0.0;
    valid[PulseMetricBattery] = battery >= 0;
    int ping = atomic_load(&_pingTenths);
    values[PulseMetricPing] = ping >= 0 ? ping / 10.0 : 0.0;
    valid[PulseMetricPing] = ping >= 0;

    id<PulseMetricsDelegate> delegate = self.delegate;
    if (delegate) {
        [delegate pulseMetrics:self didUpdateValues:values valid:valid networkStatus:_netStatus];
    }
}

@end
