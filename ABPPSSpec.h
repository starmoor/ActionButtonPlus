// Preferences.framework 私有运行时辅助：PSSpecifier / PSListController 的属性与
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
