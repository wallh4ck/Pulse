#import <UIKit/UIKit.h>
#import <ControlCenterUIKit/CCUIToggleModule.h>
#import "PulseStore.h"

@interface PulseCCModule : CCUIToggleModule <PulseSettingsObserver>
@end

@implementation PulseCCModule

- (instancetype)init {
    self = [super init];
    if (self) {
        [PulseStore addSettingsObserver:self];
    }
    return self;
}

- (void)dealloc {
    [PulseStore removeSettingsObserver:self];
}

- (BOOL)isSelected {
    return [[PulseStore sharedStore] boolForKey:@"enabled"];
}

- (void)setSelected:(BOOL)selected {
    BOOL before = [[PulseStore sharedStore] boolForKey:@"enabled"];
    if (selected != before) {
        [[PulseStore sharedStore] setBool:selected forKey:@"enabled"];
    }
    [super setSelected:selected];
    [self refreshState];
}

- (void)pulseSettingsChanged {
    [[PulseStore sharedStore] reload];
    [self refreshState];
}

- (UIImage *)pulseSymbolNamed:(NSString *)name {
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:24.0
                                                                                         weight:UIImageSymbolWeightMedium];
    UIImage *image = [UIImage systemImageNamed:name withConfiguration:config];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

- (UIImage *)iconGlyph {
    return [self pulseSymbolNamed:@"speedometer"];
}

- (UIImage *)selectedIconGlyph {
    return [self pulseSymbolNamed:@"speedometer"];
}

- (UIColor *)selectedColor {
    return [UIColor colorWithRed:0.24 green:0.84 blue:1.0 alpha:1.0];
}

@end
