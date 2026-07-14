// ActionButtonPlus（动作多击）SpringBoard 引擎
// 为 iPhone 操作按钮（Action Button）提供双击与三击触发，保留原生长按，
// 复用系统原生 SBSystemActionControl 执行链与灵动岛动画、音效及震动反馈。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <substrate.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <dispatch/dispatch.h>
#include <mach/mach_time.h>
#include <notify.h>

#include "ABPCommon.h"
#include "ABPLog.h"

#pragma mark - 偏好与运行状态

static BOOL     gEnabled              = ATDEF_ENABLED;
static int      gMultiTapWindowMs     = ATDEF_MULTI_TAP_MS;
static int      gPreviewDelayMs       = ATDEF_PREVIEW_DELAY_MS;
static BOOL     gCustomLongPressOn    = ATDEF_CUSTOM_LP_ENABLED;
static int      gCustomLongPressMs    = ATDEF_CUSTOM_LP_MS;
static BOOL     gRespectSuppression   = ATDEF_RESPECT_SUPPRESS;
static BOOL     gAllowScreenOff       = ATDEF_ALLOW_SCREEN_OFF;
static BOOL     gAllowLocked          = ATDEF_ALLOW_LOCKED;
static BOOL     gSuppressCoaching     = ATDEF_SUPPRESS_COACHING;
static BOOL     gTapHaptic            = ATDEF_TAP_HAPTIC;

static NSData  *gDoubleArchive        = nil;
static NSData  *gTripleArchive        = nil;
static id       gDoubleAction         = nil; // SBSystemAction *
static id       gTripleAction         = nil; // SBSystemAction *
static BOOL     gActionsDirty         = YES;

static __weak id gRingerButton        = nil; // SBRingerHardwareButton *
static __weak id gObservedDataSource  = nil; // SBSystemActionAbstractDataSource *
static __weak id gLastArbiter         = nil; // SBHIDButtonStateArbiter *

static double   gLastStockLPTimeout   = 0.0;
static BOOL     gApplyingCustomLP     = NO;

// 多击状态机（仅在主线程读写）
static NSInteger         gTapCount                = 0;
static BOOL              gButtonDown              = NO;
static BOOL              gForwardedDown           = NO;
static BOOL              gDidFireLongPress        = NO;
static BOOL              gPassThroughCurrentPress = NO;
static uint64_t          gLastButtonDownTime      = 0;
static dispatch_source_t gPreviewTimer            = nil;
static dispatch_source_t gMultiTapTimer           = nil;

// 原子重放上下文
static BOOL     gBypassHook             = NO;
static BOOL     gExecutingMultiTap      = NO;
static id       gTemporaryOverrideAct   = nil;

#pragma mark - 原始 IMP 保存

static IMP o_initWithCtrlSupp         = NULL;
static IMP o_setHardwareCoordinator   = NULL;
static IMP o_buttonDown               = NULL;
static IMP o_buttonLongPress          = NULL;
static IMP o_buttonUp                 = NULL;
static IMP o_cancelPress              = NULL;
static IMP o_setLongPressTimeout      = NULL;
static IMP o_arbiterDownTime          = NULL;
static IMP o_canPresentCoaching       = NULL;
static IMP o_shouldPerformSuppressed  = NULL;
static IMP o_selectedSystemAction     = NULL;
static Class gHookedDataSourceClass   = Nil;

#pragma mark - 定时器辅助

static void ATCancelTimer(dispatch_source_t __strong *timerRef)
{
    if (*timerRef) {
        dispatch_source_cancel(*timerRef);
        *timerRef = nil;
    }
}

static dispatch_source_t ATScheduleMainTimer(int delayMs, dispatch_block_t block)
{
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    int64_t ns = (int64_t)delayMs * NSEC_PER_MSEC;
    dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, ns), DISPATCH_TIME_FOREVER, 2 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(t, block);
    dispatch_resume(t);
    return t;
}

#pragma mark - 状态广播

