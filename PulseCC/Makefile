TARGET := iphone:clang:16.5:16.0
ARCHS = arm64
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = PulseCC
PulseCC_FILES = PulseCCModule.m ../Shared/PulseStore.m
PulseCC_FRAMEWORKS = UIKit Foundation
PulseCC_PRIVATE_FRAMEWORKS = ControlCenterUIKit
PulseCC_INSTALL_PATH = /Library/ControlCenter/Bundles
PulseCC_RESOURCE_DIRS = Resources
PulseCC_CFLAGS = -fobjc-arc -I$(THEOS_PROJECT_DIR)/Shared

include $(THEOS_MAKE_PATH)/bundle.mk
