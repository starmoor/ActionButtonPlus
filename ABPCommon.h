// ActionButtonPlus 跨进程共享协议：
// SpringBoard（Tweak.x）、原生设置融合（ActionButtonPlusSettings.x）与独立设置页（ActionButtonPlusPrefs.m）
// 共用同一套域名、通知名、偏好键、参数范围与 WFConfiguredStaccatoAction 编解码辅助。

#pragma once

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <math.h>
#include <notify.h>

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
#define AT_NOTE_LANG_CHANGED   "com.starmoor.actionbuttonplus.langchanged"  // Preferences 进程内：语言切换同步

// Preferences 进程内通知：从独立偏好页点进某个触发槽时，告知 ActionButtonPlusSettings 直接切到对应分段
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

static inline int ATClampInt(int v, int lo, int hi)
{
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

static inline int ATRoundStepInt(double v, int lo, int hi, int step)
{
    if (!(v == v)) return lo; // NaN 防护
    int r = (step > 1) ? (int)(llround(v / (double)step) * step) : (int)llround(v);
    return ATClampInt(r, lo, hi);
}

#pragma mark - CFPreferences 跨进程读写

// 从 cfprefsd 内存直读最新偏好，避免异步落盘导致的跨进程读旧值竞态；
// SpringBoard 与 Preferences 在 roothide 下 HOME 路径不同，若 cfDict 为空则读取重定向路径下的偏好文件。
static inline NSDictionary *ATCopyLivePrefsDict(void)
{
    CFStringRef domain = CFSTR(AT_PREFS_DOMAIN);
    CFPreferencesAppSynchronize(domain);
    NSDictionary *cfDict = nil;
    CFDictionaryRef cfRef = CFPreferencesCopyMultiple(NULL, domain,
                                                      kCFPreferencesCurrentUser,
                                                      kCFPreferencesAnyHost);
    if (cfRef) {
        cfDict = CFBridgingRelease(cfRef);
    }

    NSString *jbPath = AT_JBROOT(@AT_PREFS_PATH);
    NSDictionary *jbDict = [NSDictionary dictionaryWithContentsOfFile:jbPath];
    if (jbDict.count > 0) {
        BOOL cfHasAct = (cfDict[@ATKEY_DOUBLE_ARCHIVE] != nil || cfDict[@ATKEY_TRIPLE_ARCHIVE] != nil);
        BOOL jbHasAct = (jbDict[@ATKEY_DOUBLE_ARCHIVE] != nil || jbDict[@ATKEY_TRIPLE_ARCHIVE] != nil);
        if (cfDict.count == 0 || (!cfHasAct && jbHasAct) || jbDict.count > cfDict.count) {
            return jbDict;
        }
    }
    if (cfDict.count > 0) return cfDict;
    return [NSDictionary dictionaryWithContentsOfFile:@AT_PREFS_PATH] ?: @{};
}

static inline void ATSetPrefValue(NSString *key, id value)
{
    if (!key) return;
    CFStringRef domain = CFSTR(AT_PREFS_DOMAIN);
    CFPreferencesSetValue((__bridge CFStringRef)key,
                          (__bridge CFPropertyListRef)value,
                          domain,
                          kCFPreferencesCurrentUser,
                          kCFPreferencesAnyHost);
    CFPreferencesAppSynchronize(domain);
}

static inline void ATNotifyPrefsChanged(void)
{
    notify_post(AT_NOTE_PREFS_CHANGED);
}

#pragma mark - 安全 Ivar 访问

static inline id ATGetIvarObject(id obj, const char *name)
{
    if (!obj || !name) return nil;
    Ivar ivar = NULL;
    for (Class cls = object_getClass(obj); cls && !ivar; cls = class_getSuperclass(cls)) {
        ivar = class_getInstanceVariable(cls, name);
    }
    if (!ivar) return nil;
    return object_getIvar(obj, ivar);
}

static inline NSInteger ATGetIvarInteger(id obj, const char *name, NSInteger fallback)
{
    if (!obj || !name) return fallback;
    Ivar ivar = NULL;
    for (Class cls = object_getClass(obj); cls && !ivar; cls = class_getSuperclass(cls)) {
        ivar = class_getInstanceVariable(cls, name);
    }
    if (!ivar) return fallback;
    ptrdiff_t offset = ivar_getOffset(ivar);
    const char *enc = ivar_getTypeEncoding(ivar);
    uint8_t *ptr = (uint8_t *)(__bridge void *)obj + offset;
    if (!enc) return fallback;
    if (enc[0] == 'q') return (NSInteger)(*(long long *)ptr);
    if (enc[0] == 'Q') return (NSInteger)(*(unsigned long long *)ptr);
    if (enc[0] == 'i') return (NSInteger)(*(int *)ptr);
    if (enc[0] == 'I') return (NSInteger)(*(unsigned int *)ptr);
    if (enc[0] == 'l') return (NSInteger)(*(long *)ptr);
    if (enc[0] == 'L') return (NSInteger)(*(unsigned long *)ptr);
    return fallback;
}

#pragma mark - 触发槽键映射

static inline void ATSlotKeys(ATTriggerSlot slot,
                              NSString *__autoreleasing *outArchiveKey,
                              NSString *__autoreleasing *outSectionKey,
                              NSString *__autoreleasing *outNameKey)
{
    if (slot == ATSlotDouble) {
        if (outArchiveKey) *outArchiveKey = @ATKEY_DOUBLE_ARCHIVE;
        if (outSectionKey) *outSectionKey = @ATKEY_DOUBLE_SECTION;
        if (outNameKey)    *outNameKey    = @ATKEY_DOUBLE_NAME;
    } else if (slot == ATSlotTriple) {
        if (outArchiveKey) *outArchiveKey = @ATKEY_TRIPLE_ARCHIVE;
        if (outSectionKey) *outSectionKey = @ATKEY_TRIPLE_SECTION;
        if (outNameKey)    *outNameKey    = @ATKEY_TRIPLE_NAME;
    } else {
        if (outArchiveKey) *outArchiveKey = nil;
        if (outSectionKey) *outSectionKey = nil;
        if (outNameKey)    *outNameKey    = nil;
    }
}

#pragma mark - VoiceShortcutClient / WFConfiguredStaccatoAction 辅助

static inline void ATEnsureVoiceShortcutClientLoaded(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (!objc_getClass("WFConfiguredStaccatoAction")) {
            dlopen("/System/Library/PrivateFrameworks/VoiceShortcutClient.framework/VoiceShortcutClient", RTLD_LAZY);
        }
    });
}

