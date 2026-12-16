#import <Foundation/Foundation.h>

FOUNDATION_EXPORT NSString * const kPulsePrefsChangedNotification;

@protocol PulseSettingsObserver <NSObject>
- (void)pulseSettingsChanged;
@end

FOUNDATION_EXPORT NSDictionary *PulseDefaultSettings(void);
FOUNDATION_EXPORT NSString *PulsePreferencesPath(void);

@interface PulseStore : NSObject

+ (instancetype)sharedStore;
+ (void)addSettingsObserver:(id<PulseSettingsObserver>)observer;
+ (void)removeSettingsObserver:(id<PulseSettingsObserver>)observer;

- (void)reload;
- (NSDictionary *)settings;
- (id)objectForKey:(NSString *)key;
- (BOOL)boolForKey:(NSString *)key;
- (float)floatForKey:(NSString *)key;
- (NSString *)stringForKey:(NSString *)key;
- (void)setObject:(id)value forKey:(NSString *)key;
- (void)setBool:(BOOL)value forKey:(NSString *)key;
- (void)setFloat:(float)value forKey:(NSString *)key;
- (void)resetToDefaults;

@end
