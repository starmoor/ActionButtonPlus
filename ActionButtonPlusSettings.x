// ActionButtonPlus（动作多击）Preferences 侧融合注入：
// 将「长按 | 双击 | 三击」触发器切换器直接嵌入系统原生「设置 → 动作按钮」3D 界面顶部导航栏，
// 切换分段时透明路由 NSUserDefaults("com.apple.springboard") 对 Staccato 键的读写，
// 实现 100% 复用苹果原生动作选择器与 3D 预览而绝不破坏原生长按配置。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <substrate.h>
#import <objc/runtime.h>
#import <objc/message.h>

#include "ABPCommon.h"
#include "ABPLoc.h"

static const void * const kATIsSBDefaultsKey  = &kATIsSBDefaultsKey;
static const void * const kATSegControlKey    = &kATSegControlKey;
static const void * const kATGearButtonKey    = &kATGearButtonKey;

static ATTriggerSlot gActiveEditingSlot = ATSlotLong;
static NSInteger     gPendingInitialSlot = -1;
static BOOL          gActionButtonHooked = NO;
static __weak UIViewController *gActiveActionButtonVC = nil;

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

static IMP o_ABViewDidLoad        = NULL;
static IMP o_ABViewWillAppear     = NULL;
static IMP o_ABViewWillDisappear  = NULL;

#pragma mark - 偏好读取辅助

static BOOL ATIsTweakEnabled(void)
{
    NSDictionary *p = ATCopyLivePrefsDict();
    return [p[@ATKEY_ENABLED] ?: @ATDEF_ENABLED boolValue];
}

static BOOL ATShouldRouteKeyForSlot(id defaults, NSString *key)
{
    (void)defaults;
    if (gActiveEditingSlot != ATSlotDouble && gActiveEditingSlot != ATSlotTriple) return NO;
    if (![key isKindOfClass:[NSString class]]) return NO;
    return [key isEqualToString:AT_SB_KEY_ARCHIVE] || [key isEqualToString:AT_SB_KEY_SECTION];
}

static BOOL ATShouldRouteCFKey(CFStringRef key, CFStringRef appID)
{
    if (gActiveEditingSlot != ATSlotDouble && gActiveEditingSlot != ATSlotTriple) return NO;
    if (!key || !appID) return NO;
    if (!CFEqual(appID, (__bridge CFStringRef)AT_SB_DOMAIN)) return NO;
    return CFEqual(key, (__bridge CFStringRef)AT_SB_KEY_ARCHIVE) ||
           CFEqual(key, (__bridge CFStringRef)AT_SB_KEY_SECTION);
}

static id ATReadSlotDefaultsValue(NSString *key)
{
    NSString *archKey = nil, *secKey = nil, *nameKey = nil;
    ATSlotKeys(gActiveEditingSlot, &archKey, &secKey, &nameKey);
    NSDictionary *p = ATCopyLivePrefsDict();

    if ([key isEqualToString:AT_SB_KEY_ARCHIVE]) {
        id arch = p[archKey];
        if ([arch isKindOfClass:[NSData class]] && [(NSData *)arch length] > 0) {
            return arch;
        }
        return ATArchiveNothingStaccatoAction();
    }
    if ([key isEqualToString:AT_SB_KEY_SECTION]) {
        id sec = p[secKey];
        if ([sec isKindOfClass:[NSString class]] && [(NSString *)sec length] > 0) {
            return sec;
        }
        // 未覆盖选区时必须返回 nil，不能返回 @"Nothing"（否则 ActionStore 会覆盖掉已存的 Archive）
        return nil;
    }
    return nil;
}

