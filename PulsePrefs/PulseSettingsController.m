#import "PulseSettingsController.h"
#import "PulseStore.h"

@interface PulseSettingsController () {
    NSTimeInterval _suppressReloadUntil;
}
@end

@implementation PulseSettingsController

- (instancetype)init {
    self = [super init];
    if (self) {
        [PulseStore addSettingsObserver:self];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Pulse";
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Always show what is really on disk (another process may have changed it).
    [[PulseStore sharedStore] reload];
    [self reloadSpecifiers];
}

- (void)dealloc {
    [PulseStore removeSettingsObserver:self];
}

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root"
                                                  target:self
                                                  bundle:[NSBundle bundleForClass:[self class]]];
    }
    return _specifiers;
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if ([key isKindOfClass:[NSString class]] && key.length > 0) {
        id value = [[PulseStore sharedStore] objectForKey:key];
        if ([key isEqualToString:@"theme"]) {
            if (![value isKindOfClass:[NSString class]] ||
                (![value isEqualToString:@"dark"] &&
                 ![value isEqualToString:@"light"] &&
                 ![value isEqualToString:@"auto"] &&
                 ![value isEqualToString:@"net_graph"])) {
                value = @"auto";
            }
        } else if ([key isEqualToString:@"position"]) {
            if (![value isKindOfClass:[NSString class]] ||
                (![value isEqualToString:@"topLeft"] &&
                 ![value isEqualToString:@"topCenter"] &&
                 ![value isEqualToString:@"topRight"] &&
                 ![value isEqualToString:@"bottomLeft"] &&
                 ![value isEqualToString:@"bottomCenter"] &&
                 ![value isEqualToString:@"bottomRight"] &&
                 ![value isEqualToString:@"custom"])) {
                value = @"topLeft";
            }
        }
        if (value != nil) {
            return value;
        }
    }
    id defaultValue = [specifier propertyForKey:@"default"];
    if (defaultValue != nil) {
        return defaultValue;
    }
    return [super readPreferenceValue:specifier];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    _suppressReloadUntil = [NSDate timeIntervalSinceReferenceDate] + 0.3;
    NSString *key = [specifier propertyForKey:@"key"];
    if ([key isKindOfClass:[NSString class]] && key.length > 0) {
        if ([value isKindOfClass:[NSString class]]) {   // tolerate "true"/"false" strings
            if ([value isEqualToString:@"true"]) value = @YES;
            else if ([value isEqualToString:@"false"]) value = @NO;
        }
        [[PulseStore sharedStore] setObject:value forKey:key];
        return;
    }
    [super setPreferenceValue:value specifier:specifier];
}

- (void)pulseSettingsChanged {
    if ([NSDate timeIntervalSinceReferenceDate] < _suppressReloadUntil) {
        return;
    }
    [[PulseStore sharedStore] reload];
    if (self.isViewLoaded) {
        [self reloadSpecifiers];
    }
}

- (void)resetPosition {
    PulseStore *store = [PulseStore sharedStore];
    _suppressReloadUntil = [NSDate timeIntervalSinceReferenceDate] + 0.3;
    [store setObject:@"topLeft" forKey:@"position"];
    [store setFloat:0.5f forKey:@"customX"];
    [store setFloat:0.5f forKey:@"customY"];
    [store setFloat:1.0f forKey:@"scale"];
    [self reloadSpecifiers];
}

- (void)resetPosition:(id)sender {
    (void)sender;
    [self resetPosition];
}

- (void)resetSettings {
    _suppressReloadUntil = [NSDate timeIntervalSinceReferenceDate] + 0.3;
    [[PulseStore sharedStore] resetToDefaults];
    [self reloadSpecifiers];
}

- (void)resetSettings:(id)sender {
    (void)sender;
    [self resetSettings];
}

@end
