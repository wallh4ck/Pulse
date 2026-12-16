TARGET := iphone:clang:16.5:16.0
ARCHS = arm64
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = Pulse
Pulse_FILES = Tweak.x PulseOverlayWindow.m PulseOverlayViewController.m PulseSparklineView.m PulseMetrics.m Shared/PulseStore.m
Pulse_FRAMEWORKS = UIKit Foundation QuartzCore IOKit
Pulse_CFLAGS = -fobjc-arc -O2 -I$(THEOS_PROJECT_DIR)/Shared

BUNDLE_NAME = PulsePrefs PulseCC

PulsePrefs_FILES = PulsePrefs/PulseSettingsController.m PulsePrefs/PulseThemeController.m Shared/PulseStore.m
PulsePrefs_FRAMEWORKS = UIKit Foundation
PulsePrefs_PRIVATE_FRAMEWORKS = Preferences
PulsePrefs_INSTALL_PATH = /Library/PreferenceBundles
PulsePrefs_RESOURCE_DIRS = PulsePrefs/Resources
PulsePrefs_CFLAGS = -fobjc-arc -I$(THEOS_PROJECT_DIR)/Shared

PulseCC_FILES = PulseCC/PulseCCModule.m Shared/PulseStore.m
PulseCC_FRAMEWORKS = UIKit Foundation
PulseCC_PRIVATE_FRAMEWORKS = ControlCenterUIKit
PulseCC_INSTALL_PATH = /Library/ControlCenter/Bundles
PulseCC_RESOURCE_DIRS = PulseCC/Resources
PulseCC_CFLAGS = -fobjc-arc -I$(THEOS_PROJECT_DIR)/Shared

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/bundle.mk