static void ATPublishRuntimeState(void)
{
    static int sTok = -1;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        notify_register_check(AT_NOTE_STATE, &sTok);
    });
    if (sTok < 0) return;
    uint64_t bits = ATSTATE_SB_ALIVE;
    if (gEnabled)           bits |= ATSTATE_ENABLED;
    if (gRingerButton)      bits |= ATSTATE_BUTTON_HOOKED;
    if (gDoubleAction)      bits |= ATSTATE_DOUBLE_CONFIGURED;
    if (gTripleAction)      bits |= ATSTATE_TRIPLE_CONFIGURED;
    notify_set_state(sTok, bits);
}

#pragma mark - SBSystemAction 构造与 DataSource Hook

static id ATBuildSystemAction(NSData *archive, id dataSource)
{
    id cfg = ATUnarchiveStaccatoAction(archive);
    if (!cfg || ATIsNothingStaccatoAction(cfg)) return nil;

    id identity = ATGetIvarObject(dataSource, "_instanceIdentity");
    if (!identity && o_selectedSystemAction && dataSource) {
        id cur = ((id (*)(id, SEL))o_selectedSystemAction)(dataSource, @selector(selectedSystemAction));
        if (cur && [cur respondsToSelector:@selector(instanceIdentity)]) {
            identity = ((id (*)(id, SEL))objc_msgSend)(cur, @selector(instanceIdentity));
        }
    }
    if (!identity) {
        Class idCls = objc_getClass("SBSystemActionInstanceIdentity");
        if (idCls && [idCls instancesRespondToSelector:@selector(initWithHostIdentifier:configurationIdentifier:)]) {
            NSString *host = ([dataSource respondsToSelector:@selector(hostIdentifier)]
                              ? ((id (*)(id, SEL))objc_msgSend)(dataSource, @selector(hostIdentifier))
                              : nil) ?: @"com.apple.springboard.actionbutton";
            identity = ((id (*)(id, SEL, id, id))objc_msgSend)(
                [idCls alloc], @selector(initWithHostIdentifier:configurationIdentifier:),
                host, @"ActionButton");
        }
    }

    if (identity && [cfg respondsToSelector:@selector(sb_newSystemActionWithInstanceIdentity:)]) {
        return ((id (*)(id, SEL, id))objc_msgSend)(cfg, @selector(sb_newSystemActionWithInstanceIdentity:), identity);
    }
    SEL selNew = NSSelectorFromString(@"sb_newSystemAction");
    if (selNew && [cfg respondsToSelector:selNew]) {
        return ((id (*)(id, SEL))objc_msgSend)(cfg, selNew);
    }
    Class actCls = objc_getClass("SBLinkSystemAction");
    if (actCls) {
        if (identity && [actCls instancesRespondToSelector:@selector(initWithConfiguredAction:instanceIdentity:)]) {
            return ((id (*)(id, SEL, id, id))objc_msgSend)(
                [actCls alloc], @selector(initWithConfiguredAction:instanceIdentity:), cfg, identity);
        }
        SEL selInit1 = NSSelectorFromString(@"initWithConfiguredAction:");
        if (selInit1 && [actCls instancesRespondToSelector:selInit1]) {
            return ((id (*)(id, SEL, id))objc_msgSend)([actCls alloc], selInit1, cfg);
        }
    }
    return nil;
}

static void ATRebuildCachedActionsIfNeeded(void)
{
    if (!gActionsDirty) return;
    id ds = gObservedDataSource;
    if (!ds && gRingerButton) {
        id ctrl = ATGetIvarObject(gRingerButton, "_systemActionControl");
        ds = ATGetIvarObject(ctrl, "_dataSource");
    }

    gDoubleAction = ATBuildSystemAction(gDoubleArchive, ds);
    gTripleAction = ATBuildSystemAction(gTripleArchive, ds);
    gActionsDirty = NO;
    ATLog("Rebuilt actions: ds=%@ doubleArchLen=%lu doubleAct=%@ tripleArchLen=%lu tripleAct=%@",
          ds, (unsigned long)gDoubleArchive.length, gDoubleAction,
          (unsigned long)gTripleArchive.length, gTripleAction);
    ATPublishRuntimeState();
}

