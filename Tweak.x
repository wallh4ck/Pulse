#import <UIKit/UIKit.h>
#import "PulseOverlayWindow.h"
#import "PulseOverlayViewController.h"
#import "PulseStore.h"

static PulseOverlayWindow *gPulseWindow;
static PulseOverlayViewController *gPulseController;
static PulseStore *gPulseStore;
static BOOL gPulseLaunched = NO;
static BOOL gPulseEnabled = NO;

static void PulseApplyActivity(void) {
    if (!gPulseLaunched) {
        return;
    }
    // SpringBoard owns the overlay, so app background/lock transitions must not hide it.
    gPulseController.active = gPulseEnabled;
    gPulseWindow.hidden = !gPulseEnabled;
}

static void PulseReloadPreferences(void) {
    [gPulseStore reload];
    gPulseEnabled = [gPulseStore.preferences[@"enabled"] boolValue];
    [gPulseController applyPreferences:gPulseStore.preferences];
    PulseApplyActivity();
}

static void PulsePreferencesCallback(CFNotificationCenterRef center, void *observer,
                                     CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gPulseLaunched) {
            PulseReloadPreferences();
        }
    });
}

@interface PulseRuntime : NSObject
+ (void)bootstrap;
@end

@implementation PulseRuntime

+ (void)bootstrap {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(pulse_launched:)
                       name:UIApplicationDidFinishLaunchingNotification object:nil];
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
            PulsePreferencesCallback, CFSTR("com.astro.pulse/ReloadPrefs"), NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
    });
}

+ (void)pulse_launched:(NSNotification *)notification {
    if (gPulseLaunched) {
        return;
    }
    gPulseLaunched = YES;
    gPulseStore = PulseStore.sharedStore;
    gPulseController = [[PulseOverlayViewController alloc] init];
    gPulseWindow = [[PulseOverlayWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    gPulseWindow.backgroundColor = UIColor.clearColor;
    gPulseWindow.opaque = NO;
    gPulseWindow.windowLevel = UIWindowLevelStatusBar + 500.0;
    gPulseWindow.rootViewController = gPulseController;
    gPulseWindow.interactionView = nil;
    gPulseWindow.interactionEnabled = NO;

    UIApplication *application = UIApplication.sharedApplication;
    if (@available(iOS 13.0, *)) {
        UIWindowScene *fallbackScene = nil;
        for (UIScene *scene in application.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class] ||
                scene.activationState == UISceneActivationStateUnattached) {
                continue;
            }
            UIWindowScene *windowScene = (UIWindowScene *)scene;
            fallbackScene = fallbackScene ?: windowScene;
            if (scene.activationState == UISceneActivationStateForegroundActive) {
                fallbackScene = windowScene;
                break;
            }
        }
        gPulseWindow.windowScene = fallbackScene;
    }

    gPulseEnabled = [gPulseStore.preferences[@"enabled"] boolValue];
    [gPulseController applyPreferences:gPulseStore.preferences];
    PulseApplyActivity();
}

@end

%ctor {
    [PulseRuntime bootstrap];
}
