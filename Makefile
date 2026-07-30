ARCHS = arm64 arm64e
TARGET = iphone:clang:16.5:15.0

ifeq ($(origin THEOS_PACKAGE_SCHEME),undefined)
ifneq ($(wildcard $(THEOS)/mod/roothide),)
THEOS_PACKAGE_SCHEME = roothide
else
THEOS_PACKAGE_SCHEME = rootless
endif
endif

ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
COMMON_CFLAGS = -fobjc-arc -Os -Isrc/Shared -Isrc/SpringBoard -Isrc/Settings -Isrc/Prefs -DTHEOS_PACKAGE_SCHEME_ROOTHIDE=1
COMMON_LDFLAGS = -lroothide
else
COMMON_CFLAGS = -fobjc-arc -Os -Isrc/Shared -Isrc/SpringBoard -Isrc/Settings -Isrc/Prefs -DTHEOS_PACKAGE_SCHEME_ROOTLESS=1
COMMON_LDFLAGS =
endif

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = ActionButtonPlus ActionButtonPlusSettings
ActionButtonPlus_FILES = src/SpringBoard/Tweak.x src/SpringBoard/ATMultiTapEngine.m src/Shared/ATCommon.m
ActionButtonPlus_CFLAGS = $(COMMON_CFLAGS)
ActionButtonPlus_LDFLAGS = $(COMMON_LDFLAGS)

ActionButtonPlusSettings_FILES = src/Settings/SettingsHooks.x src/Settings/ATSlotStoreRouter.m src/Settings/ATNativeOverlayController.m src/Shared/ATCommon.m src/Shared/ATLoc.m
ActionButtonPlusSettings_CFLAGS = $(COMMON_CFLAGS)
ActionButtonPlusSettings_LDFLAGS = $(COMMON_LDFLAGS)

BUNDLE_NAME = ActionButtonPlusPrefs
ActionButtonPlusPrefs_FILES = src/Prefs/ActionButtonPlusPrefsController.m src/Shared/ATCommon.m src/Shared/ATLoc.m
ActionButtonPlusPrefs_CFLAGS = $(COMMON_CFLAGS)
ActionButtonPlusPrefs_LDFLAGS = $(COMMON_LDFLAGS)
ActionButtonPlusPrefs_INSTALL_PATH = /Library/PreferenceBundles
ActionButtonPlusPrefs_PRIVATE_FRAMEWORKS = Preferences

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/bundle.mk

before-package::
ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
	find "$(THEOS_STAGING_DIR)" -type f \( -name "*.dylib" -o -name "ActionButtonPlusPrefs" \) -exec ldid -S {} +
	sed -e 's/^Package: com\.starmoor\.actionbuttonplus$$/Package: com.starmoor.actionbuttonplus.roothide/' \
	    -e 's/^Name: ActionButtonPlus$$/Name: ActionButtonPlus (roothide)/' \
	    "$(THEOS_STAGING_DIR)/DEBIAN/control" > "$(THEOS_STAGING_DIR)/DEBIAN/control.tmp" \
	  && mv "$(THEOS_STAGING_DIR)/DEBIAN/control.tmp" "$(THEOS_STAGING_DIR)/DEBIAN/control"
endif

after-install::
	install.exec "sbreload || killall -9 SpringBoard || true"