static void ATWriteSlotDefaultsValue(id value, NSString *key)
{
    NSString *archKey = nil, *secKey = nil, *nameKey = nil;
    ATSlotKeys(gActiveEditingSlot, &archKey, &secKey, &nameKey);
    if (!archKey) return;

    id storeVal = (value && value != [NSNull null]) ? value : nil;

    if ([key isEqualToString:AT_SB_KEY_ARCHIVE]) {
        if ([storeVal isKindOfClass:[NSData class]] && [(NSData *)storeVal length] > 0) {
            id act = ATUnarchiveStaccatoAction((NSData *)storeVal);
            if (act && ATIsNothingStaccatoAction(act)) {
                ATSetPrefValue(archKey, nil);
                ATSetPrefValue(nameKey, nil);
            } else {
                ATSetPrefValue(archKey, storeVal);
                NSString *dispName = ATExtractActionDisplayName(act);
                ATSetPrefValue(nameKey, dispName);
            }
        } else {
            ATSetPrefValue(archKey, nil);
            ATSetPrefValue(nameKey, nil);
        }
        ATNotifyPrefsChanged();
        return;
    }

    if ([key isEqualToString:AT_SB_KEY_SECTION]) {
        if ([storeVal isKindOfClass:[NSString class]] && [(NSString *)storeVal length] > 0) {
            ATSetPrefValue(secKey, storeVal);
        } else {
            ATSetPrefValue(secKey, nil);
        }
        ATNotifyPrefsChanged();
    }
}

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
    if (ATShouldRouteKeyForSlot(self, key)) {
        return ATReadSlotDefaultsValue(key);
    }
    return ((id (*)(id, SEL, id))o_defaultsObjectForKey)(self, _cmd, key);
}

static NSData *H_defaultsDataForKey(id self, SEL _cmd, NSString *key)
{
    if (ATShouldRouteKeyForSlot(self, key)) {
        id v = ATReadSlotDefaultsValue(key);
        return [v isKindOfClass:[NSData class]] ? (NSData *)v : nil;
    }
    return ((NSData *(*)(id, SEL, id))o_defaultsDataForKey)(self, _cmd, key);
}

static NSString *H_defaultsStringForKey(id self, SEL _cmd, NSString *key)
{
    if (ATShouldRouteKeyForSlot(self, key)) {
        id v = ATReadSlotDefaultsValue(key);
        return [v isKindOfClass:[NSString class]] ? (NSString *)v : nil;
    }
    return ((NSString *(*)(id, SEL, id))o_defaultsStringForKey)(self, _cmd, key);
}

static void H_defaultsSetObject(id self, SEL _cmd, id value, NSString *key)
{
    if (ATShouldRouteKeyForSlot(self, key)) {
        ATWriteSlotDefaultsValue(value, key);
        return;
    }
    ((void (*)(id, SEL, id, id))o_defaultsSetObject)(self, _cmd, value, key);
}

static void H_defaultsSetURL(id self, SEL _cmd, NSURL *url, NSString *key)
{
    if (ATShouldRouteKeyForSlot(self, key)) {
        // Swift UserDefaults.set(nil, forKey:) 会路由到 setURL:nil forKey:
        ATWriteSlotDefaultsValue(nil, key);
        return;
    }
    ((void (*)(id, SEL, id, id))o_defaultsSetURL)(self, _cmd, url, key);
}

static void H_defaultsSetValue(id self, SEL _cmd, id value, NSString *key)
{
    if (ATShouldRouteKeyForSlot(self, key)) {
        ATWriteSlotDefaultsValue(value, key);
        return;
    }
    ((void (*)(id, SEL, id, id))o_defaultsSetValue)(self, _cmd, value, key);
}

static void H_defaultsRemoveObject(id self, SEL _cmd, NSString *key)
{
    if (ATShouldRouteKeyForSlot(self, key)) {
        ATWriteSlotDefaultsValue(nil, key);
        return;
    }
    ((void (*)(id, SEL, id))o_defaultsRemoveObject)(self, _cmd, key);
}

#pragma mark - CFPreferences C-API Hooks

static CFPropertyListRef H_CFPreferencesCopyAppValue(CFStringRef key, CFStringRef appID)
{
    if (ATShouldRouteCFKey(key, appID)) {
        id v = ATReadSlotDefaultsValue((__bridge NSString *)key);
        return v ? CFBridgingRetain(v) : NULL;
    }
    return o_CFPreferencesCopyAppValue(key, appID);
}

static CFPropertyListRef H_CFPreferencesCopyValue(CFStringRef key, CFStringRef appID,
                                                  CFStringRef userName, CFStringRef hostName)
{
    if (ATShouldRouteCFKey(key, appID)) {
        id v = ATReadSlotDefaultsValue((__bridge NSString *)key);
        return v ? CFBridgingRetain(v) : NULL;
    }
    return o_CFPreferencesCopyValue(key, appID, userName, hostName);
}