static id H_selectedSystemAction(id self, SEL _cmd)
{
    if (gTemporaryOverrideAct && self == gObservedDataSource) {
        return gTemporaryOverrideAct;
    }
    return ((id (*)(id, SEL))o_selectedSystemAction)(self, _cmd);
}

static void ATInstallDataSourceHookIfNeeded(id dataSource)
{
    if (!dataSource) return;
    gObservedDataSource = dataSource;
    if (gHookedDataSourceClass) return;

    SEL sel = @selector(selectedSystemAction);
    Class targetCls = Nil;
    for (Class c = object_getClass(dataSource); c; c = class_getSuperclass(c)) {
        unsigned int count = 0;
        Method *list = class_copyMethodList(c, &count);
        BOOL found = NO;
        for (unsigned int i = 0; i < count; i++) {
            if (method_getName(list[i]) == sel) {
                found = YES;
                break;
            }
        }
        if (list) free(list);
        if (found) {
            targetCls = c;
            break;
        }
    }
    if (targetCls) {
        MSHookMessageEx(targetCls, sel, (IMP)H_selectedSystemAction, &o_selectedSystemAction);
        gHookedDataSourceClass = targetCls;
        ATLog("Hooked selectedSystemAction on %s", class_getName(targetCls));
    }
}

static void ATApplyCustomLongPressTimeout(void)
{
    id btn = gRingerButton;
    if (!btn) return;
    id arbiter = ATGetIvarObject(btn, "_buttonArbiter");
    if (!arbiter || ![arbiter respondsToSelector:@selector(setLongPressTimeout:)]) return;

    double target = 0.0;
    if (gEnabled && gCustomLongPressOn) {
        target = (double)gCustomLongPressMs / 1000.0;
    } else if (gLastStockLPTimeout > 0.0) {
        target = gLastStockLPTimeout;
    } else {
        return;
    }

    gApplyingCustomLP = YES;
    ((void (*)(id, SEL, double))objc_msgSend)(arbiter, @selector(setLongPressTimeout:), target);
    gApplyingCustomLP = NO;
}

static void ATAttachRingerButton(id btn)
{
    if (!btn) return;
    gRingerButton = btn;
    id ctrl = ATGetIvarObject(btn, "_systemActionControl");
    id ds = ATGetIvarObject(ctrl, "_dataSource");
    ATInstallDataSourceHookIfNeeded(ds);
    ATRebuildCachedActionsIfNeeded();
    ATApplyCustomLongPressTimeout();
    ATPublishRuntimeState();
}

#pragma mark - 偏好加载

