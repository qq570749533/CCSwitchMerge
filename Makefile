FINALPACKAGE = 1
DEBUG = 0
ARCHS = arm64e
TARGET := iphone:clang:16.5:15.0

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = CCSwitchMergeModule
CCSwitchMergeModule_FILES = ControlCenter/CCSwitchMergeModule.m
CCSwitchMergeModule_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-nullability-completeness -Wno-incompatible-pointer-types
CCSwitchMergeModule_FRAMEWORKS = Foundation UIKit CoreTelephony
CCSwitchMergeModule_PRIVATE_FRAMEWORKS = ControlCenterUIKit
CCSwitchMergeModule_INSTALL_PATH = /Library/ControlCenter/Bundles
CCSwitchMergeModule_RESOURCE_DIRS = ControlCenter/resources

TOOL_NAME = CCSwitchMergeTool
CCSwitchMergeTool_FILES = Tool/main.m
CCSwitchMergeTool_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-nullability-completeness
CCSwitchMergeTool_FRAMEWORKS = Foundation CoreTelephony
CCSwitchMergeTool_INSTALL_PATH = /usr/local/bin
CCSwitchMergeTool_CODESIGN_FLAGS = -S$(PWD)/Tool/entitlements.plist

include $(THEOS_MAKE_PATH)/bundle.mk
include $(THEOS_MAKE_PATH)/tool.mk
