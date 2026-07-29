// ActionButtonPlus 槽位偏好路由接口（Preferences 进程）：
// 在原生「动作按钮」3D 界面切至「双击 / 三击」分段时，将系统对 com.apple.springboard
// Staccato 键的 NSUserDefaults / CFPreferences 读写透明重定向至本插件独立偏好域。

#pragma once

#import <Foundation/Foundation.h>
#include <CoreFoundation/CoreFoundation.h>
#import "ATCommon.h"

#ifdef __cplusplus
extern "C" {
#endif

ATTriggerSlot ATSlotRouterGetActiveSlot(void);
void ATSlotRouterSetActiveSlot(ATTriggerSlot slot);

BOOL ATSlotRouterShouldRouteDefaultsKey(id defaults, NSString *key);
BOOL ATSlotRouterShouldRouteCFKey(CFStringRef key, CFStringRef appID);

id ATSlotRouterReadValue(NSString *key);
void ATSlotRouterWriteValue(id value, NSString *key);

// 处理 CFPreferencesSetMultiple：若命中 Staccato 键则分流写入，并返回剩余未拦截键值；
// 返回 YES 表示至少拦截了一个键（outRemainingSet / outRemainingRemove 均为空时可直接跳过原调用）。
BOOL ATSlotRouterFilterCFSetMultiple(CFDictionaryRef keysToSet,
                                     CFArrayRef keysToRemove,
                                     CFStringRef appID,
                                     NSDictionary *__autoreleasing *outRemainingSet,
                                     NSArray *__autoreleasing *outRemainingRemove);

#ifdef __cplusplus
}
#endif
