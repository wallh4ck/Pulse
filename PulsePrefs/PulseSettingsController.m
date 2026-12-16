#import "PulseSettingsController.h"
#import <Preferences/PSSpecifier.h>
#import "PulseStore.h"

@interface PulseSettingsController ()
- (void)pulse_preferencesChanged;
@end

static void PulseSettingsReloadCallback(CFNotificationCenterRef center, void *observer,
                                        CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    PulseSettingsController *controller = (__bridge PulseSettingsController *)observer;
    __weak PulseSettingsController *weakController = controller;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakController pulse_preferencesChanged];
    });
}

@implementation PulseSettingsController

- (instancetype)init {
    self = [super init];
    if (self) {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            (__bridge void *)self, PulseSettingsReloadCallback,
            CFSTR("com.astro.pulse/ReloadPrefs"), NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
    }
    return self;
}

- (void)dealloc {
    CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge void *)self, CFSTR("com.astro.pulse/ReloadPrefs"), NULL);
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Pulse";
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [PulseStore.sharedStore reload];
    if (_specifiers) {
        [self reloadSpecifiers];
    }
}

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root"
                                                  target:self
                                                  bundle:[NSBundle bundleForClass:self.class]];
    }
    return _specifiers;
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    if ([[specifier propertyForKey:@"key"] isEqualToString:@"enabled"]) {
        return PulseStore.sharedStore.preferences[@"enabled"] ?: @YES;
    }
    return [super readPreferenceValue:specifier];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    [super setPreferenceValue:value specifier:specifier];
    NSString *key = [specifier propertyForKey:@"key"];
    if (key.length && value) {
        [PulseStore writeValue:value forKey:key];
    }
    [PulseStore.sharedStore reload];
    [PulseStore postReloadNotification];
}

- (void)pulse_preferencesChanged {
    [PulseStore.sharedStore reload];
    if (self.isViewLoaded) {
        [self reloadSpecifiers];
    }
}

@end
