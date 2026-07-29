// ActionButtonPlus Preferences 侧 Hook 薄胶水层：
// 仅负责安装 NSUserDefaults / CFPreferences 与 ActionButtonSettings Bundle Hook，
// 将读写路由委托给 ATSlotStoreRouter，将 3D 界面融合委托给 ATNativeOverlayController。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <substrate.h>
#import <objc/runtime.h>

#import "ATCommon.h"
#import "ATSlotStoreRouter.h"
#import "ATNativeOverlayController.h"

static const void * const kATIsSBDefaultsKey = &kATIsSBDefaultsKey;
static BOOL gActionButtonHooked = NO;

static IMP o_defaultsInitSuite    = NULL;
static IMP o_defaultsObjectForKey = NULL;
static IMP o_defaultsDataForKey   = NULL;
static IMP o_defaultsStringForKey = NULL;
static IMP o_defaultsSetObject    = NULL;
static IMP o_defaultsSetURL       = NULL;
static IMP o_defaultsSetValue     = NULL;
static IMP o_defaultsRemoveObject = NULL;

static CFPropertyListRef (*o_CFPreferencesCopyAppValue)(CFStringRef, CFStringRef) = NULL;
static CFPropertyListRef (*o_CFPreferencesCopyValue)(CFStringRef, CFStringRef, CFStringRef, CFStringRef) = NULL;
static void (*o_CFPreferencesSetAppValue)(CFStringRef, CFPropertyListRef, CFStringRef) = NULL;
static void (*o_CFPreferencesSetValue)(CFStringRef, CFPropertyListRef, CFStringRef, CFStringRef, CFStringRef) = NULL;
static void (*o_CFPreferencesSetMultiple)(CFDictionaryRef, CFArrayRef, CFStringRef, CFStringRef, CFStringRef) = NULL;

static IMP o_ABViewDidLoad       = NULL;
static IMP o_ABViewWillAppear    = NULL;
static IMP o_ABViewWillDisappear = NULL;

#pragma mark - NSUserDefaults Hooks

