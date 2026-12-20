TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = YarimasuneSugiPrefs

YarimasuneSugiPrefs_FILES = YSRootListController.m YSPercentSliderCell.m
YarimasuneSugiPrefs_FRAMEWORKS = UIKit PhotosUI UniformTypeIdentifiers
YarimasuneSugiPrefs_INSTALL_PATH = /Library/PreferenceBundles
YarimasuneSugiPrefs_PRIVATE_FRAMEWORKS = Preferences
YarimasuneSugiPrefs_CFLAGS = -fobjc-arc -Wall -Wextra -Wno-unused-parameter -I../src

include $(THEOS_MAKE_PATH)/bundle.mk
