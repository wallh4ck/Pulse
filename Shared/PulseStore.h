#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const PulsePreferencesDomain;
extern NSString *const PulseReloadNotification;

@interface PulseStore : NSObject
@property (atomic, copy, readonly) NSDictionary<NSString *, id> *preferences;
+ (instancetype)sharedStore;
+ (void)postReloadNotification;
+ (void)writeValue:(id)value forKey:(NSString *)key;
- (void)reload;
- (void)saveCustomX:(double)x y:(double)y;
@end

NS_ASSUME_NONNULL_END