static id H_defaultsInitSuite(id self, SEL _cmd, NSString *suitename)
{
    id ret = ((id (*)(id, SEL, id))o_defaultsInitSuite)(self, _cmd, suitename);
    if (ret && [suitename isKindOfClass:[NSString class]] && [suitename isEqualToString:AT_SB_DOMAIN]) {
        objc_setAssociatedObject(ret, kATIsSBDefaultsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return ret;
}

static id H_defaultsObjectForKey(id self, SEL _cmd, NSString *key)
{
    if (ATSlotRouterShouldRouteDefaultsKey(self, key)) {
        return ATSlotRouterReadValue(key);
    }
    return ((id (*)(id, SEL, id))o_defaultsObjectForKey)(self, _cmd, key);
}

static NSData *H_defaultsDataForKey(id self, SEL _cmd, NSString *key)
{
    if (ATSlotRouterShouldRouteDefaultsKey(self, key)) {
        id v = ATSlotRouterReadValue(key);
        return [v isKindOfClass:[NSData class]] ? (NSData *)v : nil;
    }
    return ((NSData *(*)(id, SEL, id))o_defaultsDataForKey)(self, _cmd, key);
}

static NSString *H_defaultsStringForKey(id self, SEL _cmd, NSString *key)
{
    if (ATSlotRouterShouldRouteDefaultsKey(self, key)) {
        id v = ATSlotRouterReadValue(key);
        return [v isKindOfClass:[NSString class]] ? (NSString *)v : nil;
    }
    return ((NSString *(*)(id, SEL, id))o_defaultsStringForKey)(self, _cmd, key);
}

static void H_defaultsSetObject(id self, SEL _cmd, id value, NSString *key)
{
    if (ATSlotRouterShouldRouteDefaultsKey(self, key)) {
        ATSlotRouterWriteValue(value, key);
        return;
    }
    ((void (*)(id, SEL, id, id))o_defaultsSetObject)(self, _cmd, value, key);
}

static void H_defaultsSetURL(id self, SEL _cmd, NSURL *url, NSString *key)
{
    if (ATSlotRouterShouldRouteDefaultsKey(self, key)) {
        // Swift UserDefaults.set(nil, forKey:) 会路由到 setURL:nil forKey:
        ATSlotRouterWriteValue(nil, key);
        return;
    }
    ((void (*)(id, SEL, id, id))o_defaultsSetURL)(self, _cmd, url, key);
}

static void H_defaultsSetValue(id self, SEL _cmd, id value, NSString *key)
{
    if (ATSlotRouterShouldRouteDefaultsKey(self, key)) {
        ATSlotRouterWriteValue(value, key);
        return;
    }
    ((void (*)(id, SEL, id, id))o_defaultsSetValue)(self, _cmd, value, key);
}

static void H_defaultsRemoveObject(id self, SEL _cmd, NSString *key)
{
    if (ATSlotRouterShouldRouteDefaultsKey(self, key)) {
        ATSlotRouterWriteValue(nil, key);
        return;
    }
    ((void (*)(id, SEL, id))o_defaultsRemoveObject)(self, _cmd, key);
}

#pragma mark - CFPreferences C-API Hooks

static CFPropertyListRef H_CFPreferencesCopyAppValue(CFStringRef key, CFStringRef appID)
{
    if (ATSlotRouterShouldRouteCFKey(key, appID)) {
        id v = ATSlotRouterReadValue((__bridge NSString *)key);
        return v ? CFBridgingRetain(v) : NULL;
    }
    return o_CFPreferencesCopyAppValue(key, appID);
}

static CFPropertyListRef H_CFPreferencesCopyValue(CFStringRef key, CFStringRef appID,
                                                  CFStringRef userName, CFStringRef hostName)
{
    if (ATSlotRouterShouldRouteCFKey(key, appID)) {
        id v = ATSlotRouterReadValue((__bridge NSString *)key);
        return v ? CFBridgingRetain(v) : NULL;
    }
    return o_CFPreferencesCopyValue(key, appID, userName, hostName);
}

static void H_CFPreferencesSetAppValue(CFStringRef key, CFPropertyListRef value, CFStringRef appID)
{
    if (ATSlotRouterShouldRouteCFKey(key, appID)) {
        ATSlotRouterWriteValue((__bridge id)value, (__bridge NSString *)key);
        return;
    }
    o_CFPreferencesSetAppValue(key, value, appID);
}

static void H_CFPreferencesSetValue(CFStringRef key, CFPropertyListRef value, CFStringRef appID,
                                    CFStringRef userName, CFStringRef hostName)
{
    if (ATSlotRouterShouldRouteCFKey(key, appID)) {
        ATSlotRouterWriteValue((__bridge id)value, (__bridge NSString *)key);
        return;
    }
    o_CFPreferencesSetValue(key, value, appID, userName, hostName);
}

static void H_CFPreferencesSetMultiple(CFDictionaryRef keysToSet, CFArrayRef keysToRemove,
                                       CFStringRef appID, CFStringRef userName, CFStringRef hostName)
{
    NSDictionary *remSet = nil;
    NSArray *remArr = nil;
    if (ATSlotRouterFilterCFSetMultiple(keysToSet, keysToRemove, appID, &remSet, &remArr)) {
        if (remSet.count == 0 && remArr.count == 0) return;
        o_CFPreferencesSetMultiple(remSet.count ? (__bridge CFDictionaryRef)remSet : NULL,
                                   remArr.count ? (__bridge CFArrayRef)remArr : NULL,
                                   appID, userName, hostName);
        return;
    }
    o_CFPreferencesSetMultiple(keysToSet, keysToRemove, appID, userName, hostName);
}

#pragma mark - ActionButtonSettings Bundle Hooks

static void H_ABViewDidLoad(UIViewController *self, SEL _cmd)
{
    ATNativeOverlayHandleViewDidLoad(self);
}

static void H_ABViewWillAppear(UIViewController *self, SEL _cmd, BOOL animated)
{
    ((void (*)(id, SEL, BOOL))o_ABViewWillAppear)(self, _cmd, animated);
    ATNativeOverlayHandleViewWillAppear(self);
}

static void H_ABViewWillDisappear(UIViewController *self, SEL _cmd, BOOL animated)
{
    ((void (*)(id, SEL, BOOL))o_ABViewWillDisappear)(self, _cmd, animated);
    ATNativeOverlayHandleViewWillDisappear(self);
}

static void ATTryHookActionButtonBundle(NSBundle *bundle)
{
    if (gActionButtonHooked || !bundle) return;
    NSString *bid = bundle.bundleIdentifier;
    NSString *name = bundle.bundlePath.lastPathComponent;
    if (![bid isEqualToString:@"com.apple.settingsandcoreapps.ActionButtonSettings"] &&
        ![name isEqualToString:@"ActionButtonSettings.bundle"]) {
        return;
    }

    Class cls = [bundle principalClass] ?: objc_getClass("ActionButtonSettings");
    if (!cls) return;

    MSHookMessageEx(cls, @selector(viewDidLoad), (IMP)H_ABViewDidLoad, &o_ABViewDidLoad);
    MSHookMessageEx(cls, @selector(viewWillAppear:), (IMP)H_ABViewWillAppear, &o_ABViewWillAppear);
    MSHookMessageEx(cls, @selector(viewWillDisappear:), (IMP)H_ABViewWillDisappear, &o_ABViewWillDisappear);
    ATNativeOverlayRegisterOrigViewDidLoad(o_ABViewDidLoad);
    gActionButtonHooked = YES;
}

#pragma mark - 构造入口

%ctor
{
    @autoreleasepool {
        Class udCls = [NSUserDefaults class];
        MSHookMessageEx(udCls, @selector(initWithSuiteName:),
                        (IMP)H_defaultsInitSuite, &o_defaultsInitSuite);
        MSHookMessageEx(udCls, @selector(objectForKey:),
                        (IMP)H_defaultsObjectForKey, &o_defaultsObjectForKey);
        MSHookMessageEx(udCls, @selector(dataForKey:),
                        (IMP)H_defaultsDataForKey, &o_defaultsDataForKey);
        MSHookMessageEx(udCls, @selector(stringForKey:),
                        (IMP)H_defaultsStringForKey, &o_defaultsStringForKey);
        MSHookMessageEx(udCls, @selector(setObject:forKey:),
                        (IMP)H_defaultsSetObject, &o_defaultsSetObject);
        MSHookMessageEx(udCls, @selector(setURL:forKey:),
                        (IMP)H_defaultsSetURL, &o_defaultsSetURL);
        MSHookMessageEx(udCls, @selector(setValue:forKey:),
                        (IMP)H_defaultsSetValue, &o_defaultsSetValue);
        MSHookMessageEx(udCls, @selector(removeObjectForKey:),
                        (IMP)H_defaultsRemoveObject, &o_defaultsRemoveObject);

        MSHookFunction((void *)CFPreferencesCopyAppValue,
                       (void *)H_CFPreferencesCopyAppValue,
                       (void **)&o_CFPreferencesCopyAppValue);
        MSHookFunction((void *)CFPreferencesCopyValue,
                       (void *)H_CFPreferencesCopyValue,
                       (void **)&o_CFPreferencesCopyValue);
        MSHookFunction((void *)CFPreferencesSetAppValue,
                       (void *)H_CFPreferencesSetAppValue,
                       (void **)&o_CFPreferencesSetAppValue);
        MSHookFunction((void *)CFPreferencesSetValue,
                       (void *)H_CFPreferencesSetValue,
                       (void **)&o_CFPreferencesSetValue);
        MSHookFunction((void *)CFPreferencesSetMultiple,
                       (void *)H_CFPreferencesSetMultiple,
                       (void **)&o_CFPreferencesSetMultiple);

        [[NSNotificationCenter defaultCenter] addObserverForName:NSBundleDidLoadNotification
                                                          object:nil
                                                           queue:nil
                                                      usingBlock:^(NSNotification *note) {
            if ([note.object isKindOfClass:[NSBundle class]]) {
                ATTryHookActionButtonBundle((NSBundle *)note.object);
            }
        }];

        [[NSNotificationCenter defaultCenter] addObserverForName:AT_LOCAL_OPEN_SLOT_NOTE
                                                          object:nil
                                                           queue:nil
                                                      usingBlock:^(NSNotification *note) {
            id slotObj = note.userInfo[@"slot"];
            if ([slotObj isKindOfClass:[NSNumber class]]) {
                NSInteger s = [(NSNumber *)slotObj integerValue];
                if (s >= ATSlotLong && s <= ATSlotTriple) {
                    ATNativeOverlaySetPendingInitialSlot((ATTriggerSlot)s);
                }
            }
        }];

        for (NSBundle *b in [NSBundle allBundles]) {
            ATTryHookActionButtonBundle(b);
        }
    }
}