static void ATApplyPrefsDict(NSDictionary *p)
{
    gEnabled            = [p[@ATKEY_ENABLED]           ?: @ATDEF_ENABLED boolValue];
    gMultiTapWindowMs   = ATClampInt([p[@ATKEY_MULTI_TAP_MS]     ?: @ATDEF_MULTI_TAP_MS intValue], ATMIN_MULTI_TAP_MS, ATMAX_MULTI_TAP_MS);
    gPreviewDelayMs     = ATClampInt([p[@ATKEY_PREVIEW_DELAY_MS] ?: @ATDEF_PREVIEW_DELAY_MS intValue], ATMIN_PREVIEW_DELAY_MS, ATMAX_PREVIEW_DELAY_MS);
    gCustomLongPressOn  = [p[@ATKEY_CUSTOM_LP_ENABLED] ?: @ATDEF_CUSTOM_LP_ENABLED boolValue];
    gCustomLongPressMs  = ATClampInt([p[@ATKEY_CUSTOM_LP_MS]      ?: @ATDEF_CUSTOM_LP_MS intValue], ATMIN_CUSTOM_LP_MS, ATMAX_CUSTOM_LP_MS);
    gRespectSuppression = [p[@ATKEY_RESPECT_SUPPRESS]  ?: @ATDEF_RESPECT_SUPPRESS boolValue];
    gAllowScreenOff     = [p[@ATKEY_ALLOW_SCREEN_OFF]  ?: @ATDEF_ALLOW_SCREEN_OFF boolValue];
    gAllowLocked        = [p[@ATKEY_ALLOW_LOCKED]      ?: @ATDEF_ALLOW_LOCKED boolValue];
    gSuppressCoaching   = [p[@ATKEY_SUPPRESS_COACHING] ?: @ATDEF_SUPPRESS_COACHING boolValue];
    gTapHaptic          = [p[@ATKEY_TAP_HAPTIC]        ?: @ATDEF_TAP_HAPTIC boolValue];
    gATDebugLog         = [p[@ATKEY_DEBUG_LOG]         ?: @ATDEF_DEBUG_LOG boolValue];

    id dArch = p[@ATKEY_DOUBLE_ARCHIVE];
    NSData *newD = [dArch isKindOfClass:[NSData class]] ? (NSData *)dArch : nil;
    id tArch = p[@ATKEY_TRIPLE_ARCHIVE];
    NSData *newT = [tArch isKindOfClass:[NSData class]] ? (NSData *)tArch : nil;

    if (!((newD == gDoubleArchive) || [newD isEqualToData:gDoubleArchive]) ||
        !((newT == gTripleArchive) || [newT isEqualToData:gTripleArchive])) {
        gDoubleArchive = [newD copy];
        gTripleArchive = [newT copy];
        gActionsDirty = YES;
    }
}

static void ATReloadPrefsLive(void)
{
    @autoreleasepool {
        NSDictionary *p = ATCopyLivePrefsDict();
        ATApplyPrefsDict(p);
        ATRebuildCachedActionsIfNeeded();
        ATApplyCustomLongPressTimeout();
        ATPublishRuntimeState();
    }
}

#pragma mark - 场景接管与执行守卫

static BOOL ATIsSceneOverrideOrCameraActive(id btn)
{
    if (ATGetIvarObject(btn, "_overrideButtonUpHandler") != nil) {
        ATLog("sceneOverride: _overrideButtonUpHandler != nil");
        return YES;
    }

    if ([UIApplication sharedApplication] &&
        [[UIApplication sharedApplication] respondsToSelector:@selector(_accessibilityFrontMostApplication)]) {
        id frontApp = ((id (*)(id, SEL))objc_msgSend)([UIApplication sharedApplication],
                                                      @selector(_accessibilityFrontMostApplication));
        if (frontApp && [frontApp respondsToSelector:@selector(bundleIdentifier)]) {
            NSString *bid = ((id (*)(id, SEL))objc_msgSend)(frontApp, @selector(bundleIdentifier));
            if ([bid isEqualToString:@"com.apple.camera"]) {
                id ds = gObservedDataSource;
                if (ds && o_selectedSystemAction) {
                    id cur = ((id (*)(id, SEL))o_selectedSystemAction)(ds, @selector(selectedSystemAction));
                    if (cur && [cur respondsToSelector:@selector(isCameraCaptureAction)]) {
                        BOOL isCam = ((BOOL (*)(id, SEL))objc_msgSend)(cur, @selector(isCameraCaptureAction));
                        if (isCam) {
                            ATLog("sceneOverride: com.apple.camera active with cameraCaptureAction");
                            return YES;
                        }
                    }
                }
            }
        }
    }
    return NO;
}

