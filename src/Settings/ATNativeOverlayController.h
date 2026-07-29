// ActionButtonPlus 原生 3D「动作按钮」界面融合控制器：
// 在导航栏嵌入「长按 | 双击 | 三击」毛玻璃分段控制器与设置齿轮按钮，
// 负责槽位切换时安全重建原生子控制器与退出时的延迟归位。

#pragma once

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "ATCommon.h"

#ifdef __cplusplus
extern "C" {
#endif

void ATNativeOverlayRegisterOrigViewDidLoad(IMP origViewDidLoad);
void ATNativeOverlaySetPendingInitialSlot(ATTriggerSlot slot);

void ATNativeOverlayHandleViewDidLoad(UIViewController *vc);
void ATNativeOverlayHandleViewWillAppear(UIViewController *vc);
void ATNativeOverlayHandleViewWillDisappear(UIViewController *vc);

#ifdef __cplusplus
}
#endif
