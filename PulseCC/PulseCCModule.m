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


@interface PulseCCSettingsCell : UITableViewCell
@end
@interface PulseCCSettingsViewController : UITableViewController
@end
@implementation PulseCCSettingsViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.rowHeight = 48.0;
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 1; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    PulseCCSettingsCell *cell = [[PulseCCSettingsCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}
@end

@implementation PulseCCSettingsCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    self = [super initWithStyle:style reuseIdentifier:identifier];
    if (self) {
        self.textLabel.text = @"Pulse";
        UIImage *icon = [UIImage imageNamed:@"icon" inBundle:[NSBundle bundleForClass:self.class] compatibleWithTraitCollection:nil];
        self.imageView.image = icon;
        self.imageView.contentMode = UIViewContentModeScaleAspectFit;
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.imageView.bounds = CGRectMake(0, 0, 30, 30);
}
@end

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

- (Class)settingsCellClass { return [PulseCCSettingsCell class]; }
- (Class)customSettingsViewControllerClass { return [PulseCCSettingsViewController class]; }
- (Class)settingsViewControllerClass { return [PulseCCSettingsViewController class]; }

- (UIImage *)settingsIcon {
    return [UIImage imageNamed:@"icon" inBundle:[NSBundle bundleForClass:self.class] compatibleWithTraitCollection:nil];
}

- (UIImage *)settingsCellIcon { return [self settingsIcon]; }
- (UIImage *)moduleIcon { return [self settingsIcon]; }
- (UIImage *)smallIcon { return [self settingsIcon]; }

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

