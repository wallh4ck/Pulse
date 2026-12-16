#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import "Shared/PulseStore.h"
#import "PulseOverlayWindow.h"
#import "PulseOverlayViewController.h"

static PulseOverlayWindow *gPulseWindow = nil;
static PulseOverlayViewController *gPulseController = nil;
static NSInteger gPulseRetryCount = 0;

static BOOL PulseProcessShouldHostOverlay(void) {
    static BOOL determined = NO;
    static BOOL allowed = NO;
    if (!determined) {
        determined = YES;
        allowed = YES;
        NSBundle *bundle = [NSBundle mainBundle];
        NSString *bundleId = bundle.bundleIdentifier ?: @"";
        NSString *bundlePath = bundle.bundlePath ?: @"";
        NSString *packageType = [bundle objectForInfoDictionaryKey:@"CFBundlePackageType"] ?: @"";
        BOOL excludedProcess = [bundleId isEqualToString:@"com.apple.Preferences"] ||
                               [bundleId isEqualToString:@"com.apple.ControlCenter"] ||
                               [bundleId hasPrefix:@"com.apple.Preferences"] ||
                               [bundleId isEqualToString:@"com.apple.springboard"];
        BOOL systemHost = [bundlePath containsString:@"/CoreServices/"] ||
                          [bundlePath containsString:@".appex"] ||
                          [bundlePath containsString:@"Poster"];
        BOOL isApplication = [packageType isEqualToString:@"APPL"];
        allowed = isApplication && !excludedProcess && !systemHost;
    }
    return allowed;
}

static UIWindowScene *PulseFindWindowScene(void) {
    UIApplication *app = [UIApplication sharedApplication];
    if (!app) {
        return nil;
    }
    UIWindowScene *fallback = nil;
    for (UIScene *scene in app.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) {
            continue;
        }
        if (!fallback) {
            fallback = (UIWindowScene *)scene;
        }
        if (scene.activationState == UISceneActivationStateForegroundActive) {
            return (UIWindowScene *)scene;
        }
    }
    for (UIScene *scene in app.connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]] &&
            scene.activationState == UISceneActivationStateForegroundInactive) {
            return (UIWindowScene *)scene;
        }
    }
    return fallback;
}

static void PulseSyncOverlayGeometry(void) {
    if (!gPulseWindow || !gPulseController) {
        return;
    }
    UIWindowScene *scene = PulseFindWindowScene();
    if (scene) {
        if (gPulseWindow.windowScene != scene) {
            gPulseWindow.windowScene = scene;
        }
        CGRect sceneBounds = scene.coordinateSpace.bounds;
        if (!CGRectIsEmpty(sceneBounds) && !CGRectEqualToRect(gPulseWindow.frame, sceneBounds)) {
            gPulseWindow.frame = sceneBounds;
        }
    }
    [gPulseController refreshLayout];
}

static void PulseEnsureOverlay(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!PulseProcessShouldHostOverlay()) {
            return;
        }
        if (gPulseWindow && gPulseController) {
            UIWindowScene *scene = PulseFindWindowScene();
            if (scene) {
                if (gPulseWindow.windowScene != scene) {
                    gPulseWindow.windowScene = scene;
                }
                CGRect sceneBounds = scene.coordinateSpace.bounds;
                if (!CGRectIsEmpty(sceneBounds) && !CGRectEqualToRect(gPulseWindow.frame, sceneBounds)) {
                    gPulseWindow.frame = sceneBounds;
                }
            }
            [gPulseController refreshEnabledState];
            [gPulseController refreshLayout];
            return;
        }
        UIWindowScene *scene = PulseFindWindowScene();
        if (!scene) {
            if (gPulseRetryCount < 80) {
                gPulseRetryCount++;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    PulseEnsureOverlay();
                });
            }
            return;
        }

        PulseOverlayViewController *controller = [[PulseOverlayViewController alloc] init];
        PulseOverlayWindow *window = [[PulseOverlayWindow alloc] initWithWindowScene:scene];
        window.frame = scene.coordinateSpace.bounds;
        window.backgroundColor = [UIColor clearColor];
        window.opaque = NO;
        window.windowLevel = UIWindowLevelAlert + 100.0;
        window.rootViewController = controller;
        gPulseController = controller;
        gPulseWindow = window;

        (void)[controller view];
        window.hidden = NO;
        [[PulseStore sharedStore] reload];
        [controller refreshEnabledState];

        BOOL enabled = [[PulseStore sharedStore] boolForKey:@"enabled"];
        NSLog(@"[Pulse] overlay host ready bundle=%@ enabled=%d", [NSBundle mainBundle].bundleIdentifier ?: @"?", enabled ? 1 : 0);
    });
}

static void PulseInstallNotifications(void) {
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    NSArray<NSString *> *activationNames = @[
        UIApplicationDidFinishLaunchingNotification,
        UISceneDidActivateNotification,
        UIApplicationDidBecomeActiveNotification,
        UIApplicationWillEnterForegroundNotification
    ];
    for (NSString *name in activationNames) {
        [center addObserverForName:name
                            object:nil
                             queue:[NSOperationQueue mainQueue]
                        usingBlock:^(NSNotification *note) {
            (void)note;
            PulseEnsureOverlay();
        }];
    }
    [center addObserverForName:UIApplicationDidEnterBackgroundNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
        (void)note;
        if (gPulseController) {
            [gPulseController setOverlayActive:NO];
        }
    }];

    NSArray<NSString *> *geometryNames = @[
        @"UIApplicationWillChangeStatusBarOrientationNotification",
        @"UIApplicationDidChangeStatusBarOrientationNotification",
        UIDeviceOrientationDidChangeNotification
    ];
    for (NSString *name in geometryNames) {
        [center addObserverForName:name
                            object:nil
                             queue:[NSOperationQueue mainQueue]
                        usingBlock:^(NSNotification *note) {
            (void)note;
            PulseSyncOverlayGeometry();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                PulseSyncOverlayGeometry();
            });
        }];
    }
}

%ctor {
    PulseInstallNotifications();
    PulseEnsureOverlay();
}
