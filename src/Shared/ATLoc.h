// ActionButtonPlus UI 本地化与通用弹窗（仅 Preferences 侧引用，绝不进入 SpringBoard）：
//   - 支持简体中文（zh）、英文（en）与俄文（ru），默认跟随系统语言
//   - 支持设置内即时切换语言（存入 com.starmoor.actionbuttonplus 域 language 键）

#pragma once

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

NSString *ATReadLangPref(void);
void ATInvalidateLangCache(void);
int ATResolvedLangCode(void);
BOOL ATIsChineseUI(void);
BOOL ATIsRussianUI(void);
void ATWriteLangPref(NSString *code);
NSString *ATLoc(NSString *zh, NSString *en);
NSString *ATLoc3(NSString *zh, NSString *en, NSString *ru);
NSString *ATCurrentLangDisplayName(void);
void ATPresentLanguagePicker(UIViewController *vc, UIView *sourceView, void (^onChanged)(void));
void ATPresentAboutAlert(UIViewController *vc);

#ifdef __cplusplus
}
#endif