static inline NSSet<Class> *ATAllowedStaccatoClasses(void)
{
    static NSSet<Class> *sClasses = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        ATEnsureVoiceShortcutClientLoaded();
        const char *names[] = {
            "WFConfiguredStaccatoAction",
            "WFConfiguredSystemAction",
            "WFConfiguredStaccatoIntentAction",
            "WFConfiguredStaccatoWorkflowAction",
            "WFConfiguredStaccatoNothingAction",
            "WFConfiguredStaccatoTopHitAction",
            "WFConfiguredActionButtonIntentAction",
            "WFConfiguredActionButtonWorkflowAction",
            "WFConfiguredActionButtonNothingAction",
            "WFConfiguredActionButtonContextualAction",
            "WFConfiguredSystemNothingAction",
            "WFConfiguredSystemControlAction",
        };
        NSMutableSet<Class> *set = [NSMutableSet set];
        for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
            Class c = objc_getClass(names[i]);
            if (c) [set addObject:c];
        }
        sClasses = [set copy];
    });
    return sClasses;
}

static inline id ATUnarchiveStaccatoAction(NSData *data)
{
    if (![data isKindOfClass:[NSData class]] || data.length == 0) return nil;
    ATEnsureVoiceShortcutClientLoaded();
    NSSet<Class> *classes = ATAllowedStaccatoClasses();
    NSError *err = nil;
    id action = nil;
    if (classes.count > 0) {
        action = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:&err];
    }
    if (!action) {
        Class baseCls = objc_getClass("WFConfiguredStaccatoAction");
        if (baseCls) {
            action = [NSKeyedUnarchiver unarchivedObjectOfClass:baseCls fromData:data error:nil];
        }
    }
    return action;
}

static inline BOOL ATIsNothingStaccatoAction(id action)
{
    if (!action) return YES;
    const char *nothingNames[] = {
        "WFConfiguredStaccatoNothingAction",
        "WFConfiguredActionButtonNothingAction",
        "WFConfiguredSystemNothingAction",
    };
    for (size_t i = 0; i < sizeof(nothingNames) / sizeof(nothingNames[0]); i++) {
        Class c = objc_getClass(nothingNames[i]);
        if (c && [action isKindOfClass:c]) return YES;
    }
    if ([action respondsToSelector:@selector(sectionIdentifier)]) {
        NSString *sec = ((id (*)(id, SEL))objc_msgSend)(action, @selector(sectionIdentifier));
        if ([sec isKindOfClass:[NSString class]] && [sec isEqualToString:@"Nothing"]) {
            return YES;
        }
    }
    return NO;
}

