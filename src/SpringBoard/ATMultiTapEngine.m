// ActionButtonPlus SpringBoard 多击引擎实现：
// 为 iPhone 动作按钮提供双击与三击触发，保留原生长按，
// 复用系统原生 SBSystemActionControl 执行链与灵动岛动画、音效及触感反馈。

#import "ATMultiTapEngine.h"
#import "ATCommon.h"
#import "ATLog.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>
#include <dispatch/dispatch.h>
#include <mach/mach_time.h>
#include <math.h>
#include <notify.h>

#pragma mark - 偏好与运行状态

static ATSpringBoardOrigIMPs gOrig = {0};
static ATInstallDataSourceHookFn gInstallDSHook = NULL;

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

// 最近一次按键决策（供按需诊断快照读取）
static NSString *gLastEventReason       = @"none";
static double    gLastEventTimestamp    = 0.0;

static void ATRecordDiagEvent(NSString *reason)
{
    gLastEventReason = reason ?: @"unknown";
    gLastEventTimestamp = [[NSDate date] timeIntervalSince1970];
}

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

void ATEnginePublishRuntimeState(void)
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

#pragma mark - SBSystemAction 构造与缓存

static id ATBuildSystemAction(NSData *archive, id dataSource)
{
    id cfg = ATUnarchiveStaccatoAction(archive);
    if (!cfg || ATIsNothingStaccatoAction(cfg)) return nil;

    id identity = ATGetIvarObject(dataSource, "_instanceIdentity");
    if (!identity && gOrig.selectedSystemAction && dataSource) {
        id cur = ((id (*)(id, SEL))gOrig.selectedSystemAction)(dataSource, @selector(selectedSystemAction));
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
    ATEnginePublishRuntimeState();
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

static void ATEnsureDataSourceObserved(id dataSource)
{
    if (!dataSource) return;
    gObservedDataSource = dataSource;
    if (gInstallDSHook) {
        gInstallDSHook(dataSource);
    }
}

void ATEngineAttachRingerButton(id btn)
{
    if (!btn) return;
    gRingerButton = btn;
    id ctrl = ATGetIvarObject(btn, "_systemActionControl");
    id ds = ATGetIvarObject(ctrl, "_dataSource");
    ATEnsureDataSourceObserved(ds);
    ATRebuildCachedActionsIfNeeded();
    ATApplyCustomLongPressTimeout();
    ATEnginePublishRuntimeState();
}

#pragma mark - 偏好加载与初始化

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

void ATEngineBootstrap(const ATSpringBoardOrigIMPs *imps, ATInstallDataSourceHookFn installDSHook)
{
    if (imps) gOrig = *imps;
    gInstallDSHook = installDSHook;
    NSDictionary *p = ATCopyLivePrefsDict();
    ATApplyPrefsDict(p);
    ATLog("bootstrap: keys=%lu enabled=%d doubleLen=%lu tripleLen=%lu",
          (unsigned long)p.count, gEnabled,
          (unsigned long)gDoubleArchive.length, (unsigned long)gTripleArchive.length);
    ATEnginePublishRuntimeState();
}

void ATEngineUpdateSelectedActionOrigIMP(IMP origIMP)
{
    gOrig.selectedSystemAction = origIMP;
}

void ATEngineReloadPrefsLive(void)
{
    @autoreleasepool {
        NSDictionary *p = ATCopyLivePrefsDict();
        ATApplyPrefsDict(p);
        ATRebuildCachedActionsIfNeeded();
        ATApplyCustomLongPressTimeout();
        ATEnginePublishRuntimeState();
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
                if (ds && gOrig.selectedSystemAction) {
                    id cur = ((id (*)(id, SEL))gOrig.selectedSystemAction)(ds, @selector(selectedSystemAction));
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
                    ATRecordDiagEvent(@"blocked_screen_off");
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
                    ATRecordDiagEvent(@"blocked_locked");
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

    ATEnsureDataSourceObserved(ATGetIvarObject(ATGetIvarObject(btn, "_systemActionControl"), "_dataSource"));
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
    ATRecordDiagEvent(targetAction == gTripleAction ? @"exec_triple" : @"exec_double");
    ATLog("Executing multi-tap action: %@", targetAction);

    @try {
        gBypassHook = YES;
        gTemporaryOverrideAct = targetAction;
        gExecutingMultiTap = YES;

        ((void (*)(id, SEL, id))gOrig.buttonDown)(btn, @selector(performActionsForButtonDown:), arbiterArg);
        ((void (*)(id, SEL, id))gOrig.buttonLongPress)(btn, @selector(performActionsForButtonLongPress:), arbiterArg);
        ((void (*)(id, SEL, id))gOrig.buttonUp)(btn, @selector(performActionsForButtonUp:), arbiterArg);
    } @finally {
        gExecutingMultiTap = NO;
        gTemporaryOverrideAct = nil;
        gBypassHook = NO;
    }
}

#pragma mark - 状态机与 Hook 回调处理

id ATEngineResolveSelectedSystemAction(id dataSource, SEL _cmd)
{
    if (gTemporaryOverrideAct && dataSource == gObservedDataSource) {
        return gTemporaryOverrideAct;
    }
    return ((id (*)(id, SEL))gOrig.selectedSystemAction)(dataSource, _cmd);
}

void ATEngineHandleButtonDown(id btn, SEL _cmd, id arbiter)
{
    ATLog("buttonDown: bypass=%d enabled=%d d=%d t=%d tapCount=%ld",
          gBypassHook, gEnabled, gDoubleAction != nil, gTripleAction != nil, (long)gTapCount);
    if (gBypassHook) {
        ((void (*)(id, SEL, id))gOrig.buttonDown)(btn, _cmd, arbiter);
        return;
    }

    ATEngineAttachRingerButton(btn);
    gLastArbiter = arbiter;
    if (arbiter && gOrig.arbiterDownTime) {
        uint64_t dt = ((uint64_t (*)(id, SEL))gOrig.arbiterDownTime)(arbiter, @selector(downTime));
        gLastButtonDownTime = dt ?: mach_absolute_time();
    } else {
        gLastButtonDownTime = mach_absolute_time();
    }

    if (!gEnabled || (!gDoubleAction && !gTripleAction)) {
        ATRecordDiagEvent(!gEnabled ? @"passthrough_disabled" : @"passthrough_unconfigured");
        ATLog("buttonDown passthrough: enabled=%d d=%@ t=%@", gEnabled, gDoubleAction, gTripleAction);
        ((void (*)(id, SEL, id))gOrig.buttonDown)(btn, _cmd, arbiter);
        return;
    }

    if (ATIsSceneOverrideOrCameraActive(btn)) {
        ATRecordDiagEvent(@"passthrough_scene_override");
        gPassThroughCurrentPress = YES;
        ATCancelTimer(&gMultiTapTimer);
        ATCancelTimer(&gPreviewTimer);
        gTapCount = 0;
        gButtonDown = YES;
        gForwardedDown = YES;
        ((void (*)(id, SEL, id))gOrig.buttonDown)(btn, _cmd, arbiter);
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
            ((void (*)(id, SEL, id))gOrig.buttonDown)(btn, _cmd, arbiter);
        } else {
            __weak id weakBtn = btn;
            __weak id weakArb = arbiter;
            gPreviewTimer = ATScheduleMainTimer(gPreviewDelayMs, ^{
                gPreviewTimer = nil;
                id strongBtn = weakBtn;
                if (!strongBtn) return;
                if (gButtonDown && !gDidFireLongPress && !gForwardedDown && gTapCount == 0 && !gPassThroughCurrentPress) {
                    gForwardedDown = YES;
                    ATLog("Preview delay elapsed, forwarding native down");
                    gBypassHook = YES;
                    ((void (*)(id, SEL, id))gOrig.buttonDown)(strongBtn, @selector(performActionsForButtonDown:), weakArb);
                    gBypassHook = NO;
                }
            });
        }
    }
}

void ATEngineHandleButtonLongPress(id btn, SEL _cmd, id arbiter)
{
    ATLog("buttonLongPress: bypass=%d pass=%d forwarded=%d",
          gBypassHook, gPassThroughCurrentPress, gForwardedDown);
    if (gBypassHook || gPassThroughCurrentPress || ATGetIvarObject(btn, "_overrideButtonUpHandler") != nil) {
        ((void (*)(id, SEL, id))gOrig.buttonLongPress)(btn, _cmd, arbiter);
        return;
    }

    if (!gEnabled || (!gDoubleAction && !gTripleAction)) {
        ((void (*)(id, SEL, id))gOrig.buttonLongPress)(btn, _cmd, arbiter);
        return;
    }

    ATCancelTimer(&gPreviewTimer);
    ATCancelTimer(&gMultiTapTimer);
    gTapCount = 0;
    gDidFireLongPress = YES;
    ATRecordDiagEvent(@"native_long_press");

    if (!gForwardedDown) {
        gForwardedDown = YES;
        ((void (*)(id, SEL, id))gOrig.buttonDown)(btn, @selector(performActionsForButtonDown:), arbiter);
    }
    ((void (*)(id, SEL, id))gOrig.buttonLongPress)(btn, _cmd, arbiter);
}

void ATEngineHandleButtonUp(id btn, SEL _cmd, id arbiter)
{
    ATLog("buttonUp: bypass=%d pass=%d didLP=%d forwarded=%d tapCount=%ld",
          gBypassHook, gPassThroughCurrentPress, gDidFireLongPress, gForwardedDown, (long)gTapCount);
    if (gBypassHook) {
        ((void (*)(id, SEL, id))gOrig.buttonUp)(btn, _cmd, arbiter);
        return;
    }

    if (gPassThroughCurrentPress || ATGetIvarObject(btn, "_overrideButtonUpHandler") != nil) {
        gPassThroughCurrentPress = NO;
        gButtonDown = NO;
        gForwardedDown = NO;
        ((void (*)(id, SEL, id))gOrig.buttonUp)(btn, _cmd, arbiter);
        return;
    }

    if (!gEnabled || (!gDoubleAction && !gTripleAction)) {
        gButtonDown = NO;
        gForwardedDown = NO;
        gTapCount = 0;
        ((void (*)(id, SEL, id))gOrig.buttonUp)(btn, _cmd, arbiter);
        return;
    }

    ATCancelTimer(&gPreviewTimer);
    gButtonDown = NO;

    if (gDidFireLongPress) {
        gDidFireLongPress = NO;
        gForwardedDown = NO;
        gTapCount = 0;
        ((void (*)(id, SEL, id))gOrig.buttonUp)(btn, _cmd, arbiter);
        return;
    }

    if (gForwardedDown) {
        // 用户按压时间超过 previewDelayMs 但未满长按，先结束原生预览
        gForwardedDown = NO;
        ((void (*)(id, SEL, id))gOrig.buttonUp)(btn, _cmd, arbiter);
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
            ATExecuteMultiTapAction(btn, arbiter, gDoubleAction);
        } else {
            __weak id weakBtn = btn;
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
            ATExecuteMultiTapAction(btn, arbiter, gTripleAction);
        }
    }
}

void ATEngineHandleCancelPress(id btn, SEL _cmd)
{
    ATLog("cancelPress: bypass=%d pass=%d forwarded=%d",
          gBypassHook, gPassThroughCurrentPress, gForwardedDown);
    if (gBypassHook) {
        ((void (*)(id, SEL))gOrig.cancelPress)(btn, _cmd);
        return;
    }

    ATCancelTimer(&gPreviewTimer);
    ATCancelTimer(&gMultiTapTimer);
    gTapCount = 0;
    gButtonDown = NO;
    gDidFireLongPress = NO;

    if (gPassThroughCurrentPress || gForwardedDown || ATGetIvarObject(btn, "_overrideButtonUpHandler") != nil) {
        gPassThroughCurrentPress = NO;
        gForwardedDown = NO;
        ((void (*)(id, SEL))gOrig.cancelPress)(btn, _cmd);
    }
}

double ATEngineAdjustedLongPressTimeout(id arbiter, double timeout)
{
    double finalTimeout = timeout;
    if (!gApplyingCustomLP && [arbiter respondsToSelector:@selector(delegate)]) {
        id del = ((id (*)(id, SEL))objc_msgSend)(arbiter, @selector(delegate));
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
    return finalTimeout;
}

uint64_t ATEngineResolveArbiterDownTime(uint64_t origTime)
{
    if (gExecutingMultiTap && origTime == 0) {
        return gLastButtonDownTime ?: mach_absolute_time();
    }
    return origTime;
}

BOOL ATEngineShouldSuppressCoaching(void)
{
    return (gEnabled && gSuppressCoaching && (gDoubleAction || gTripleAction));
}

BOOL ATEngineShouldForcePerformWhenSuppressed(void)
{
    return (gExecutingMultiTap && !gRespectSuppression);
}

#pragma mark - 按需诊断快照导出

void ATEngineDumpDiagSnapshot(void)
{
    @autoreleasepool {
        NSDictionary *prefs = ATCopyLivePrefsDict();
        NSString *dName = ATDescribeStaccatoAction(gDoubleArchive, prefs[@ATKEY_DOUBLE_SECTION], prefs[@ATKEY_DOUBLE_NAME], NO) ?: @"";
        NSString *tName = ATDescribeStaccatoAction(gTripleArchive, prefs[@ATKEY_TRIPLE_SECTION], prefs[@ATKEY_TRIPLE_NAME], NO) ?: @"";

        NSDictionary *payload = @{
            @"version": @AT_VERSION,
            @"pid": @(getpid()),
            @"timestamp": @((long long)[[NSDate date] timeIntervalSince1970]),
            @"state": @{
                @"sbAlive": @YES,
                @"enabled": @(gEnabled),
                @"buttonHooked": @(gRingerButton != nil),
                @"dataSourceObserved": @(gObservedDataSource != nil),
                @"doubleConfigured": @(gDoubleAction != nil),
                @"tripleConfigured": @(gTripleAction != nil),
            },
            @"actions": @{
                @"doubleName": dName,
                @"doubleArchiveBytes": @(gDoubleArchive.length),
                @"tripleName": tName,
                @"tripleArchiveBytes": @(gTripleArchive.length),
            },
            @"config": @{
                @"multiTapWindowMs": @(gMultiTapWindowMs),
                @"previewDelayMs": @(gPreviewDelayMs),
                @"customLongPressEnabled": @(gCustomLongPressOn),
                @"customLongPressMs": @(gCustomLongPressMs),
                @"lastStockLongPressSec": @(gLastStockLPTimeout),
                @"respectSuppression": @(gRespectSuppression),
                @"allowScreenOff": @(gAllowScreenOff),
                @"allowLocked": @(gAllowLocked),
                @"suppressCoaching": @(gSuppressCoaching),
                @"tapHaptic": @(gTapHaptic),
                @"debugLog": @(gATDebugLog),
            },
            @"runtime": @{
                @"tapCount": @(gTapCount),
                @"buttonDown": @(gButtonDown),
                @"bypassHook": @(gBypassHook),
                @"lastEvent": gLastEventReason ?: @"none",
                @"lastEventTimestamp": @((long long)gLastEventTimestamp),
            },
        };

        NSError *err = nil;
        NSData *json = [NSJSONSerialization dataWithJSONObject:payload
                                                       options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                                         error:&err];
        if (!json || err) return;

        NSString *path = AT_JBROOT(@AT_DIAG_SNAPSHOT_PATH);
        if (![json writeToFile:path atomically:YES]) {
            [json writeToFile:@AT_DIAG_SNAPSHOT_PATH atomically:YES];
        }
    }
}
