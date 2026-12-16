#import "PulseStore.h"
#import <rootless.h>
#import <CoreFoundation/CoreFoundation.h>
#import <dispatch/dispatch.h>

NSString * const kPulsePrefsChangedNotification = @"com.astro.pulse.settings.changed";

static NSDictionary *PulseDefaultSettingsInternal(void) {
    static NSDictionary *defaults = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        defaults = @{
            @"enabled": @YES,
            @"theme": @"auto",
            @"position": @"topLeft",
            @"customX": @0.5,
            @"customY": @0.5,
            @"scale": @1.0,
            @"showFPS": @YES,
            @"graphFPS": @YES,
            @"showTemp": @YES,
            @"graphTemp": @YES,
            @"showRAM": @YES,
            @"graphRAM": @YES,
            @"showCPU": @YES,
            @"graphCPU": @YES,
            @"showFrameTime": @YES,
            @"graphFrameTime": @YES,
            @"showFPS1Low": @YES,
            @"graphFPS1Low": @YES,
            @"showFPS01Low": @YES,
            @"graphFPS01Low": @YES,
            @"showBattery": @YES,
            @"graphBattery": @YES,
            @"showNetDown": @YES,
            @"graphNetDown": @NO,
            @"showNetUp": @YES,
            @"graphNetUp": @NO,
            @"showPing": @YES,
            @"graphPing": @NO,
        };
    });
    return defaults;
}

NSDictionary *PulseDefaultSettings(void) {
    return PulseDefaultSettingsInternal();
}

// NOTE: /var/mobile is NOT part of the rootless prefix. Wrapping this path in ROOT_PATH_NS() made the
// tweak read/write /var/jb/var/mobile/... while Preferences UI wrote to the real domain, so settings
// (including the net_graph theme) were never applied. Always use the plain data-partition path.
static NSString * const kPulsePreferencesPlist = @"/var/mobile/Library/Preferences/com.astro.pulse.plist";
static NSString * const kPulseLegacyPreferencesPlist = @"/var/jb/var/mobile/Library/Preferences/com.astro.pulse.plist";

NSString *PulsePreferencesPath(void) {
    return kPulsePreferencesPlist;
}

static void PulseSettingsChangedCallback(CFNotificationCenterRef center,
                                         void *observer,
                                         CFStringRef name,
                                         const void *object,
                                         CFDictionaryRef userInfo) {
    if (!observer) {
        return;
    }
    id<PulseSettingsObserver> target = (__bridge id<PulseSettingsObserver>)observer;
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([target respondsToSelector:@selector(pulseSettingsChanged)]) {
            [target pulseSettingsChanged];
        }
    });
}

@interface PulseStore () {
    NSMutableDictionary *_cache;
}
@end

@implementation PulseStore

+ (instancetype)sharedStore {
    static PulseStore *store = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        store = [[PulseStore alloc] init];
    });
    return store;
}

+ (void)addSettingsObserver:(id<PulseSettingsObserver>)observer {
    if (!observer) {
        return;
    }
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                   (__bridge const void *)observer,
                                   PulseSettingsChangedCallback,
                                   CFSTR("com.astro.pulse.settings.changed"),
                                   NULL,
                                   CFNotificationSuspensionBehaviorDeliverImmediately);
}

+ (void)removeSettingsObserver:(id<PulseSettingsObserver>)observer {
    if (!observer) {
        return;
    }
    CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                       (__bridge const void *)observer,
                                       CFSTR("com.astro.pulse.settings.changed"),
                                       NULL);
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _cache = nil;
        [self reload];
    }
    return self;
}

- (NSMutableDictionary *)_loadFromDisk {
    NSMutableDictionary *result = [NSMutableDictionary dictionaryWithDictionary:PulseDefaultSettingsInternal()];
    NSString *path = PulsePreferencesPath();
    NSDictionary *disk = [NSDictionary dictionaryWithContentsOfFile:path];
    if (![disk isKindOfClass:[NSDictionary class]]) {
        // one-time migration from the bogus rootless-prefixed location written by older builds
        disk = [NSDictionary dictionaryWithContentsOfFile:kPulseLegacyPreferencesPlist];
    }
    if ([disk isKindOfClass:[NSDictionary class]]) {
        [result addEntriesFromDictionary:disk];
    }
    return result;
}