static inline NSData *ATArchiveNothingStaccatoAction(void)
{
    static NSData *sCachedNothingArchive = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        ATEnsureVoiceShortcutClientLoaded();
        const char *nothingNames[] = {
            "WFConfiguredActionButtonNothingAction",
            "WFConfiguredStaccatoNothingAction",
        };
        for (size_t i = 0; i < sizeof(nothingNames) / sizeof(nothingNames[0]); i++) {
            Class c = objc_getClass(nothingNames[i]);
            if (!c) continue;
            id obj = [[c alloc] init];
            if (!obj) continue;
            NSData *data = [NSKeyedArchiver archivedDataWithRootObject:obj requiringSecureCoding:YES error:nil];
            if (data.length > 0) {
                sCachedNothingArchive = data;
                break;
            }
        }
    });
    return sCachedNothingArchive;
}

static inline NSString *ATExtractActionDisplayName(id action)
{
    if (!action || ATIsNothingStaccatoAction(action)) return nil;
    if ([action respondsToSelector:@selector(name)]) {
        NSString *n = ((id (*)(id, SEL))objc_msgSend)(action, @selector(name));
        if ([n isKindOfClass:[NSString class]] && n.length > 0) return n;
    }
    return nil;
}

static inline NSString *ATLocalizedSectionFallback(NSString *sectionIdentifier, BOOL isChinese)
{
    if (![sectionIdentifier isKindOfClass:[NSString class]] || sectionIdentifier.length == 0) {
        return nil;
    }
    if ([sectionIdentifier isEqualToString:@"Nothing"]) {
        return isChinese ? @"未设置" : @"Not Set";
    }
    if ([sectionIdentifier isEqualToString:@"SilentMode"]) {
        return isChinese ? @"静音模式" : @"Silent Mode";
    }
    if ([sectionIdentifier isEqualToString:@"Focus"]) {
        return isChinese ? @"专注模式" : @"Focus";
    }
    if ([sectionIdentifier isEqualToString:@"Camera"]) {
        return isChinese ? @"相机" : @"Camera";
    }
    if ([sectionIdentifier isEqualToString:@"Flashlight"]) {
        return isChinese ? @"手电筒" : @"Flashlight";
    }
    if ([sectionIdentifier isEqualToString:@"VoiceMemos"] || [sectionIdentifier isEqualToString:@"VoiceMemo"]) {
        return isChinese ? @"语音备忘录" : @"Voice Memo";
    }
    if ([sectionIdentifier isEqualToString:@"Translate"]) {
        return isChinese ? @"翻译" : @"Translate";
    }
    if ([sectionIdentifier isEqualToString:@"Magnifier"]) {
        return isChinese ? @"放大器" : @"Magnifier";
    }
    if ([sectionIdentifier isEqualToString:@"Shortcuts"]) {
        return isChinese ? @"快捷指令" : @"Shortcuts";
    }
    if ([sectionIdentifier isEqualToString:@"Accessibility"]) {
        return isChinese ? @"辅助功能" : @"Accessibility";
    }
    if ([sectionIdentifier isEqualToString:@"RecognizeMusic"]) {
        return isChinese ? @"识别音乐" : @"Recognize Music";
    }
    if ([sectionIdentifier isEqualToString:@"Controls"]) {
        return isChinese ? @"控制" : @"Controls";
    }
    return sectionIdentifier;
}

static inline NSString *ATDescribeStaccatoAction(NSData *archive,
                                                 NSString *sectionFallback,
                                                 NSString *cachedName,
                                                 BOOL isChinese)
{
    id action = ATUnarchiveStaccatoAction(archive);
    if (action) {
        if (ATIsNothingStaccatoAction(action)) {
            return isChinese ? @"未设置" : @"Not Set";
        }
        NSString *name = ATExtractActionDisplayName(action);
        if (name.length > 0) return name;
        if ([action respondsToSelector:@selector(sectionIdentifier)]) {
            NSString *sec = ((id (*)(id, SEL))objc_msgSend)(action, @selector(sectionIdentifier));
            NSString *secName = ATLocalizedSectionFallback(sec, isChinese);
            if (secName.length > 0) return secName;
        }
    }
    if ([cachedName isKindOfClass:[NSString class]] && cachedName.length > 0) {
        return cachedName;
    }
    NSString *secName = ATLocalizedSectionFallback(sectionFallback, isChinese);
    if (secName.length > 0) return secName;
    return isChinese ? @"未设置" : @"Not Set";
}