static BOOL ATCanExecuteMultiTapNow(void)
{
    if (!gAllowScreenOff) {
        Class blCls = objc_getClass("SBBacklightController");
        if (blCls && [blCls respondsToSelector:@selector(sharedInstanceIfExists)]) {
            id bl = ((id (*)(Class, SEL))objc_msgSend)(blCls, @selector(sharedInstanceIfExists));
            if (bl && [bl respondsToSelector:@selector(screenIsOn)]) {
                BOOL on = ((BOOL (*)(id, SEL))objc_msgSend)(bl, @selector(screenIsOn));
                if (!on) {
                    ATLog("Blocked multi-tap: screen is off");
                    return NO;
                }
            }
        }
    }
    if (!gAllowLocked) {
        Class lsCls = objc_getClass("SBLockScreenManager");
        if (lsCls && [lsCls respondsToSelector:@selector(sharedInstanceIfExists)]) {
            id ls = ((id (*)(Class, SEL))objc_msgSend)(lsCls, @selector(sharedInstanceIfExists));
            if (ls && [ls respondsToSelector:@selector(isUILocked)]) {
                BOOL locked = ((BOOL (*)(id, SEL))objc_msgSend)(ls, @selector(isUILocked));
                if (locked) {
                    ATLog("Blocked multi-tap: device is locked");
                    return NO;
                }
            }
        }
    }
    return YES;
}

static void ATExecuteMultiTapAction(id btn, id arbiter, id targetAction)
{
    if (!btn || !targetAction) return;
    if (!ATCanExecuteMultiTapNow()) return;

    ATInstallDataSourceHookIfNeeded(ATGetIvarObject(ATGetIvarObject(btn, "_systemActionControl"), "_dataSource"));
    if (!gObservedDataSource) return;

    // 防御性清理可能残留的预览 assertion，避免 "an executor is already previewing"
    id danglingPreview = ATGetIvarObject(btn, "_systemActionPreviewingAssertion");
    if (danglingPreview && [danglingPreview respondsToSelector:@selector(invalidate)]) {
        ((void (*)(id, SEL))objc_msgSend)(danglingPreview, @selector(invalidate));
    }

    if (gTapHaptic) {
        UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [gen prepare];
        [gen impactOccurred];
    }

    id arbiterArg = arbiter ?: gLastArbiter;
    ATLog("Executing multi-tap action: %@", targetAction);

    @try {
        gBypassHook = YES;
        gTemporaryOverrideAct = targetAction;
        gExecutingMultiTap = YES;

        ((void (*)(id, SEL, id))o_buttonDown)(btn, @selector(performActionsForButtonDown:), arbiterArg);
        ((void (*)(id, SEL, id))o_buttonLongPress)(btn, @selector(performActionsForButtonLongPress:), arbiterArg);
        ((void (*)(id, SEL, id))o_buttonUp)(btn, @selector(performActionsForButtonUp:), arbiterArg);
    } @finally {
        gExecutingMultiTap = NO;
        gTemporaryOverrideAct = nil;
        gBypassHook = NO;
    }
}

#pragma mark - SBRingerHardwareButton Hooks

static id H_initWithCtrlSupp(id self, SEL _cmd, id ctrl, id supp)
{
    id ret = ((id (*)(id, SEL, id, id))o_initWithCtrlSupp)(self, _cmd, ctrl, supp);
    if (ret) ATAttachRingerButton(ret);
    return ret;
}

static void H_setHardwareCoordinator(id self, SEL _cmd, id coordinator)
{
    ((void (*)(id, SEL, id))o_setHardwareCoordinator)(self, _cmd, coordinator);
    ATAttachRingerButton(self);
}

