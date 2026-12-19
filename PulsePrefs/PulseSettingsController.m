#import "PulseSettingsController.h"
#import <Preferences/PSSpecifier.h>
#import <QuartzCore/QuartzCore.h>
#import "PulseStore.h"

@interface PulseBannerView : UIView
@end

@implementation PulseBannerView

- (UILabel *)labelWithText:(NSString *)text font:(UIFont *)font color:(UIColor *)color {
    UILabel *label = [[UILabel alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = text;
    label.font = font;
    label.textColor = color;
    label.adjustsFontSizeToFitWidth = YES;
    label.minimumScaleFactor = 0.75;
    [self addSubview:label];
    return label;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.clipsToBounds = YES;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    CAGradientLayer *gradient = [CAGradientLayer layer];
    gradient.name = @"PulseGradient";
    gradient.colors = @[(__bridge id)[UIColor colorWithRed:0.02 green:0.04 blue:0.08 alpha:1.0].CGColor,
                        (__bridge id)[UIColor colorWithRed:0.02 green:0.20 blue:0.32 alpha:1.0].CGColor];
    gradient.startPoint = CGPointMake(0.0, 0.0);
    gradient.endPoint = CGPointMake(1.0, 1.0);
    [self.layer insertSublayer:gradient atIndex:0];

    UIView *icon = [[UIView alloc] init];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    icon.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
    icon.layer.cornerRadius = 13.0;
    icon.layer.borderWidth = 0.5;
    icon.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    [self addSubview:icon];
    CAShapeLayer *wave = [CAShapeLayer layer];
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(7, 22)]; [path addLineToPoint:CGPointMake(13, 22)];
    [path addLineToPoint:CGPointMake(17, 12)]; [path addLineToPoint:CGPointMake(23, 31)];
    [path addLineToPoint:CGPointMake(28, 18)]; [path addLineToPoint:CGPointMake(35, 18)];
    wave.path = path.CGPath; wave.strokeColor = [UIColor colorWithRed:0.35 green:0.82 blue:1.0 alpha:1.0].CGColor;
    wave.fillColor = UIColor.clearColor.CGColor; wave.lineWidth = 2.0;
    wave.lineCap = kCALineCapRound; wave.lineJoin = kCALineJoinRound;
    [icon.layer addSublayer:wave];

    UILabel *eyebrow = [self labelWithText:@"ASTRO RnD  /  SYSTEM TELEMETRY" font:[UIFont monospacedDigitSystemFontOfSize:10 weight:UIFontWeightSemibold] color:[UIColor colorWithRed:0.48 green:0.75 blue:0.94 alpha:1.0]];
    UILabel *title = [self labelWithText:@"Pulse" font:[UIFont systemFontOfSize:38 weight:UIFontWeightBold] color:UIColor.whiteColor];
    UILabel *subtitle = [self labelWithText:@"Your iPhone's vital signs. One elegant overlay." font:[UIFont systemFontOfSize:13 weight:UIFontWeightMedium] color:[UIColor colorWithWhite:0.88 alpha:0.88]];
    UILabel *version = [self labelWithText:@"VERSION 1.1.3  •  ROOTLESS iOS  •  ARM64" font:[UIFont monospacedDigitSystemFontOfSize:10 weight:UIFontWeightMedium] color:[UIColor colorWithWhite:0.70 alpha:0.80]];
    UILayoutGuide *safe = self.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [icon.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20], [icon.topAnchor constraintEqualToAnchor:safe.topAnchor constant:20], [icon.widthAnchor constraintEqualToConstant:42], [icon.heightAnchor constraintEqualToConstant:42],
        [eyebrow.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:12], [eyebrow.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-16], [eyebrow.centerYAnchor constraintEqualToAnchor:icon.centerYAnchor],
        [title.leadingAnchor constraintEqualToAnchor:icon.leadingAnchor], [title.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20], [title.topAnchor constraintEqualToAnchor:icon.bottomAnchor constant:8], [title.heightAnchor constraintEqualToConstant:46],
        [subtitle.leadingAnchor constraintEqualToAnchor:title.leadingAnchor], [subtitle.trailingAnchor constraintEqualToAnchor:title.trailingAnchor], [subtitle.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:3],
        [version.leadingAnchor constraintEqualToAnchor:title.leadingAnchor], [version.trailingAnchor constraintEqualToAnchor:title.trailingAnchor], [version.topAnchor constraintEqualToAnchor:subtitle.bottomAnchor constant:8], [version.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-15]
    ]];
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
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    if (!self.table.tableHeaderView) {
        PulseBannerView *header = [[PulseBannerView alloc] initWithFrame:CGRectZero];
        self.table.tableHeaderView = header;
        [NSLayoutConstraint activateConstraints:@[
            [header.widthAnchor constraintEqualToAnchor:self.table.widthAnchor],
            [header.heightAnchor constraintEqualToConstant:184.0]
        ]];
        [header setNeedsLayout];
        [header layoutIfNeeded];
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
