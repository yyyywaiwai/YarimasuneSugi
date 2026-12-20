THEOS ?= $(HOME)/theos
THEOS_PACKAGE_SCHEME = rootless
TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e

INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = YarimasuneSugi

YarimasuneSugi_FILES = \
	src/Tweak.x \
	src/YSController.m \
	src/YSHomeScreenBridge.m \
	src/YSVideoSession.m \
	src/YSMosaicView.m \
	src/YSIconPalette.m \
	src/YSIconLibrary.m
YarimasuneSugi_CFLAGS = -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Isrc
YarimasuneSugi_FRAMEWORKS = UIKit Foundation QuartzCore AVFoundation CoreMedia CoreVideo

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += prefs
include $(THEOS_MAKE_PATH)/aggregate.mk

# Check the linked slices, not just ARCHS: old toolchains also report "arm64e".
before-package::
	@python3 scripts/check_abi.py \
		"$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/YarimasuneSugi.dylib" \
		"$(THEOS_STAGING_DIR)/Library/PreferenceBundles/YarimasuneSugiPrefs.bundle/YarimasuneSugiPrefs"