static void H_buttonDown(id self, SEL _cmd, id arbiter)
{
    ATLog("H_buttonDown: bypass=%d enabled=%d d=%d t=%d tapCount=%ld",
          gBypassHook, gEnabled, gDoubleAction != nil, gTripleAction != nil, (long)gTapCount);
    if (gBypassHook) {
        ((void (*)(id, SEL, id))o_buttonDown)(self, _cmd, arbiter);
        return;
    }

    ATAttachRingerButton(self);
    gLastArbiter = arbiter;
    if (arbiter && o_arbiterDownTime) {
        uint64_t dt = ((uint64_t (*)(id, SEL))o_arbiterDownTime)(arbiter, @selector(downTime));
        gLastButtonDownTime = dt ?: mach_absolute_time();
    } else {
        gLastButtonDownTime = mach_absolute_time();
    }

    if (!gEnabled || (!gDoubleAction && !gTripleAction)) {
        ATLog("buttonDown passthrough: enabled=%d d=%@ t=%@", gEnabled, gDoubleAction, gTripleAction);
        ((void (*)(id, SEL, id))o_buttonDown)(self, _cmd, arbiter);
        return;
    }

    if (ATIsSceneOverrideOrCameraActive(self)) {
        gPassThroughCurrentPress = YES;
        ATCancelTimer(&gMultiTapTimer);
        ATCancelTimer(&gPreviewTimer);
        gTapCount = 0;
        gButtonDown = YES;
        gForwardedDown = YES;
        ((void (*)(id, SEL, id))o_buttonDown)(self, _cmd, arbiter);
        return;
    }

    gPassThroughCurrentPress = NO;
    ATCancelTimer(&gMultiTapTimer);
    ATCancelTimer(&gPreviewTimer);

    gButtonDown = YES;
    gForwardedDown = NO;
    gDidFireLongPress = NO;

    if (gTapCount == 0) {
        if (gPreviewDelayMs <= 0) {
            gForwardedDown = YES;
            ((void (*)(id, SEL, id))o_buttonDown)(self, _cmd, arbiter);
        } else {
            __weak id weakBtn = self;
            __weak id weakArb = arbiter;
            gPreviewTimer = ATScheduleMainTimer(gPreviewDelayMs, ^{
                gPreviewTimer = nil;
                id strongBtn = weakBtn;
                if (!strongBtn) return;
                if (gButtonDown && !gDidFireLongPress && !gForwardedDown && gTapCount == 0 && !gPassThroughCurrentPress) {
                    gForwardedDown = YES;
                    ATLog("Preview delay elapsed, forwarding native down");
                    gBypassHook = YES;
                    ((void (*)(id, SEL, id))o_buttonDown)(strongBtn, @selector(performActionsForButtonDown:), weakArb);
                    gBypassHook = NO;
                }
            });
        }
    }
}

static void H_buttonLongPress(id self, SEL _cmd, id arbiter)
{
    ATLog("H_buttonLongPress: bypass=%d pass=%d forwarded=%d",
          gBypassHook, gPassThroughCurrentPress, gForwardedDown);
    if (gBypassHook || gPassThroughCurrentPress || ATGetIvarObject(self, "_overrideButtonUpHandler") != nil) {
        ((void (*)(id, SEL, id))o_buttonLongPress)(self, _cmd, arbiter);
        return;
    }

    if (!gEnabled || (!gDoubleAction && !gTripleAction)) {
        ((void (*)(id, SEL, id))o_buttonLongPress)(self, _cmd, arbiter);
        return;
    }

    ATCancelTimer(&gPreviewTimer);
    ATCancelTimer(&gMultiTapTimer);
    gTapCount = 0;
    gDidFireLongPress = YES;

    if (!gForwardedDown) {
        gForwardedDown = YES;
        ((void (*)(id, SEL, id))o_buttonDown)(self, @selector(performActionsForButtonDown:), arbiter);
    }
    ((void (*)(id, SEL, id))o_buttonLongPress)(self, _cmd, arbiter);
}