static void H_CFPreferencesSetAppValue(CFStringRef key, CFPropertyListRef value, CFStringRef appID)
{
    if (ATShouldRouteCFKey(key, appID)) {
        ATWriteSlotDefaultsValue((__bridge id)value, (__bridge NSString *)key);
        return;
    }
    o_CFPreferencesSetAppValue(key, value, appID);
}

static void H_CFPreferencesSetValue(CFStringRef key, CFPropertyListRef value, CFStringRef appID,
                                    CFStringRef userName, CFStringRef hostName)
{
    if (ATShouldRouteCFKey(key, appID)) {
        ATWriteSlotDefaultsValue((__bridge id)value, (__bridge NSString *)key);
        return;
    }
    o_CFPreferencesSetValue(key, value, appID, userName, hostName);
}

static void H_CFPreferencesSetMultiple(CFDictionaryRef keysToSet, CFArrayRef keysToRemove,
                                       CFStringRef appID, CFStringRef userName, CFStringRef hostName)
{
    if ((gActiveEditingSlot == ATSlotDouble || gActiveEditingSlot == ATSlotTriple) &&
        appID && CFEqual(appID, (__bridge CFStringRef)AT_SB_DOMAIN)) {
        NSDictionary *srcSet = (__bridge NSDictionary *)keysToSet;
        NSArray *srcRem = (__bridge NSArray *)keysToRemove;
        NSMutableDictionary *remSet = srcSet ? [NSMutableDictionary dictionaryWithCapacity:srcSet.count] : nil;
        NSMutableArray *remArr = srcRem ? [NSMutableArray arrayWithCapacity:srcRem.count] : nil;
        BOOL intercepted = NO;

        for (id k in srcSet) {
            if ([k isKindOfClass:[NSString class]] &&
                ([k isEqualToString:AT_SB_KEY_ARCHIVE] || [k isEqualToString:AT_SB_KEY_SECTION])) {
                ATWriteSlotDefaultsValue(srcSet[k], (NSString *)k);
                intercepted = YES;
            } else if (remSet) {
                remSet[k] = srcSet[k];
            }
        }
        for (id k in srcRem) {
            if ([k isKindOfClass:[NSString class]] &&
                ([k isEqualToString:AT_SB_KEY_ARCHIVE] || [k isEqualToString:AT_SB_KEY_SECTION])) {
                ATWriteSlotDefaultsValue(nil, (NSString *)k);
                intercepted = YES;
            } else if (remArr) {
                [remArr addObject:k];
            }
        }
        if (intercepted) {
            if (remSet.count == 0 && remArr.count == 0) return;
            o_CFPreferencesSetMultiple(remSet.count ? (__bridge CFDictionaryRef)remSet : NULL,
                                       remArr.count ? (__bridge CFArrayRef)remArr : NULL,
                                       appID, userName, hostName);
            return;
        }
    }
    o_CFPreferencesSetMultiple(keysToSet, keysToRemove, appID, userName, hostName);
}

#pragma mark - 原生「动作按钮」界面融合（导航栏触发器分段 + 偏好入口）

@interface ATActionButtonNavHelper : NSObject
+ (instancetype)sharedHelper;
- (void)segmentChanged:(UISegmentedControl *)seg;
- (void)openPrefsTapped:(id)sender;
@end

static void ATUpdateNavigationControls(UIViewController *vc);

static void ATSwitchToSlot(UIViewController *vc, ATTriggerSlot newSlot)
{
    if (!vc || newSlot == gActiveEditingSlot || !o_ABViewDidLoad) return;

    // 1. 必须先在旧槽位下卸载旧子控制器，避免收尾保存串写到新槽位
    NSArray<UIViewController *> *children = [vc.childViewControllers copy];
    for (UIViewController *oldChild in children) {
        [oldChild willMoveToParentViewController:nil];
        [oldChild.view removeFromSuperview];
        [oldChild removeFromParentViewController];
    }

    // 2. 切换活动槽位，并复用原生 ActionButtonSettings viewDidLoad 重建子控制器
    gActiveEditingSlot = newSlot;

    [UIView transitionWithView:vc.view
                      duration:0.18
                       options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowAnimatedContent
                    animations:^{
        ((void (*)(id, SEL))o_ABViewDidLoad)(vc, @selector(viewDidLoad));
    } completion:nil];

    UIViewController *newChild = vc.childViewControllers.lastObject;
    if (newChild) {
        BOOL appeared = NO;
        Ivar iv = class_getInstanceVariable([newChild class], "isAppeared");
        if (iv) {
            uint8_t *p = (uint8_t *)(__bridge void *)newChild + ivar_getOffset(iv);
            appeared = (*p != 0);
        }
        if (!appeared) {
            [newChild beginAppearanceTransition:YES animated:NO];
            [newChild endAppearanceTransition];
        }
    }

    ATUpdateNavigationControls(vc);
}

