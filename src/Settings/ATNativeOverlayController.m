// ActionButtonPlus 原生 3D「动作按钮」界面融合控制器实现。

#import "ATNativeOverlayController.h"
#import "ATSlotStoreRouter.h"
#import "ATCommon.h"
#import "ATLoc.h"
#import <objc/message.h>

static const void * const kATSegControlKey = &kATSegControlKey;
static const void * const kATGearButtonKey = &kATGearButtonKey;

static IMP gOrigABViewDidLoad = NULL;
static NSInteger gPendingInitialSlot = -1;
static __weak UIViewController *gActiveActionButtonVC = nil;

static BOOL ATIsTweakEnabled(void)
{
    NSDictionary *p = ATCopyLivePrefsDict();
    return [p[@ATKEY_ENABLED] ?: @ATDEF_ENABLED boolValue];
}

@interface ATActionButtonNavHelper : NSObject
+ (instancetype)sharedHelper;
- (void)segmentChanged:(UISegmentedControl *)seg;
- (void)openPrefsTapped:(id)sender;
@end

static void ATUpdateNavigationControls(UIViewController *vc);

static void ATSwitchToSlot(UIViewController *vc, ATTriggerSlot newSlot)
{
    if (!vc || newSlot == ATSlotRouterGetActiveSlot() || !gOrigABViewDidLoad) return;

    // 1. 必须先在旧槽位下卸载旧子控制器，避免收尾保存串写到新槽位
    NSArray<UIViewController *> *children = [vc.childViewControllers copy];
    for (UIViewController *oldChild in children) {
        [oldChild willMoveToParentViewController:nil];
        [oldChild.view removeFromSuperview];
        [oldChild removeFromParentViewController];
    }

    // 2. 切换活动槽位，并复用原生 ActionButtonSettings viewDidLoad 重建子控制器
    ATSlotRouterSetActiveSlot(newSlot);

    [UIView transitionWithView:vc.view
                      duration:0.18
                       options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowAnimatedContent
                    animations:^{
        ((void (*)(id, SEL))gOrigABViewDidLoad)(vc, @selector(viewDidLoad));
    } completion:nil];

    UIViewController *newChild = vc.childViewControllers.lastObject;
    if (newChild) {
        BOOL appeared = NO;
        Ivar iv = class_getInstanceVariable([newChild class], "isAppeared");
        if (iv) {
            uint8_t *p = (uint8_t *)(__bridge void *)newChild + ivar_getOffset(iv);
            appeared = (*p != 0);
        }
        if (!appeared) {
            [newChild beginAppearanceTransition:YES animated:NO];
            [newChild endAppearanceTransition];
        }
    }

    ATUpdateNavigationControls(vc);
}

static void ATUpdateNavigationControls(UIViewController *vc)
{
    if (!vc) return;
    ATInvalidateLangCache();

    BOOL enabled = ATIsTweakEnabled();
    if (!enabled) {
        if (vc.navigationItem.titleView &&
            vc.navigationItem.titleView == objc_getAssociatedObject(vc, kATSegControlKey)) {
            vc.navigationItem.titleView = nil;
        }
        if (vc.navigationItem.rightBarButtonItem &&
            vc.navigationItem.rightBarButtonItem == objc_getAssociatedObject(vc, kATGearButtonKey)) {
            vc.navigationItem.rightBarButtonItem = nil;
        }
        if (ATSlotRouterGetActiveSlot() != ATSlotLong) {
            ATSwitchToSlot(vc, ATSlotLong);
        }
        return;
    }

    UISegmentedControl *seg = objc_getAssociatedObject(vc, kATSegControlKey);
    NSArray<NSString *> *titles = @[
        ATLoc(@"长按", @"Hold"),
        ATLoc(@"双击", @"Double"),
        ATLoc(@"三击", @"Triple"),
    ];
    if (!seg) {
        seg = [[UISegmentedControl alloc] initWithItems:titles];
        seg.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        seg.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
        seg.selectedSegmentTintColor = [UIColor colorWithWhite:1.0 alpha:0.24];
        [seg setTitleTextAttributes:@{
            NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.85],
            NSFontAttributeName: [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold],
        } forState:UIControlStateNormal];
        [seg setTitleTextAttributes:@{
            NSForegroundColorAttributeName: [UIColor whiteColor],
            NSFontAttributeName: [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold],
        } forState:UIControlStateSelected];
        seg.frame = CGRectMake(0, 0, 216, 30);
        [seg addTarget:[ATActionButtonNavHelper sharedHelper]
                action:@selector(segmentChanged:)
      forControlEvents:UIControlEventValueChanged];
        objc_setAssociatedObject(vc, kATSegControlKey, seg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        for (NSUInteger i = 0; i < 3; i++) {
            [seg setTitle:titles[i] forSegmentAtIndex:i];
        }
    }
    ATTriggerSlot activeSlot = ATSlotRouterGetActiveSlot();
    if (seg.selectedSegmentIndex != activeSlot) {
        seg.selectedSegmentIndex = activeSlot;
    }
    vc.navigationItem.titleView = seg;

    UIBarButtonItem *gear = objc_getAssociatedObject(vc, kATGearButtonKey);
    if (!gear) {
        UIImage *img = [UIImage systemImageNamed:@"gearshape"];
        gear = [[UIBarButtonItem alloc] initWithImage:img
                                                style:UIBarButtonItemStylePlain
                                               target:[ATActionButtonNavHelper sharedHelper]
                                               action:@selector(openPrefsTapped:)];
        gear.tintColor = [UIColor whiteColor];
        gear.accessibilityLabel = ATLoc(@"动作多击设置", @"ActionButtonPlus Settings");
        objc_setAssociatedObject(vc, kATGearButtonKey, gear, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    vc.navigationItem.rightBarButtonItem = gear;
}

@implementation ATActionButtonNavHelper

+ (instancetype)sharedHelper
{
    static ATActionButtonNavHelper *sHelper = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sHelper = [[ATActionButtonNavHelper alloc] init];
    });
    return sHelper;
}