static void H_buttonUp(id self, SEL _cmd, id arbiter)
{
    ATLog("H_buttonUp: bypass=%d pass=%d didLP=%d forwarded=%d tapCount=%ld",
          gBypassHook, gPassThroughCurrentPress, gDidFireLongPress, gForwardedDown, (long)gTapCount);
    if (gBypassHook) {
        ((void (*)(id, SEL, id))o_buttonUp)(self, _cmd, arbiter);
        return;
    }

    if (gPassThroughCurrentPress || ATGetIvarObject(self, "_overrideButtonUpHandler") != nil) {
        gPassThroughCurrentPress = NO;
        gButtonDown = NO;
        gForwardedDown = NO;
        ((void (*)(id, SEL, id))o_buttonUp)(self, _cmd, arbiter);
        return;
    }

    if (!gEnabled || (!gDoubleAction && !gTripleAction)) {
        gButtonDown = NO;
        gForwardedDown = NO;
        gTapCount = 0;
        ((void (*)(id, SEL, id))o_buttonUp)(self, _cmd, arbiter);
        return;
    }

    ATCancelTimer(&gPreviewTimer);
    gButtonDown = NO;

    if (gDidFireLongPress) {
        gDidFireLongPress = NO;
        gForwardedDown = NO;
        gTapCount = 0;
        ((void (*)(id, SEL, id))o_buttonUp)(self, _cmd, arbiter);
        return;
    }

    if (gForwardedDown) {
        // 用户按压时间超过 previewDelayMs 但未满长按，先结束原生预览
        gForwardedDown = NO;
        ((void (*)(id, SEL, id))o_buttonUp)(self, _cmd, arbiter);
    }

    gTapCount += 1;
    ATLog("Short tap up, tapCount=%ld", (long)gTapCount);

    if (gTapCount == 1) {
        gMultiTapTimer = ATScheduleMainTimer(gMultiTapWindowMs, ^{
            gMultiTapTimer = nil;
            gTapCount = 0;
        });
    } else if (gTapCount == 2) {
        if (!gTripleAction) {
            gTapCount = 0;
            ATExecuteMultiTapAction(self, arbiter, gDoubleAction);
        } else {
            __weak id weakBtn = self;
            __weak id weakArb = arbiter;
            gMultiTapTimer = ATScheduleMainTimer(gMultiTapWindowMs, ^{
                gMultiTapTimer = nil;
                gTapCount = 0;
                id strongBtn = weakBtn;
                if (strongBtn && gDoubleAction) {
                    ATExecuteMultiTapAction(strongBtn, weakArb, gDoubleAction);
                }
            });
        }
    } else {
        gTapCount = 0;
        if (gTripleAction) {
            ATExecuteMultiTapAction(self, arbiter, gTripleAction);
        }
    }
}

static void H_cancelPress(id self, SEL _cmd)
{
    ATLog("H_cancelPress: bypass=%d pass=%d forwarded=%d",
          gBypassHook, gPassThroughCurrentPress, gForwardedDown);
    if (gBypassHook) {
        ((void (*)(id, SEL))o_cancelPress)(self, _cmd);
        return;
    }

    ATCancelTimer(&gPreviewTimer);
    ATCancelTimer(&gMultiTapTimer);
    gTapCount = 0;
    gButtonDown = NO;
    gDidFireLongPress = NO;

    if (gPassThroughCurrentPress || gForwardedDown || ATGetIvarObject(self, "_overrideButtonUpHandler") != nil) {
        gPassThroughCurrentPress = NO;
        gForwardedDown = NO;
        ((void (*)(id, SEL))o_cancelPress)(self, _cmd);
    }
}

#pragma mark - SBHIDButtonStateArbiter / SBSystemActionControl / SBSystemAction Hooks

static void H_setLongPressTimeout(id self, SEL _cmd, double timeout)
{
    double finalTimeout = timeout;
    if (!gApplyingCustomLP && [self respondsToSelector:@selector(delegate)]) {
        id del = ((id (*)(id, SEL))objc_msgSend)(self, @selector(delegate));
        Class ringerCls = objc_getClass("SBRingerHardwareButton");
        if (del && ringerCls && [del isKindOfClass:ringerCls]) {
            if (timeout < 0.55) {
                gLastStockLPTimeout = timeout;
            }
            if (gEnabled && gCustomLongPressOn) {
                double customSec = (double)gCustomLongPressMs / 1000.0;
                finalTimeout = (timeout < 0.55) ? customSec : fmax(timeout, customSec + 0.20);
            }
        }
    }
    ((void (*)(id, SEL, double))o_setLongPressTimeout)(self, _cmd, finalTimeout);
}

static uint64_t H_arbiterDownTime(id self, SEL _cmd)
{
    uint64_t t = ((uint64_t (*)(id, SEL))o_arbiterDownTime)(self, _cmd);
    if (gExecutingMultiTap && t == 0) {
        return gLastButtonDownTime ?: mach_absolute_time();
    }
    return t;
}

