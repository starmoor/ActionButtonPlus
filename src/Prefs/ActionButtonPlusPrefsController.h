// ActionButtonPlus（动作多击）PreferenceLoader 主控制器声明。
// 类名 ActionButtonPlusPrefsListController 须与 Info.plist NSPrincipalClass 保持一致。

#pragma once

#import <UIKit/UIKit.h>

@interface PSListController : UIViewController {
@protected
    NSArray *_specifiers;
}
- (NSArray *)specifiers;
- (void)reloadSpecifiers;
- (void)reloadSpecifierID:(NSString *)identifier animated:(BOOL)animated;
- (void)insertSpecifier:(id)specifier afterSpecifierID:(NSString *)afterID animated:(BOOL)animated;
- (void)insertContiguousSpecifiers:(NSArray *)specifiers afterSpecifierID:(NSString *)afterID animated:(BOOL)animated;
- (void)removeSpecifierID:(NSString *)identifier animated:(BOOL)animated;
- (id)specifierForID:(NSString *)identifier;
- (id)rootController;
- (id)parentController;
@end

@interface ActionButtonPlusPrefsListController : PSListController
@end
