// ActionButtonPlus SpringBoard Hook 薄胶水层：
// 仅负责安装 SBRingerHardwareButton / SBHIDButtonStateArbiter / SBSystemActionControl /
// SBSystemAction 与 DataSource Hook，并将事件路由至 ATMultiTapEngine。

#import <Foundation/Foundation.h>
#import <substrate.h>
#import <objc/runtime.h>
#include <notify.h>

#import "ATCommon.h"
#import "ATLog.h"
#import "ATMultiTapEngine.h"

static IMP o_initWithCtrlSupp        = NULL;
static IMP o_setHardwareCoordinator  = NULL;
static IMP o_buttonDown              = NULL;
static IMP o_buttonLongPress         = NULL;
static IMP o_buttonUp                = NULL;
static IMP o_cancelPress             = NULL;
static IMP o_setLongPressTimeout     = NULL;
static IMP o_arbiterDownTime         = NULL;
static IMP o_canPresentCoaching      = NULL;
static IMP o_shouldPerformSuppressed = NULL;
static IMP o_selectedSystemAction    = NULL;
static Class gHookedDataSourceClass  = Nil;

#pragma mark - 动态 DataSource Hook

static id H_selectedSystemAction(id self, SEL _cmd)
{
    return ATEngineResolveSelectedSystemAction(self, _cmd);
}

static void ATInstallDataSourceHookIfNeeded(id dataSource)
{
    if (!dataSource || gHookedDataSourceClass) return;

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
        ATEngineUpdateSelectedActionOrigIMP(o_selectedSystemAction);
        ATLog("Hooked selectedSystemAction on %s", class_getName(targetCls));
    }
}

#pragma mark - SBRingerHardwareButton Hooks

static id H_initWithCtrlSupp(id self, SEL _cmd, id ctrl, id supp)
{
    id ret = ((id (*)(id, SEL, id, id))o_initWithCtrlSupp)(self, _cmd, ctrl, supp);
    if (ret) ATEngineAttachRingerButton(ret);
    return ret;
}

static void H_setHardwareCoordinator(id self, SEL _cmd, id coordinator)
{
    ((void (*)(id, SEL, id))o_setHardwareCoordinator)(self, _cmd, coordinator);
    ATEngineAttachRingerButton(self);
}

static void H_buttonDown(id self, SEL _cmd, id arbiter)
{
    ATEngineHandleButtonDown(self, _cmd, arbiter);
}

static void H_buttonLongPress(id self, SEL _cmd, id arbiter)
{
    ATEngineHandleButtonLongPress(self, _cmd, arbiter);
}

static void H_buttonUp(id self, SEL _cmd, id arbiter)
{
    ATEngineHandleButtonUp(self, _cmd, arbiter);
}

static void H_cancelPress(id self, SEL _cmd)
{
    ATEngineHandleCancelPress(self, _cmd);
}

#pragma mark - SBHIDButtonStateArbiter / SBSystemActionControl / SBSystemAction Hooks

static void H_setLongPressTimeout(id self, SEL _cmd, double timeout)
{
    double adjusted = ATEngineAdjustedLongPressTimeout(self, timeout);
    ((void (*)(id, SEL, double))o_setLongPressTimeout)(self, _cmd, adjusted);
}

static uint64_t H_arbiterDownTime(id self, SEL _cmd)
{
    uint64_t t = ((uint64_t (*)(id, SEL))o_arbiterDownTime)(self, _cmd);
    return ATEngineResolveArbiterDownTime(t);
}

static BOOL H_canPresentCoaching(id self, SEL _cmd, id controller, id action)
{
    if (ATEngineShouldSuppressCoaching()) return NO;
    return ((BOOL (*)(id, SEL, id, id))o_canPresentCoaching)(self, _cmd, controller, action);
}

static BOOL H_shouldPerformWhenSuppressed(id self, SEL _cmd)
{
    if (ATEngineShouldForcePerformWhenSuppressed()) return YES;
    return ((BOOL (*)(id, SEL))o_shouldPerformSuppressed)(self, _cmd);
}

#pragma mark - 构造入口

%ctor
{
    @autoreleasepool {
        Class ringerCls = objc_getClass("SBRingerHardwareButton");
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

        ATSpringBoardOrigIMPs imps = {
            .buttonDown           = o_buttonDown,
            .buttonLongPress      = o_buttonLongPress,
            .buttonUp             = o_buttonUp,
            .cancelPress          = o_cancelPress,
            .arbiterDownTime      = o_arbiterDownTime,
            .selectedSystemAction = o_selectedSystemAction,
        };
        ATEngineBootstrap(&imps, ATInstallDataSourceHookIfNeeded);

        ATLog("ctor: ringerCls=%@ arbiterCls=%@ sysCtrlCls=%@ sysActCls=%@",
              ringerCls, arbiterCls, sysCtrlCls, sysActCls);

        int t1 = 0, t2 = 0, t3 = 0;
        notify_register_dispatch(AT_NOTE_PREFS_CHANGED, &t1, dispatch_get_main_queue(), ^(__unused int tok) {
            ATEngineReloadPrefsLive();
        });
        notify_register_dispatch(AT_NOTE_STATUS_REQ, &t2, dispatch_get_main_queue(), ^(__unused int tok) {
            ATEnginePublishRuntimeState();
        });
        notify_register_dispatch(AT_NOTE_DIAG_REQ, &t3, dispatch_get_main_queue(), ^(__unused int tok) {
            ATEngineDumpDiagSnapshot();
        });
    }
}