static void ATUpdateNavigationControls(UIViewController *vc)
{
    if (!vc) return;
    ATInvalidateLangCache();

    BOOL enabled = ATIsTweakEnabled();
    if (!enabled) {
        if (vc.navigationItem.titleView &&
            vc.navigationItem.titleView == objc_getAssociatedObject(vc, kATSegControlKey)) {
            vc.navigationItem.titleView = nil;
        }
        if (vc.navigationItem.rightBarButtonItem &&
            vc.navigationItem.rightBarButtonItem == objc_getAssociatedObject(vc, kATGearButtonKey)) {
            vc.navigationItem.rightBarButtonItem = nil;
        }
        if (gActiveEditingSlot != ATSlotLong) {
            ATSwitchToSlot(vc, ATSlotLong);
        }
        return;
    }

    UISegmentedControl *seg = objc_getAssociatedObject(vc, kATSegControlKey);
    NSArray<NSString *> *titles = @[
        ATLoc(@"长按", @"Hold"),
        ATLoc(@"双击", @"Double"),
        ATLoc(@"三击", @"Triple"),
    ];
    if (!seg) {
        seg = [[UISegmentedControl alloc] initWithItems:titles];
        seg.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        seg.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
        seg.selectedSegmentTintColor = [UIColor colorWithWhite:1.0 alpha:0.24];
        [seg setTitleTextAttributes:@{
            NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.85],
            NSFontAttributeName: [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold],
        } forState:UIControlStateNormal];
        [seg setTitleTextAttributes:@{
            NSForegroundColorAttributeName: [UIColor whiteColor],
            NSFontAttributeName: [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold],
        } forState:UIControlStateSelected];
        seg.frame = CGRectMake(0, 0, 216, 30);
        [seg addTarget:[ATActionButtonNavHelper sharedHelper]
                action:@selector(segmentChanged:)
      forControlEvents:UIControlEventValueChanged];
        objc_setAssociatedObject(vc, kATSegControlKey, seg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        for (NSUInteger i = 0; i < 3; i++) {
            [seg setTitle:titles[i] forSegmentAtIndex:i];
        }
    }
    if (seg.selectedSegmentIndex != gActiveEditingSlot) {
        seg.selectedSegmentIndex = gActiveEditingSlot;
    }
    vc.navigationItem.titleView = seg;

    UIBarButtonItem *gear = objc_getAssociatedObject(vc, kATGearButtonKey);
    if (!gear) {
        UIImage *img = [UIImage systemImageNamed:@"gearshape"];
        gear = [[UIBarButtonItem alloc] initWithImage:img
                                                style:UIBarButtonItemStylePlain
                                               target:[ATActionButtonNavHelper sharedHelper]
                                               action:@selector(openPrefsTapped:)];
        gear.tintColor = [UIColor whiteColor];
        gear.accessibilityLabel = ATLoc(@"动作多击设置", @"ActionButtonPlus Settings");
        objc_setAssociatedObject(vc, kATGearButtonKey, gear, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    vc.navigationItem.rightBarButtonItem = gear;
}

@implementation ATActionButtonNavHelper

+ (instancetype)sharedHelper
{
    static ATActionButtonNavHelper *sHelper = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sHelper = [[ATActionButtonNavHelper alloc] init];
    });
    return sHelper;
}

- (void)segmentChanged:(UISegmentedControl *)seg
{
    UIViewController *vc = gActiveActionButtonVC;
    if (!vc) return;
    NSInteger idx = seg.selectedSegmentIndex;
    if (idx < ATSlotLong || idx > ATSlotTriple) return;
    ATSwitchToSlot(vc, (ATTriggerSlot)idx);
}