static BOOL H_canPresentCoaching(id self, SEL _cmd, id controller, id action)
{
    if (gEnabled && gSuppressCoaching && (gDoubleAction || gTripleAction)) {
        return NO;
    }
    return ((BOOL (*)(id, SEL, id, id))o_canPresentCoaching)(self, _cmd, controller, action);
}

static BOOL H_shouldPerformWhenSuppressed(id self, SEL _cmd)
{
    if (gExecutingMultiTap && !gRespectSuppression) {
        return YES;
    }
    return ((BOOL (*)(id, SEL))o_shouldPerformSuppressed)(self, _cmd);
}

#pragma mark - 构造入口

%ctor
{
    @autoreleasepool {
        NSDictionary *p = ATCopyLivePrefsDict();
        ATApplyPrefsDict(p);
        ATLog("ctor: keys=%lu enabled=%d doubleLen=%lu tripleLen=%lu",
              (unsigned long)p.count, gEnabled,
              (unsigned long)gDoubleArchive.length, (unsigned long)gTripleArchive.length);

        Class ringerCls = objc_getClass("SBRingerHardwareButton");
        ATLog("ctor: ringerCls=%@ arbiterCls=%@ sysCtrlCls=%@ sysActCls=%@",
              ringerCls, objc_getClass("SBHIDButtonStateArbiter"),
              objc_getClass("SBSystemActionControl"), objc_getClass("SBSystemAction"));
        if (ringerCls) {
            MSHookMessageEx(ringerCls, @selector(initWithSystemActionControl:suppressionManager:),
                            (IMP)H_initWithCtrlSupp, &o_initWithCtrlSupp);
            MSHookMessageEx(ringerCls, @selector(setHardwareButtonCoordinator:),
                            (IMP)H_setHardwareCoordinator, &o_setHardwareCoordinator);
            MSHookMessageEx(ringerCls, @selector(performActionsForButtonDown:),
                            (IMP)H_buttonDown, &o_buttonDown);
            MSHookMessageEx(ringerCls, @selector(performActionsForButtonLongPress:),
                            (IMP)H_buttonLongPress, &o_buttonLongPress);
            MSHookMessageEx(ringerCls, @selector(performActionsForButtonUp:),
                            (IMP)H_buttonUp, &o_buttonUp);
            MSHookMessageEx(ringerCls, @selector(cancelHardwareButtonPress),
                            (IMP)H_cancelPress, &o_cancelPress);
        }

        Class arbiterCls = objc_getClass("SBHIDButtonStateArbiter");
        if (arbiterCls) {
            MSHookMessageEx(arbiterCls, @selector(setLongPressTimeout:),
                            (IMP)H_setLongPressTimeout, &o_setLongPressTimeout);
            MSHookMessageEx(arbiterCls, @selector(downTime),
                            (IMP)H_arbiterDownTime, &o_arbiterDownTime);
        }

        Class sysCtrlCls = objc_getClass("SBSystemActionControl");
        if (sysCtrlCls) {
            MSHookMessageEx(sysCtrlCls, @selector(systemActionCoachingController:canPresentCoachingForAction:),
                            (IMP)H_canPresentCoaching, &o_canPresentCoaching);
        }

        Class sysActCls = objc_getClass("SBSystemAction");
        if (sysActCls) {
            MSHookMessageEx(sysActCls, @selector(shouldBePerformedWhenSuppressed),
                            (IMP)H_shouldPerformWhenSuppressed, &o_shouldPerformSuppressed);
        }

        int t1 = 0, t2 = 0;
        notify_register_dispatch(AT_NOTE_PREFS_CHANGED, &t1, dispatch_get_main_queue(), ^(__unused int tok) {
            ATReloadPrefsLive();
        });
        notify_register_dispatch(AT_NOTE_STATUS_REQ, &t2, dispatch_get_main_queue(), ^(__unused int tok) {
            ATPublishRuntimeState();
        });

        ATPublishRuntimeState();
    }
}
