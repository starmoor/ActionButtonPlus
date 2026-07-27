// ActionButtonPlus 跨进程共享实现：
// CFPreferences 读写、安全 Ivar 探测与 WFConfiguredStaccatoAction 编解码。

#import "ATCommon.h"
#import <objc/runtime.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <math.h>
#include <notify.h>

BOOL gATDebugLog = NO;

int ATClampInt(int v, int lo, int hi)
{
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

int ATRoundStepInt(double v, int lo, int hi, int step)
{
    if (!(v == v)) return lo; // NaN 防护
    int r = (step > 1) ? (int)(llround(v / (double)step) * step) : (int)llround(v);
    return ATClampInt(r, lo, hi);
}

#pragma mark - CFPreferences 跨进程读写

// 从 cfprefsd 内存直读最新偏好，避免异步落盘导致的跨进程读旧值竞态；
// SpringBoard 与 Preferences 在 roothide 下 HOME 路径不同，若 cfDict 为空则回退读取重定向路径下的偏好文件。
NSDictionary *ATCopyLivePrefsDict(void)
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

BOOL ATReadPrefBool(CFStringRef key, BOOL defVal)
{
    CFPreferencesAppSynchronize(CFSTR(AT_PREFS_DOMAIN));
    CFPropertyListRef v = CFPreferencesCopyAppValue(key, CFSTR(AT_PREFS_DOMAIN));
    if (!v) return defVal;
    id obj = CFBridgingRelease(v);
    if ([obj respondsToSelector:@selector(boolValue)]) {
        return [obj boolValue];
    }
    return defVal;
}

int ATReadPrefInt(CFStringRef key, int defVal, int lo, int hi)
{
    CFPreferencesAppSynchronize(CFSTR(AT_PREFS_DOMAIN));
    CFPropertyListRef v = CFPreferencesCopyAppValue(key, CFSTR(AT_PREFS_DOMAIN));
    if (!v) return defVal;
    id obj = CFBridgingRelease(v);
    if ([obj respondsToSelector:@selector(intValue)]) {
        return ATClampInt([obj intValue], lo, hi);
    }
    return defVal;
}

void ATSetPrefValue(NSString *key, id value)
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

void ATNotifyPrefsChanged(void)
{
    notify_post(AT_NOTE_PREFS_CHANGED);
}

void ATWritePrefAndNotify(CFStringRef key, CFPropertyListRef val)
{
    CFPreferencesSetValue(key, val, CFSTR(AT_PREFS_DOMAIN),
                          kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesAppSynchronize(CFSTR(AT_PREFS_DOMAIN));
    ATNotifyPrefsChanged();
}

#pragma mark - 安全 Ivar 访问

id ATGetIvarObject(id obj, const char *name)
{
    if (!obj || !name) return nil;
    Ivar ivar = NULL;
    for (Class cls = object_getClass(obj); cls && !ivar; cls = class_getSuperclass(cls)) {
        ivar = class_getInstanceVariable(cls, name);
    }
    if (!ivar) return nil;
    return object_getIvar(obj, ivar);
}

NSInteger ATGetIvarInteger(id obj, const char *name, NSInteger fallback)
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

void ATSlotKeys(ATTriggerSlot slot,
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

void ATEnsureVoiceShortcutClientLoaded(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (!objc_getClass("WFConfiguredStaccatoAction")) {
            dlopen("/System/Library/PrivateFrameworks/VoiceShortcutClient.framework/VoiceShortcutClient", RTLD_LAZY);
        }
    });
}

NSSet<Class> *ATAllowedStaccatoClasses(void)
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

id ATUnarchiveStaccatoAction(NSData *data)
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

BOOL ATIsNothingStaccatoAction(id action)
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

NSData *ATArchiveNothingStaccatoAction(void)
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

NSString *ATExtractActionDisplayName(id action)
{
    if (!action || ATIsNothingStaccatoAction(action)) return nil;
    if ([action respondsToSelector:@selector(name)]) {
        NSString *n = ((id (*)(id, SEL))objc_msgSend)(action, @selector(name));
        if ([n isKindOfClass:[NSString class]] && n.length > 0) return n;
    }
    return nil;
}

NSString *ATLocalizedSectionFallback(NSString *sectionIdentifier, BOOL isChinese)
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

NSString *ATDescribeStaccatoAction(NSData *archive,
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