- (void)reload {
    @synchronized(self) {
        _cache = [self _loadFromDisk];
    }
}

- (NSDictionary *)settings {
    @synchronized(self) {
        if (!_cache) {
            _cache = [self _loadFromDisk];
        }
        return [_cache copy];
    }
}

- (id)objectForKey:(NSString *)key {
    if (!key) {
        return nil;
    }
    @synchronized(self) {
        if (!_cache) {
            _cache = [self _loadFromDisk];
        }
        id value = _cache[key];
        return value ?: PulseDefaultSettingsInternal()[key];
    }
}

- (BOOL)boolForKey:(NSString *)key {
    id value = [self objectForKey:key];
    if ([value isKindOfClass:[NSNumber class]]) {
        return [value boolValue];
    }
    if ([value isKindOfClass:[NSString class]]) {
        return [value boolValue];
    }
    return [PulseDefaultSettingsInternal()[key] boolValue];
}

- (float)floatForKey:(NSString *)key {
    id value = [self objectForKey:key];
    if ([value isKindOfClass:[NSNumber class]]) {
        return [value floatValue];
    }
    if ([value isKindOfClass:[NSString class]]) {
        return [value floatValue];
    }
    return [PulseDefaultSettingsInternal()[key] floatValue];
}

- (NSString *)stringForKey:(NSString *)key {
    id value = [self objectForKey:key];
    if ([value isKindOfClass:[NSString class]]) {
        return value;
    }
    id fallback = PulseDefaultSettingsInternal()[key];
    return [fallback isKindOfClass:[NSString class]] ? fallback : nil;
}

- (void)_persistCacheLocked {
    NSString *path = PulsePreferencesPath();
    NSString *directory = [path stringByDeletingLastPathComponent];
    [[NSFileManager defaultManager] createDirectoryAtPath:directory
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:NULL];

    NSError *error = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:_cache
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0
                                                               error:&error];
    if (!data) {
        return;
    }
    if (![data writeToFile:path options:NSDataWritingAtomic error:&error]) {
        // Never lose the user's toggles: if the canonical path is not writable for some reason,
        // mirror to the legacy location so this object (and the tweak) still sees the change.
        [[NSFileManager defaultManager] createDirectoryAtPath:[kPulseLegacyPreferencesPlist stringByDeletingLastPathComponent]
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:NULL];
        [data writeToFile:kPulseLegacyPreferencesPlist options:NSDataWritingAtomic error:NULL];
    }
    [[NSFileManager defaultManager] setAttributes:@{NSFilePosixPermissions: @0600}
                                      ofItemAtPath:path
                                             error:NULL];
}

- (void)_postChangedNotificationLocked {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         CFSTR("com.astro.pulse.settings.changed"),
                                         NULL,
                                         NULL,
                                         true);
}

- (void)setObject:(id)value forKey:(NSString *)key {
    if (!key) {
        return;
    }
    BOOL changed = NO;
    @synchronized(self) {
        // Always merge the latest on-disk state before writing. Control Center,
        // Preferences and app processes each keep their own cache; without this
        // a stale cache (for example Control Center's) could overwrite every
        // other saved setting with defaults when toggling a single key.
        _cache = [self _loadFromDisk];
        id oldValue = _cache[key];
        if (value == nil) {
            [ _cache removeObjectForKey:key ];
            changed = (oldValue != nil);
        } else {
            if (oldValue && [oldValue isEqual:value]) {
                return;
            }
            _cache[key] = value;
            changed = YES;
        }
        if (changed) {
            [self _persistCacheLocked];
            [self _postChangedNotificationLocked];
        }
    }
}

- (void)setBool:(BOOL)value forKey:(NSString *)key {
    [self setObject:@(value) forKey:key];
}

- (void)setFloat:(float)value forKey:(NSString *)key {
    [self setObject:@(value) forKey:key];
}

- (void)resetToDefaults {
    @synchronized(self) {
        _cache = [NSMutableDictionary dictionaryWithDictionary:PulseDefaultSettingsInternal()];
        [self _persistCacheLocked];
        [self _postChangedNotificationLocked];
    }
}

@end
