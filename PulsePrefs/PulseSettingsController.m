#import "PulseSettingsController.h"
#import <Preferences/PSSpecifier.h>
#import <QuartzCore/QuartzCore.h>
#import "PulseStore.h"

@interface PulseBannerView : UIView
@end

@implementation PulseBannerView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;

    self.clipsToBounds = YES;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    CAGradientLayer *gradient = [CAGradientLayer layer];
    gradient.colors = @[
        (__bridge id)[UIColor colorWithRed:0.02 green:0.04 blue:0.08 alpha:1.0].CGColor,
        (__bridge id)[UIColor colorWithRed:0.02 green:0.20 blue:0.32 alpha:1.0].CGColor
    ];
    gradient.startPoint = CGPointMake(0.0, 0.0);
    gradient.endPoint = CGPointMake(1.0, 1.0);
    [self.layer insertSublayer:gradient atIndex:0];

    UIView *monogram = [[UIView alloc] initWithFrame:CGRectMake(24.0, 22.0, 42.0, 42.0)];
    monogram.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
    monogram.layer.cornerRadius = 13.0;
    monogram.layer.borderWidth = 0.5;
    monogram.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    [self addSubview:monogram];

    CAShapeLayer *wave = [CAShapeLayer layer];
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(7.0, 22.0)];
    [path addLineToPoint:CGPointMake(13.0, 22.0)];
    [path addLineToPoint:CGPointMake(17.0, 12.0)];
    [path addLineToPoint:CGPointMake(23.0, 31.0)];
    [path addLineToPoint:CGPointMake(28.0, 18.0)];
    [path addLineToPoint:CGPointMake(35.0, 18.0)];
    wave.path = path.CGPath;
    wave.strokeColor = [UIColor colorWithRed:0.35 green:0.82 blue:1.0 alpha:1.0].CGColor;
    wave.fillColor = UIColor.clearColor.CGColor;
    wave.lineWidth = 2.0;
    wave.lineCap = kCALineCapRound;
    wave.lineJoin = kCALineJoinRound;
    [monogram.layer addSublayer:wave];

    UILabel *eyebrow = [[UILabel alloc] initWithFrame:CGRectMake(78.0, 26.0, frame.size.width - 102.0, 16.0)];
    eyebrow.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    eyebrow.text = @"ASTRO RnD  /  SYSTEM TELEMETRY";
    eyebrow.font = [UIFont monospacedDigitSystemFontOfSize:10.0 weight:UIFontWeightSemibold];
    eyebrow.textColor = [UIColor colorWithRed:0.48 green:0.75 blue:0.94 alpha:1.0];
    [self addSubview:eyebrow];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(23.0, 72.0, frame.size.width - 46.0, 43.0)];
    title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    title.text = @"Pulse";
    title.font = [UIFont systemFontOfSize:38.0 weight:UIFontWeightBold];
    title.textColor = UIColor.whiteColor;
    [self addSubview:title];

    UILabel *subtitle = [[UILabel alloc] initWithFrame:CGRectMake(24.0, 119.0, frame.size.width - 48.0, 20.0)];
    subtitle.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    subtitle.text = @"Your iPhone's vital signs. One elegant overlay.";
    subtitle.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
    subtitle.textColor = [UIColor colorWithWhite:0.88 alpha:0.88];
    [self addSubview:subtitle];

    UILabel *version = [[UILabel alloc] initWithFrame:CGRectMake(24.0, 147.0, frame.size.width - 48.0, 15.0)];
    version.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    version.text = @"VERSION 1.1.1   •   ROOTLESS iOS   •   ARM64";
    version.font = [UIFont monospacedDigitSystemFontOfSize:10.0 weight:UIFontWeightMedium];
    version.textColor = [UIColor colorWithWhite:0.70 alpha:0.80];
    [self addSubview:version];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.sublayers.firstObject.frame = self.bounds;
}

@end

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
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.table.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.table.tintColor = [UIColor colorWithRed:0.10 green:0.62 blue:0.90 alpha:1.0];
    self.table.tableHeaderView = [[PulseBannerView alloc] initWithFrame:CGRectMake(0.0, 0.0, CGRectGetWidth(self.view.bounds), 178.0)];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    UIView *banner = self.table.tableHeaderView;
    CGFloat width = CGRectGetWidth(self.table.bounds);
    if (banner && width > 0.0 && CGRectGetWidth(banner.frame) != width) {
        banner.frame = CGRectMake(0.0, 0.0, width, 178.0);
        self.table.tableHeaderView = banner;
    }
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