- (void)segmentChanged:(UISegmentedControl *)seg
{
    UIViewController *vc = gActiveActionButtonVC;
    if (!vc) return;
    NSInteger idx = seg.selectedSegmentIndex;
    if (idx < ATSlotLong || idx > ATSlotTriple) return;
    ATSwitchToSlot(vc, (ATTriggerSlot)idx);
}

- (void)openPrefsTapped:(id)sender
{
    UIViewController *vc = gActiveActionButtonVC;
    UINavigationController *nav = vc.navigationController;
    if (!vc || !nav) return;

    // 若导航栈里已有独立偏好页（从设置页点进来的场景），直接 pop 返回
    Class prefsCls = objc_getClass("ActionButtonPlusPrefsListController");
    if (prefsCls) {
        for (UIViewController *existing in nav.viewControllers) {
            if ([existing isKindOfClass:prefsCls]) {
                [nav popToViewController:existing animated:YES];
                return;
            }
        }
    }

    if (!prefsCls) {
        NSString *bundlePath = AT_JBROOT(@"/Library/PreferenceBundles/ActionButtonPlusPrefs.bundle");
        NSBundle *b = [NSBundle bundleWithPath:bundlePath];
        [b load];
        prefsCls = objc_getClass("ActionButtonPlusPrefsListController");
    }
    if (!prefsCls) return;

    UIViewController *prefsVC = [[prefsCls alloc] init];
    if (!prefsVC) return;

    if ([vc respondsToSelector:@selector(rootController)] &&
        [prefsVC respondsToSelector:@selector(setRootController:)]) {
        id rc = ((id (*)(id, SEL))objc_msgSend)(vc, @selector(rootController));
        ((void (*)(id, SEL, id))objc_msgSend)(prefsVC, @selector(setRootController:), rc);
    }
    if ([prefsVC respondsToSelector:@selector(setParentController:)]) {
        ((void (*)(id, SEL, id))objc_msgSend)(prefsVC, @selector(setParentController:), vc);
    }

    // 防止 ActionButtonSettings 的白色导航栏 tint 残留到浅色设置页
    nav.navigationBar.tintColor = nil;
    [nav pushViewController:prefsVC animated:YES];
}

@end

#pragma mark - 生命周期入口

void ATNativeOverlayRegisterOrigViewDidLoad(IMP origViewDidLoad)
{
    gOrigABViewDidLoad = origViewDidLoad;
}

void ATNativeOverlaySetPendingInitialSlot(ATTriggerSlot slot)
{
    if (slot >= ATSlotLong && slot <= ATSlotTriple) {
        gPendingInitialSlot = slot;
    }
}

void ATNativeOverlayHandleViewDidLoad(UIViewController *vc)
{
    gActiveActionButtonVC = vc;
    if (ATIsTweakEnabled() && gPendingInitialSlot >= ATSlotLong && gPendingInitialSlot <= ATSlotTriple) {
        ATSlotRouterSetActiveSlot((ATTriggerSlot)gPendingInitialSlot);
        gPendingInitialSlot = -1;
    } else {
        ATSlotRouterSetActiveSlot(ATSlotLong);
    }

    if (gOrigABViewDidLoad) {
        ((void (*)(id, SEL))gOrigABViewDidLoad)(vc, @selector(viewDidLoad));
    }
    ATUpdateNavigationControls(vc);
}

void ATNativeOverlayHandleViewWillAppear(UIViewController *vc)
{
    gActiveActionButtonVC = vc;
    ATUpdateNavigationControls(vc);

    if (ATIsTweakEnabled() && gPendingInitialSlot >= ATSlotLong && gPendingInitialSlot <= ATSlotTriple) {
        ATTriggerSlot targetSlot = (ATTriggerSlot)gPendingInitialSlot;
        gPendingInitialSlot = -1;
        ATSwitchToSlot(vc, targetSlot);
        UISegmentedControl *seg = objc_getAssociatedObject(vc, kATSegControlKey);
        if (seg) seg.selectedSegmentIndex = ATSlotRouterGetActiveSlot();
    }
}

void ATNativeOverlayHandleViewWillDisappear(UIViewController *vc)
{
    // 仅在真正退出该页面（pop / dismiss）时归位为长按；弹出快捷指令/辅助功能 sheet 时保持当前槽位。
    // ActionStore 的 actionSaveTask 为异步保存，退出页面时延迟 1.2s 归位，避免未落盘的写入串回长按。
    if (vc.isMovingFromParentViewController || vc.isBeingDismissed) {
        if (gActiveActionButtonVC == vc) {
            gActiveActionButtonVC = nil;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (gActiveActionButtonVC == nil) {
                ATSlotRouterSetActiveSlot(ATSlotLong);
            }
        });
    }
}