- (void)openPrefsTapped:(id)sender
{
    UIViewController *vc = gActiveActionButtonVC;
    UINavigationController *nav = vc.navigationController;
    if (!vc || !nav) return;

    // 先看看栈里是否已有 ActionButtonPlusPrefsListController（从独立偏好页点进来的场景）
    Class prefsCls = objc_getClass("ActionButtonPlusPrefsListController");
    if (prefsCls) {
        for (UIViewController *existing in nav.viewControllers) {
            if ([existing isKindOfClass:prefsCls]) {
                [nav popToViewController:existing animated:YES];
                return;
            }
        }
    }

    if (!prefsCls) {
        NSString *bundlePath = AT_JBROOT(@"/Library/PreferenceBundles/ActionButtonPlusPrefs.bundle");
        NSBundle *b = [NSBundle bundleWithPath:bundlePath];
        [b load];
        prefsCls = objc_getClass("ActionButtonPlusPrefsListController");
    }
    if (!prefsCls) return;

    UIViewController *prefsVC = [[prefsCls alloc] init];
    if (!prefsVC) return;

    if ([vc respondsToSelector:@selector(rootController)] &&
        [prefsVC respondsToSelector:@selector(setRootController:)]) {
        id rc = ((id (*)(id, SEL))objc_msgSend)(vc, @selector(rootController));
        ((void (*)(id, SEL, id))objc_msgSend)(prefsVC, @selector(setRootController:), rc);
    }
    if ([prefsVC respondsToSelector:@selector(setParentController:)]) {
        ((void (*)(id, SEL, id))objc_msgSend)(prefsVC, @selector(setParentController:), vc);
    }

    // 防止 ActionButtonSettings 的白色导航栏 tint 残留到浅色设置页
    nav.navigationBar.tintColor = nil;
    [nav pushViewController:prefsVC animated:YES];
}

@end

#pragma mark - ActionButtonSettings Hooks

static void H_ABViewDidLoad(UIViewController *self, SEL _cmd)
{
    gActiveActionButtonVC = self;
    if (ATIsTweakEnabled() && gPendingInitialSlot >= ATSlotLong && gPendingInitialSlot <= ATSlotTriple) {
        gActiveEditingSlot = (ATTriggerSlot)gPendingInitialSlot;
        gPendingInitialSlot = -1;
    } else {
        gActiveEditingSlot = ATSlotLong;
    }

    ((void (*)(id, SEL))o_ABViewDidLoad)(self, _cmd);
    ATUpdateNavigationControls(self);
}

static void H_ABViewWillAppear(UIViewController *self, SEL _cmd, BOOL animated)
{
    gActiveActionButtonVC = self;
    ((void (*)(id, SEL, BOOL))o_ABViewWillAppear)(self, _cmd, animated);

    ATUpdateNavigationControls(self);
    if (ATIsTweakEnabled() && gPendingInitialSlot >= ATSlotLong && gPendingInitialSlot <= ATSlotTriple) {
        ATTriggerSlot targetSlot = (ATTriggerSlot)gPendingInitialSlot;
        gPendingInitialSlot = -1;
        ATSwitchToSlot(self, targetSlot);
        UISegmentedControl *seg = objc_getAssociatedObject(self, kATSegControlKey);
        if (seg) seg.selectedSegmentIndex = gActiveEditingSlot;
    }
}

static void H_ABViewWillDisappear(UIViewController *self, SEL _cmd, BOOL animated)
{
    ((void (*)(id, SEL, BOOL))o_ABViewWillDisappear)(self, _cmd, animated);
    // 仅在真正退出该页面（pop / dismiss）时归位为长按；弹出快捷指令/辅助功能 sheet 时保持当前槽位。
    // ActionStore 的 actionSaveTask 为异步保存，退出页面时延迟 1.2s 归位，避免未落盘的写入写串回长按。
    if (self.isMovingFromParentViewController || self.isBeingDismissed) {
        if (gActiveActionButtonVC == self) {
            gActiveActionButtonVC = nil;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (gActiveActionButtonVC == nil) {
                gActiveEditingSlot = ATSlotLong;
            }
        });
    }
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
                    gPendingInitialSlot = s;
                }
            }
        }];

        for (NSBundle *b in [NSBundle allBundles]) {
            ATTryHookActionButtonBundle(b);
        }
    }
}
