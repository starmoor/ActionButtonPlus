// ActionButtonPlus 跨进程共享协议：
// SpringBoard、原生设置融合与独立设置页共用同一套域名、通知名、偏好键、参数范围与动作编解码接口。

#pragma once

#import <Foundation/Foundation.h>
#include <CoreFoundation/CoreFoundation.h>

#if defined(THEOS_PACKAGE_SCHEME_ROOTHIDE)
#include <roothide.h>
#define AT_JBROOT(path) jbroot(path)
#else
#import <rootless.h>
#define AT_JBROOT(path) ROOT_PATH_NS(path)
#endif

#define AT_VERSION             "1.0.0"
#define AT_GITHUB_URL          "https://github.com/starmoor/ActionButtonPlus"

// 偏好存储与跨进程通知
#define AT_PREFS_DOMAIN        "com.starmoor.actionbuttonplus"
#define AT_PREFS_PATH          "/var/mobile/Library/Preferences/com.starmoor.actionbuttonplus.plist"

#define AT_NOTE_PREFS_CHANGED  "com.starmoor.actionbuttonplus.prefschanged" // Settings/Prefs -> SB：热重载参数与动作缓存
#define AT_NOTE_STATUS_REQ     "com.starmoor.actionbuttonplus.statusreq"    // Prefs -> SB：请求立即刷新运行状态位掩码
#define AT_NOTE_STATE          "com.starmoor.actionbuttonplus.state"        // SB -> Prefs：64-bit 运行状态位掩码
#define AT_NOTE_DIAG_REQ       "com.starmoor.actionbuttonplus.diag"         // AI/CLI -> SB：按需导出运行态 JSON 快照
#define AT_NOTE_LANG_CHANGED   "com.starmoor.actionbuttonplus.langchanged"  // Preferences 进程内：语言切换同步
#define AT_DIAG_SNAPSHOT_PATH  "/tmp/actionbuttonplus_diag.json"

// Preferences 进程内通知：从独立偏好页点进某个触发槽时，告知 Settings 融合模块直接切到对应分段
#define AT_LOCAL_OPEN_SLOT_NOTE @"com.starmoor.actionbuttonplus.openslot"

// SB -> Prefs 状态位掩码
#define ATSTATE_SB_ALIVE          (1ULL << 0) // SpringBoard 注入存活
#define ATSTATE_ENABLED           (1ULL << 1) // 总开关已开启
#define ATSTATE_BUTTON_HOOKED     (1ULL << 2) // 已检测到 SBRingerHardwareButton 实例（设备支持 Action Button）
#define ATSTATE_DOUBLE_CONFIGURED (1ULL << 3) // 已配置双击动作
#define ATSTATE_TRIPLE_CONFIGURED (1ULL << 4) // 已配置三击动作

// 触发槽枚举（与原生融合栏 UISegmentedControl 顺序一致）
typedef NS_ENUM(NSInteger, ATTriggerSlot) {
    ATSlotLong   = 0,
    ATSlotDouble = 1,
    ATSlotTriple = 2,
};

// 苹果原生 Action Button 在 com.apple.springboard 中的持久化键
#define AT_SB_DOMAIN           @"com.apple.springboard"
#define AT_SB_KEY_ARCHIVE      @"SBSystemActionConfiguredActionArchive"
#define AT_SB_KEY_SECTION      @"SBSystemActionSelectedSectionIdentifier"

