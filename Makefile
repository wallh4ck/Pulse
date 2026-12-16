TARGET := iphone:clang:16.5:16.0
ARCHS = arm64
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = Pulse
Pulse_FILES = Tweak.x PulseOverlayWindow.m PulseOverlayViewController.m PulseSparklineView.m PulseMetrics.m Shared/PulseStore.m
Pulse_FRAMEWORKS = UIKit Foundation QuartzCore IOKit
Pulse_CFLAGS = -fobjc-arc -O2 -I$(THEOS_PROJECT_DIR)/Shared

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += PulsePrefs PulseCC
include $(THEOS_MAKE_PATH)/aggregate.mk
