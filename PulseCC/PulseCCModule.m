#import <UIKit/UIKit.h>
#import <ControlCenterUIKit/CCUIToggleModule.h>
#import "PulseStore.h"

@interface PulseCCModule : CCUIToggleModule
- (void)pulse_preferencesChanged;
@end

static void PulseCCReloadCallback(CFNotificationCenterRef center, void *observer,
                                  CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    PulseCCModule *module = (__bridge PulseCCModule *)observer;
    __weak PulseCCModule *weakModule = module;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakModule pulse_preferencesChanged];
    });
}


@implementation PulseCCModule

- (instancetype)init {
    self = [super init];
    if (self) {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            (__bridge void *)self, PulseCCReloadCallback,
            CFSTR("com.astro.pulse/ReloadPrefs"), NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
    }
    return self;
}

- (void)dealloc {
    CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge void *)self, CFSTR("com.astro.pulse/ReloadPrefs"), NULL);
}

- (BOOL)isSelected {
    [PulseStore.sharedStore reload];
    return [PulseStore.sharedStore.preferences[@"enabled"] boolValue];
}

- (void)refreshState {
    [PulseStore.sharedStore reload];
    [super refreshState];
}

- (void)setSelected:(BOOL)selected {
    [PulseStore writeValue:@(selected) forKey:@"enabled"];
    [PulseStore.sharedStore reload];
    [PulseStore postReloadNotification];
    [super setSelected:selected];
    [self refreshState];
}

- (void)pulse_preferencesChanged {
    [self refreshState];
}

- (UIImage *)pulseSymbolNamed:(NSString *)name {
    static UIImageSymbolConfiguration *configuration;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        configuration = [UIImageSymbolConfiguration configurationWithPointSize:24.0
                                                                          weight:UIImageSymbolWeightMedium];
    });
    return [[UIImage systemImageNamed:name withConfiguration:configuration]
            imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

- (UIImage *)iconGlyph {
    return [self pulseSymbolNamed:@"waveform.path.ecg"];
}

- (UIImage *)selectedIconGlyph {
    return [self pulseSymbolNamed:@"waveform.path.ecg"];
}

- (UIImage *)glyphImage {
    return [self iconGlyph];
}

- (UIColor *)selectedColor {
    static UIColor *color;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        color = [UIColor colorWithRed:0.24 green:0.84 blue:1.0 alpha:1.0];
    });
    return color;
}

@end

