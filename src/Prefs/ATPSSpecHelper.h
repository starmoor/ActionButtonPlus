// Preferences.framework 私有运行时辅助：PSSpecifier / PSListController 的构造、属性与
// 查询接口全走 objc_msgSend 动态探测（respondsToSelector 先行），不链接私有头文件。

#pragma once

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>

enum {
    kATGroupCell      = 0,
    kATListItemCell   = 3,
    kATTitleValueCell = 4,
    kATSliderCell     = 5,
    kATSwitchCell     = 6,
    kATButtonCell     = 13,
};

static inline NSString *ATSpecIdent(id sp)
{
    if (!sp) return nil;
    if ([sp respondsToSelector:@selector(identifier)])
        return ((id (*)(id, SEL))objc_msgSend)(sp, @selector(identifier));
    if ([sp respondsToSelector:@selector(propertyForKey:)])
        return ((id (*)(id, SEL, id))objc_msgSend)(sp, @selector(propertyForKey:), @"id");
    return nil;
}

static inline id ATSpecProp(id sp, NSString *key)
{
    if (sp && [sp respondsToSelector:@selector(propertyForKey:)])
        return ((id (*)(id, SEL, id))objc_msgSend)(sp, @selector(propertyForKey:), key);
    return nil;
}

static inline void ATSpecSetProperty(id sp, id value, NSString *key)
{
    if (sp && [sp respondsToSelector:@selector(setProperty:forKey:)])
        ((void (*)(id, SEL, id, id))objc_msgSend)(sp, @selector(setProperty:forKey:), value, key);
}

static inline id ATSpecAtIndexPath(id controller, id indexPath)
{
    if (controller && indexPath && [controller respondsToSelector:@selector(specifierAtIndexPath:)])
        return ((id (*)(id, SEL, id))objc_msgSend)(controller, @selector(specifierAtIndexPath:), indexPath);
    return nil;
}

static inline IMP ATSuperIMPFor(Class c, SEL sel)
{
    for (Class s = class_getSuperclass(c); s; s = class_getSuperclass(s)) {
        Method m = class_getInstanceMethod(s, sel);
        if (m) return method_getImplementation(m);
    }
    return NULL;
}

static inline id ATMakeSpec(NSString *name, id target, SEL setSel, SEL getSel, long cellType, NSString *ident)
{
    Class specCls = objc_getClass("PSSpecifier");
    if (!specCls) return nil;
    id sp = ((id (*)(Class, SEL, id, id, SEL, SEL, Class, long, BOOL))objc_msgSend)(
        specCls,
        @selector(preferenceSpecifierNamed:target:set:get:detail:cell:edit:),
        name, target, setSel, getSel, Nil, cellType, NO);
    if (sp && ident) {
        ATSpecSetProperty(sp, ident, @"id");
    }
    return sp;
}

static inline id ATMakeGroupSpec(NSString *ident, NSString *name, NSString *footer)
{
    Class specCls = objc_getClass("PSSpecifier");
    if (!specCls) return nil;
    id grp = ((id (*)(Class, SEL, id, id))objc_msgSend)(
        specCls, @selector(groupSpecifierWithID:name:), ident, name);
    if (grp && footer) {
        ATSpecSetProperty(grp, footer, @"footerText");
    }
    return grp;
}

static inline id ATMakeSwitchSpec(NSString *name, id target, SEL setSel, SEL getSel, BOOL defVal, NSString *ident)
{
    id sp = ATMakeSpec(name, target, setSel, getSel, kATSwitchCell, ident);
    if (sp) {
        ATSpecSetProperty(sp, @(defVal), @"default");
    }
    return sp;
}

static inline id ATMakeSliderSpec(id target, SEL setSel, SEL getSel, int minVal, int maxVal, int defVal, NSString *ident)
{
    id sp = ATMakeSpec(@"", target, setSel, getSel, kATSliderCell, ident);
    if (sp) {
        ATSpecSetProperty(sp, @(minVal), @"min");
        ATSpecSetProperty(sp, @(maxVal), @"max");
        ATSpecSetProperty(sp, @(defVal), @"default");
        ATSpecSetProperty(sp, @NO, @"showValue");
        ATSpecSetProperty(sp, @YES, @"isContinuous");
    }
    return sp;
}

static inline id ATMakeButtonSpec(NSString *name, id target, SEL actionSel, NSString *ident)
{
    id sp = ATMakeSpec(name, target, NULL, NULL, kATButtonCell, ident);
    if (sp && actionSel) {
        if ([sp respondsToSelector:@selector(setButtonAction:)]) {
            ((void (*)(id, SEL, SEL))objc_msgSend)(sp, @selector(setButtonAction:), actionSel);
        } else {
            ATSpecSetProperty(sp, NSStringFromSelector(actionSel), @"action");
        }
    }
    return sp;
}