// 本插件偏好键
#define ATKEY_ENABLED           "enabled"
#define ATKEY_DOUBLE_ARCHIVE    "doubleActionArchive"
#define ATKEY_DOUBLE_SECTION    "doubleSectionIdentifier"
#define ATKEY_DOUBLE_NAME       "doubleActionName"
#define ATKEY_TRIPLE_ARCHIVE    "tripleActionArchive"
#define ATKEY_TRIPLE_SECTION    "tripleSectionIdentifier"
#define ATKEY_TRIPLE_NAME       "tripleActionName"
#define ATKEY_MULTI_TAP_MS      "multiTapWindowMs"
#define ATKEY_PREVIEW_DELAY_MS  "previewDelayMs"
#define ATKEY_CUSTOM_LP_ENABLED "customLongPressEnabled"
#define ATKEY_CUSTOM_LP_MS      "customLongPressMs"
#define ATKEY_RESPECT_SUPPRESS  "respectSuppression"
#define ATKEY_ALLOW_SCREEN_OFF  "allowScreenOff"
#define ATKEY_ALLOW_LOCKED      "allowLocked"
#define ATKEY_SUPPRESS_COACHING "suppressCoaching"
#define ATKEY_TAP_HAPTIC        "tapHaptic"
#define ATKEY_DEBUG_LOG         "debugLog"
#define ATKEY_LANG              "language"

// 参数范围与默认值（SB / Prefs 同源）
#define ATMIN_MULTI_TAP_MS      200
#define ATMAX_MULTI_TAP_MS      500
#define ATSTEP_MULTI_TAP_MS     25
#define ATDEF_MULTI_TAP_MS      320

#define ATMIN_PREVIEW_DELAY_MS  0
#define ATMAX_PREVIEW_DELAY_MS  220
#define ATSTEP_PREVIEW_DELAY_MS 10
#define ATDEF_PREVIEW_DELAY_MS  120

#define ATMIN_CUSTOM_LP_MS      250
#define ATMAX_CUSTOM_LP_MS      800
#define ATSTEP_CUSTOM_LP_MS     25
#define ATDEF_CUSTOM_LP_MS      400

#define ATDEF_ENABLED           1
#define ATDEF_CUSTOM_LP_ENABLED 0
#define ATDEF_RESPECT_SUPPRESS  1
#define ATDEF_ALLOW_SCREEN_OFF  1
#define ATDEF_ALLOW_LOCKED      1
#define ATDEF_SUPPRESS_COACHING 1
#define ATDEF_TAP_HAPTIC        0
#define ATDEF_DEBUG_LOG         0

#ifdef __cplusplus
extern "C" {
#endif

// 数值裁剪与步进对齐
int ATClampInt(int v, int lo, int hi);
int ATRoundStepInt(double v, int lo, int hi, int step);

// CFPreferences 跨进程读写与热重载广播
NSDictionary *ATCopyLivePrefsDict(void);
BOOL ATReadPrefBool(CFStringRef key, BOOL defVal);
int ATReadPrefInt(CFStringRef key, int defVal, int lo, int hi);
void ATSetPrefValue(NSString *key, id value);
void ATNotifyPrefsChanged(void);
void ATWritePrefAndNotify(CFStringRef key, CFPropertyListRef val);

// 安全 Ivar 访问（遍历继承链）
id ATGetIvarObject(id obj, const char *name);
NSInteger ATGetIvarInteger(id obj, const char *name, NSInteger fallback);

// 触发槽偏好键映射
void ATSlotKeys(ATTriggerSlot slot,
                NSString *__autoreleasing *outArchiveKey,
                NSString *__autoreleasing *outSectionKey,
                NSString *__autoreleasing *outNameKey);

// VoiceShortcutClient / WFConfiguredStaccatoAction 编解码与展示名称提取
void ATEnsureVoiceShortcutClientLoaded(void);
NSSet<Class> *ATAllowedStaccatoClasses(void);
id ATUnarchiveStaccatoAction(NSData *data);
BOOL ATIsNothingStaccatoAction(id action);
NSData *ATArchiveNothingStaccatoAction(void);
NSString *ATExtractActionDisplayName(id action);
NSString *ATLocalizedSectionFallback(NSString *sectionIdentifier, BOOL isChinese);
NSString *ATDescribeStaccatoAction(NSData *archive,
                                   NSString *sectionFallback,
                                   NSString *cachedName,
                                   BOOL isChinese);

#ifdef __cplusplus
}
#endif
