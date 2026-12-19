TARGET := iphone:clang:16.5:16.0
ARCHS = arm64
PulsePrefs_ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = PulsePrefs
PulsePrefs_FILES = PulseSettingsController.m PulseThemeController.m ../Shared/PulseStore.m
PulsePrefs_FRAMEWORKS = UIKit Foundation QuartzCore
PulsePrefs_PRIVATE_FRAMEWORKS = Preferences
PulsePrefs_INSTALL_PATH = /Library/PreferenceBundles
PulsePrefs_RESOURCE_DIRS = Resources
PulsePrefs_CFLAGS = -fobjc-arc -I$(THEOS_PROJECT_DIR)/Shared

include $(THEOS_MAKE_PATH)/bundle.mk
