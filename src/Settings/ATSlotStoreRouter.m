// ActionButtonPlus 槽位偏好路由实现（Preferences 进程）。

#import "ATSlotStoreRouter.h"

static ATTriggerSlot gActiveEditingSlot = ATSlotLong;

ATTriggerSlot ATSlotRouterGetActiveSlot(void)
{
    return gActiveEditingSlot;
}

void ATSlotRouterSetActiveSlot(ATTriggerSlot slot)
{
    gActiveEditingSlot = slot;
}

BOOL ATSlotRouterShouldRouteDefaultsKey(id defaults, NSString *key)
{
    (void)defaults;
    if (gActiveEditingSlot != ATSlotDouble && gActiveEditingSlot != ATSlotTriple) return NO;
    if (![key isKindOfClass:[NSString class]]) return NO;
    return [key isEqualToString:AT_SB_KEY_ARCHIVE] || [key isEqualToString:AT_SB_KEY_SECTION];
}

BOOL ATSlotRouterShouldRouteCFKey(CFStringRef key, CFStringRef appID)
{
    if (gActiveEditingSlot != ATSlotDouble && gActiveEditingSlot != ATSlotTriple) return NO;
    if (!key || !appID) return NO;
    if (!CFEqual(appID, (__bridge CFStringRef)AT_SB_DOMAIN)) return NO;
    return CFEqual(key, (__bridge CFStringRef)AT_SB_KEY_ARCHIVE) ||
           CFEqual(key, (__bridge CFStringRef)AT_SB_KEY_SECTION);
}

id ATSlotRouterReadValue(NSString *key)
{
    NSString *archKey = nil, *secKey = nil, *nameKey = nil;
    ATSlotKeys(gActiveEditingSlot, &archKey, &secKey, &nameKey);
    NSDictionary *p = ATCopyLivePrefsDict();

    if ([key isEqualToString:AT_SB_KEY_ARCHIVE]) {
        id arch = p[archKey];
        if ([arch isKindOfClass:[NSData class]] && [(NSData *)arch length] > 0) {
            return arch;
        }
        return ATArchiveNothingStaccatoAction();
    }
    if ([key isEqualToString:AT_SB_KEY_SECTION]) {
        id sec = p[secKey];
        if ([sec isKindOfClass:[NSString class]] && [(NSString *)sec length] > 0) {
            return sec;
        }
        // 未覆盖选区时必须返回 nil，不能返回 @"Nothing"（否则 ActionStore 会覆盖掉已存的 Archive）
        return nil;
    }
    return nil;
}

void ATSlotRouterWriteValue(id value, NSString *key)
{
    NSString *archKey = nil, *secKey = nil, *nameKey = nil;
    ATSlotKeys(gActiveEditingSlot, &archKey, &secKey, &nameKey);
    if (!archKey) return;

    id storeVal = (value && value != [NSNull null]) ? value : nil;

    if ([key isEqualToString:AT_SB_KEY_ARCHIVE]) {
        if ([storeVal isKindOfClass:[NSData class]] && [(NSData *)storeVal length] > 0) {
            id act = ATUnarchiveStaccatoAction((NSData *)storeVal);
            if (act && ATIsNothingStaccatoAction(act)) {
                ATSetPrefValue(archKey, nil);
                ATSetPrefValue(nameKey, nil);
            } else {
                ATSetPrefValue(archKey, storeVal);
                NSString *dispName = ATExtractActionDisplayName(act);
                ATSetPrefValue(nameKey, dispName);
            }
        } else {
            ATSetPrefValue(archKey, nil);
            ATSetPrefValue(nameKey, nil);
        }
        ATNotifyPrefsChanged();
        return;
    }

    if ([key isEqualToString:AT_SB_KEY_SECTION]) {
        if ([storeVal isKindOfClass:[NSString class]] && [(NSString *)storeVal length] > 0) {
            ATSetPrefValue(secKey, storeVal);
        } else {
            ATSetPrefValue(secKey, nil);
        }
        ATNotifyPrefsChanged();
    }
}

BOOL ATSlotRouterFilterCFSetMultiple(CFDictionaryRef keysToSet,
                                     CFArrayRef keysToRemove,
                                     CFStringRef appID,
                                     NSDictionary *__autoreleasing *outRemainingSet,
                                     NSArray *__autoreleasing *outRemainingRemove)
{
    if ((gActiveEditingSlot != ATSlotDouble && gActiveEditingSlot != ATSlotTriple) ||
        !appID || !CFEqual(appID, (__bridge CFStringRef)AT_SB_DOMAIN)) {
        return NO;
    }

    NSDictionary *srcSet = (__bridge NSDictionary *)keysToSet;
    NSArray *srcRem = (__bridge NSArray *)keysToRemove;
    NSMutableDictionary *remSet = srcSet ? [NSMutableDictionary dictionaryWithCapacity:srcSet.count] : nil;
    NSMutableArray *remArr = srcRem ? [NSMutableArray arrayWithCapacity:srcRem.count] : nil;
    BOOL intercepted = NO;

    for (id k in srcSet) {
        if ([k isKindOfClass:[NSString class]] &&
            ([k isEqualToString:AT_SB_KEY_ARCHIVE] || [k isEqualToString:AT_SB_KEY_SECTION])) {
            ATSlotRouterWriteValue(srcSet[k], (NSString *)k);
            intercepted = YES;
        } else if (remSet) {
            remSet[k] = srcSet[k];
        }
    }
    for (id k in srcRem) {
        if ([k isKindOfClass:[NSString class]] &&
            ([k isEqualToString:AT_SB_KEY_ARCHIVE] || [k isEqualToString:AT_SB_KEY_SECTION])) {
            ATSlotRouterWriteValue(nil, (NSString *)k);
            intercepted = YES;
        } else if (remArr) {
            [remArr addObject:k];
        }
    }

    if (intercepted) {
        if (outRemainingSet)    *outRemainingSet    = remSet.count ? [remSet copy] : nil;
        if (outRemainingRemove) *outRemainingRemove = remArr.count ? [remArr copy] : nil;
    }
    return intercepted;
}
