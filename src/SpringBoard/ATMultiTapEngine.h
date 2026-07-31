// ActionButtonPlus SpringBoard 多击引擎接口：
// 与 Logos Hook 薄胶水层（Tweak.x）解耦，负责偏好热重载、动作缓存、多击状态机、
// 场景接管守卫、自定义长按时长与原子重放执行。

#pragma once

#import <Foundation/Foundation.h>
#import <objc/runtime.h>

typedef struct {
    IMP buttonDown;
    IMP buttonLongPress;
    IMP buttonUp;
    IMP cancelPress;
    IMP arbiterDownTime;
    IMP selectedSystemAction;
} ATSpringBoardOrigIMPs;

typedef void (*ATInstallDataSourceHookFn)(id dataSource);

#ifdef __cplusplus
extern "C" {
#endif

// 初始化引擎并加载初始偏好
void ATEngineBootstrap(const ATSpringBoardOrigIMPs *imps, ATInstallDataSourceHookFn installDSHook);
void ATEngineUpdateSelectedActionOrigIMP(IMP origIMP);

// 偏好重载、状态位掩码广播与按需诊断快照
void ATEngineReloadPrefsLive(void);
void ATEnginePublishRuntimeState(void);
void ATEngineDumpDiagSnapshot(void);

// 绑定 SBRingerHardwareButton 实例（初始化 / 协调器就绪 / 按下时惰性调用）
void ATEngineAttachRingerButton(id btn);

// Hook 路由处理入口
id ATEngineResolveSelectedSystemAction(id dataSource, SEL _cmd);
void ATEngineHandleButtonDown(id btn, SEL _cmd, id arbiter);
void ATEngineHandleButtonLongPress(id btn, SEL _cmd, id arbiter);
void ATEngineHandleButtonUp(id btn, SEL _cmd, id arbiter);
void ATEngineHandleCancelPress(id btn, SEL _cmd);
double ATEngineAdjustedLongPressTimeout(id arbiter, double timeout);
uint64_t ATEngineResolveArbiterDownTime(uint64_t origTime);
BOOL ATEngineShouldSuppressCoaching(void);
BOOL ATEngineShouldForcePerformWhenSuppressed(void);

#ifdef __cplusplus
}
#endif
