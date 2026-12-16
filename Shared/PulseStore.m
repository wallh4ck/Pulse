#import "PulseStore.h"
#import <CoreFoundation/CoreFoundation.h>

NSString *const PulsePreferencesDomain = @"com.astro.pulse";
NSString *const PulseReloadNotification = @"com.astro.pulse/ReloadPrefs";

static NSDictionary<NSString *, id> *PulseDefaults(void) {
    static NSDictionary *defaults;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        defaults = @{
            @"enabled": @YES,
            @"overlayScale": @1.0,
            @"cliMode": @NO,
            @"overlayPosition": @"top_left",
            @"customX": @(-1.0),
            @"customY": @(-1.0),
            @"showFPS": @YES, @"graphFPS": @NO,
            @"showFrametime": @YES, @"graphFrametime": @NO,
            @"show1PercentLow": @YES, @"graph1PercentLow": @NO,
            @"show01PercentLow": @YES, @"graph01PercentLow": @NO,
            @"showCPU": @YES, @"graphCPU": @NO,
            @"showRAM": @YES, @"graphRAM": @NO,
            @"showNetwork": @YES, @"graphNetwork": @NO,
            @"showBattery": @YES, @"graphBattery": @NO,
            @"showCPUTemp": @YES, @"graphCPUTemp": @NO
        };
    });
    return defaults;
}

static NSArray<NSString *> *PulsePreferencePaths(void) {
    static NSArray<NSString *> *paths;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        paths = @[
            @"/var/jb/var/mobile/Library/Preferences/com.astro.pulse.plist",
            @"/var/mobile/Library/Preferences/com.astro.pulse.plist"
        ];
    });
    return paths;
}

static void PulseWriteValuesToDisk(NSDictionary<NSString *, id> *newValues) {
    static dispatch_queue_t writeQueue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        writeQueue = dispatch_queue_create("com.astro.pulse.preferences-write", DISPATCH_QUEUE_SERIAL);
    });
    dispatch_sync(writeQueue, ^{
        NSArray<NSString *> *paths = PulsePreferencePaths();
        NSString *path = paths.firstObject;
        NSFileManager *fileManager = NSFileManager.defaultManager;
        BOOL isDirectory = NO;
        const BOOL rootlessDirectoryExists = [fileManager
            fileExistsAtPath:@"/var/jb/var/mobile/Library/Preferences" isDirectory:&isDirectory];
        if (![fileManager fileExistsAtPath:path] && !(rootlessDirectoryExists && isDirectory)) {
            path = paths.lastObject;
        }
        NSMutableDictionary *diskValues = [[NSDictionary dictionaryWithContentsOfFile:path] mutableCopy] ?:
                                          [NSMutableDictionary dictionary];
        [diskValues addEntriesFromDictionary:newValues];
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:diskValues
            format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
        [data writeToFile:path options:NSDataWritingAtomic error:NULL];
    });
}

@interface PulseStore ()
@property (atomic, copy, readwrite) NSDictionary<NSString *, id> *preferences;
@end

@implementation PulseStore

+ (instancetype)sharedStore {
    static PulseStore *store;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        store = [[self alloc] init];
    });
    return store;
}

+ (void)postReloadNotification {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)PulseReloadNotification,
                                         NULL, NULL, true);
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _preferences = PulseDefaults();
        [self reload];
    }
    return self;
}

- (void)reload {
    NSMutableDictionary *values = [PulseDefaults() mutableCopy];
    CFStringRef domain = (__bridge CFStringRef)PulsePreferencesDomain;
    CFPreferencesAppSynchronize(domain);
    CFDictionaryRef saved = CFPreferencesCopyMultiple(NULL, domain,
        kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (saved) {
        [values addEntriesFromDictionary:CFBridgingRelease(saved)];
    }

    // Direct disk values are authoritative and bypass any delayed cfprefsd delivery.
    for (NSString *path in PulsePreferencePaths()) {
        NSDictionary *diskValues = [NSDictionary dictionaryWithContentsOfFile:path];
        if ([diskValues isKindOfClass:NSDictionary.class]) {
            [values addEntriesFromDictionary:diskValues];
            break;
        }
    }
    self.preferences = values;
}

+ (void)writeValue:(id)value forKey:(NSString *)key {
    if (!key || !value) {
        return;
    }
    CFStringRef domain = (__bridge CFStringRef)PulsePreferencesDomain;
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, domain);
    CFPreferencesAppSynchronize(domain);
    PulseWriteValuesToDisk(@{key: value});
}

- (void)saveCustomX:(double)x y:(double)y {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        CFStringRef domain = (__bridge CFStringRef)PulsePreferencesDomain;
        CFPreferencesSetAppValue(CFSTR("customX"), (__bridge CFNumberRef)@(x), domain);
        CFPreferencesSetAppValue(CFSTR("customY"), (__bridge CFNumberRef)@(y), domain);
        CFPreferencesAppSynchronize(domain);
        PulseWriteValuesToDisk(@{@"customX": @(x), @"customY": @(y)});
        // Deliberately no reload notification: in-memory coordinates remain authoritative.
    });
}

@end
