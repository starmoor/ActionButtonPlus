// ActionButtonPlus（动作多击）PreferenceLoader 设置控制器

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <notify.h>

#include "ABPCommon.h"
#include "ABPLoc.h"
#include "ABPPSSpec.h"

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

#pragma mark - Specifier 构造与偏好读写

static id ATMakeSpec(NSString *name, id target, SEL setSel, SEL getSel, long cellType, NSString *ident)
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

static id ATMakeGroupSpec(NSString *ident, NSString *name, NSString *footer)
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

static int ATReadPrefInt(CFStringRef key, int defVal, int lo, int hi)
{
    CFPreferencesAppSynchronize(CFSTR(AT_PREFS_DOMAIN));
    CFPropertyListRef v = CFPreferencesCopyAppValue(key, CFSTR(AT_PREFS_DOMAIN));
    if (!v) return defVal;
    id obj = CFBridgingRelease(v);
    if ([obj respondsToSelector:@selector(intValue)]) {
        return ATClampInt([obj intValue], lo, hi);
    }
    return defVal;
}

static BOOL ATReadPrefBool(CFStringRef key, BOOL defVal)
{
    CFPreferencesAppSynchronize(CFSTR(AT_PREFS_DOMAIN));
    CFPropertyListRef v = CFPreferencesCopyAppValue(key, CFSTR(AT_PREFS_DOMAIN));
    if (!v) return defVal;
    id obj = CFBridgingRelease(v);
    if ([obj respondsToSelector:@selector(boolValue)]) {
        return [obj boolValue];
    }
    return defVal;
}

static void ATWritePrefAndNotify(CFStringRef key, CFPropertyListRef val)
{
    CFPreferencesSetValue(key, val, CFSTR(AT_PREFS_DOMAIN),
                          kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesAppSynchronize(CFSTR(AT_PREFS_DOMAIN));
    ATNotifyPrefsChanged();
}

#pragma mark - ActionButtonPlusPrefsListController

@interface ActionButtonPlusPrefsListController : PSListController {
    int _renderedLangCode;
    int _stateTok;
    uint64_t _lastStateBits;
    NSTimer *_pollTimer;
    BOOL _showingCustomLPSlider;
    id _langObserver;
    id _fgObserver;
}
@end

@implementation ActionButtonPlusPrefsListController

- (instancetype)init
{
    self = [super init];
    if (self) {
        _stateTok = -1;
        notify_register_check(AT_NOTE_STATE, &_stateTok);
        _showingCustomLPSlider = ATReadPrefBool(CFSTR(ATKEY_CUSTOM_LP_ENABLED), ATDEF_CUSTOM_LP_ENABLED);
    }
    return self;
}

- (void)dealloc
{
    [_pollTimer invalidate];
    _pollTimer = nil;
    if (_langObserver) {
        [[NSNotificationCenter defaultCenter] removeObserver:_langObserver];
        _langObserver = nil;
    }
    if (_fgObserver) {
        [[NSNotificationCenter defaultCenter] removeObserver:_fgObserver];
        _fgObserver = nil;
    }
    if (_stateTok >= 0) {
        notify_cancel(_stateTok);
        _stateTok = -1;
    }
}

- (void)updateLocalizedTitle
{
    self.title = ATLoc(@"动作多击", @"ActionButtonPlus");
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    _renderedLangCode = ATResolvedLangCode();
    [self updateLocalizedTitle];

    __weak typeof(self) weakSelf = self;
    _fgObserver = [[NSNotificationCenter defaultCenter]
        addObserverForName:UIApplicationWillEnterForegroundNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(__unused NSNotification *note) {
        __strong typeof(weakSelf) s = weakSelf;
        if (s) {
            notify_post(AT_NOTE_STATUS_REQ);
            [s reloadSpecifiers];
        }
    }];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];

    // 从黑色 3D ActionButtonSettings 跳转过来时，确保恢复标准导航栏颜色
    if (self.navigationController && self.navigationController.navigationBar.tintColor == [UIColor whiteColor]) {
        self.navigationController.navigationBar.tintColor = nil;
    }

    ATInvalidateLangCache();
    int curLang = ATResolvedLangCode();
    if (curLang != _renderedLangCode) {
        _renderedLangCode = curLang;
        [self updateLocalizedTitle];
    }

    _showingCustomLPSlider = ATReadPrefBool(CFSTR(ATKEY_CUSTOM_LP_ENABLED), ATDEF_CUSTOM_LP_ENABLED);
    notify_post(AT_NOTE_STATUS_REQ);
    _lastStateBits = [self readRuntimeState];
    [self reloadSpecifiers];

    [_pollTimer invalidate];
    _pollTimer = [NSTimer scheduledTimerWithTimeInterval:0.8
                                                  target:self
                                                selector:@selector(onPollTimerTick:)
                                                userInfo:nil
                                                 repeats:YES];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    [_pollTimer invalidate];
    _pollTimer = nil;
}

- (uint64_t)readRuntimeState
{
    if (_stateTok < 0) return 0;
    uint64_t st = 0;
    if (notify_get_state(_stateTok, &st) == NOTIFY_STATUS_OK) return st;
    return 0;
}

- (void)onPollTimerTick:(NSTimer *)timer
{
    uint64_t st = [self readRuntimeState];
    if (st != _lastStateBits) {
        _lastStateBits = st;
        [self reloadSpecifierID:@"AT_SPEC_STATUS" animated:NO];
    }
}

#pragma mark - 构造 Specifiers

- (NSArray *)buildCustomLPSliderSpecifiers
{
    NSMutableArray *list = [NSMutableArray array];
    id valSpec = ATMakeSpec(
        ATLoc(@"长按触发时长", @"Long Press Duration"),
        self, NULL, @selector(getCustomLPText:),
        kATTitleValueCell, @"AT_SPEC_CUSTOM_LP_VAL");
    if (valSpec) [list addObject:valSpec];

    id sliderSpec = ATMakeSpec(
        @"", self, @selector(setCustomLPValue:specifier:), @selector(getCustomLPValue:),
        kATSliderCell, @"AT_SPEC_CUSTOM_LP_SLIDER");
    if (sliderSpec) {
        ATSpecSetProperty(sliderSpec, @(ATMIN_CUSTOM_LP_MS), @"min");
        ATSpecSetProperty(sliderSpec, @(ATMAX_CUSTOM_LP_MS), @"max");
        ATSpecSetProperty(sliderSpec, @(ATDEF_CUSTOM_LP_MS), @"default");
        ATSpecSetProperty(sliderSpec, @NO, @"showValue");
        ATSpecSetProperty(sliderSpec, @YES, @"isContinuous");
        [list addObject:sliderSpec];
    }
    return list;
}

- (NSArray *)specifiers
{
    if (!_specifiers) {
        NSMutableArray *arr = [NSMutableArray array];

        // 1. 核心开关与运行状态
        id mainGrp = ATMakeGroupSpec(
            @"AT_GRP_MAIN",
            ATLoc(@"核心与状态", @"Core & Status"),
            ATLoc(@"仅支持长按（原生）、双击与三击，不提供单击以彻底避免误触；所有动作复用系统原生执行链与灵动岛动画。",
                  @"Supports native Long Press, Double Press, and Triple Press (no single press to prevent accidental triggers). All actions run through iOS's native Dynamic Island & haptic pipeline."));
        if (mainGrp) [arr addObject:mainGrp];

        id enableSpec = ATMakeSpec(
            ATLoc(@"启用动作多击", @"Enable ActionButtonPlus"),
            self, @selector(setEnabled:specifier:), @selector(getEnabled:),
            kATSwitchCell, @"AT_SPEC_ENABLED");
        if (enableSpec) {
            ATSpecSetProperty(enableSpec, @YES, @"default");
            [arr addObject:enableSpec];
        }

        id statusSpec = ATMakeSpec(
            ATLoc(@"运行状态", @"Status"),
            self, NULL, @selector(getStatusText:),
            kATTitleValueCell, @"AT_SPEC_STATUS");
        if (statusSpec) [arr addObject:statusSpec];

        // 2. 触发动作配置（直通原生 3D 界面）
        id actionsGrp = ATMakeGroupSpec(
            @"AT_GRP_ACTIONS",
            ATLoc(@"触发动作配置", @"Trigger Actions"),
            ATLoc(@"点击任意触发方式将直接打开系统原生「动作按钮」3D 选择界面并定位到对应槽位；你也可以直接在「设置 → 动作按钮」顶部切换触发方式。",
                  @"Tap any trigger to open Apple's native Action Button 3D picker directly on that slot. You can also switch triggers at the top of Settings → Action Button."));
        if (actionsGrp) [arr addObject:actionsGrp];

        id longSpec = ATMakeSpec(
            ATLoc(@"长按（原生）", @"Long Press (Native)"),
            self, NULL, @selector(getLongActionSummary:),
            kATTitleValueCell, @"AT_SPEC_SLOT_LONG");
        if (longSpec) [arr addObject:longSpec];

        id doubleSpec = ATMakeSpec(
            ATLoc(@"双击", @"Double Press"),
            self, NULL, @selector(getDoubleActionSummary:),
            kATTitleValueCell, @"AT_SPEC_SLOT_DOUBLE");
        if (doubleSpec) [arr addObject:doubleSpec];

        id tripleSpec = ATMakeSpec(
            ATLoc(@"三击", @"Triple Press"),
            self, NULL, @selector(getTripleActionSummary:),
            kATTitleValueCell, @"AT_SPEC_SLOT_TRIPLE");
        if (tripleSpec) [arr addObject:tripleSpec];

        id openNativeBtn = ATMakeSpec(
            ATLoc(@"前往系统「动作按钮」3D 界面", @"Open Native Action Button UI"),
            self, NULL, NULL, kATButtonCell, @"AT_SPEC_OPEN_NATIVE");
        if (openNativeBtn) {
            if ([openNativeBtn respondsToSelector:@selector(setButtonAction:)]) {
                ((void (*)(id, SEL, SEL))objc_msgSend)(openNativeBtn, @selector(setButtonAction:), @selector(openNativeActionButton:));
            } else {
                ATSpecSetProperty(openNativeBtn, NSStringFromSelector(@selector(openNativeActionButton:)), @"action");
            }
            [arr addObject:openNativeBtn];
        }

        // 3. 触发手感与防误触
        id feelGrp = ATMakeGroupSpec(
            @"AT_GRP_FEEL",
            ATLoc(@"触发手感与防误触", @"Timing & Anti-Accidental"),
            ATLoc(@"「长按预览延迟」会推迟首击灵动岛展开的时机，避免快速双击/三击时灵动岛闪现。如未设置三击动作，双击抬手瞬间即刻响应，零多余等待。",
                  @"Preview Delay postpones the Dynamic Island hold preview on the first tap so quick double/triple presses never flicker. When Triple Press is Not Set, Double Press triggers immediately on the second release with zero extra delay."));
        if (feelGrp) [arr addObject:feelGrp];

        id winValSpec = ATMakeSpec(
            ATLoc(@"多击判定窗口", @"Multi-Press Window"),
            self, NULL, @selector(getMultiTapText:),
            kATTitleValueCell, @"AT_SPEC_MULTITAP_VAL");
        if (winValSpec) [arr addObject:winValSpec];

        id winSlider = ATMakeSpec(
            @"", self, @selector(setMultiTapValue:specifier:), @selector(getMultiTapValue:),
            kATSliderCell, @"AT_SPEC_MULTITAP_SLIDER");
        if (winSlider) {
            ATSpecSetProperty(winSlider, @(ATMIN_MULTI_TAP_MS), @"min");
            ATSpecSetProperty(winSlider, @(ATMAX_MULTI_TAP_MS), @"max");
            ATSpecSetProperty(winSlider, @(ATDEF_MULTI_TAP_MS), @"default");
            ATSpecSetProperty(winSlider, @NO, @"showValue");
            ATSpecSetProperty(winSlider, @YES, @"isContinuous");
            [arr addObject:winSlider];
        }

        id prevValSpec = ATMakeSpec(
            ATLoc(@"长按预览延迟", @"Hold Preview Delay"),
            self, NULL, @selector(getPreviewDelayText:),
            kATTitleValueCell, @"AT_SPEC_PREVIEW_VAL");
        if (prevValSpec) [arr addObject:prevValSpec];

        id prevSlider = ATMakeSpec(
            @"", self, @selector(setPreviewDelayValue:specifier:), @selector(getPreviewDelayValue:),
            kATSliderCell, @"AT_SPEC_PREVIEW_SLIDER");
        if (prevSlider) {
            ATSpecSetProperty(prevSlider, @(ATMIN_PREVIEW_DELAY_MS), @"min");
            ATSpecSetProperty(prevSlider, @(ATMAX_PREVIEW_DELAY_MS), @"max");
            ATSpecSetProperty(prevSlider, @(ATDEF_PREVIEW_DELAY_MS), @"default");
            ATSpecSetProperty(prevSlider, @NO, @"showValue");
            ATSpecSetProperty(prevSlider, @YES, @"isContinuous");
            [arr addObject:prevSlider];
        }

        id customLPSwitch = ATMakeSpec(
            ATLoc(@"自定义原生长按时长", @"Custom Hold Duration"),
            self, @selector(setCustomLPEnabled:specifier:), @selector(getCustomLPEnabled:),
            kATSwitchCell, @"AT_SPEC_CUSTOM_LP_SW");
        if (customLPSwitch) {
            ATSpecSetProperty(customLPSwitch, @NO, @"default");
            [arr addObject:customLPSwitch];
        }

        if (_showingCustomLPSlider) {
            [arr addObjectsFromArray:[self buildCustomLPSliderSpecifiers]];
        }

        id suppressSpec = ATMakeSpec(
            ATLoc(@"尊重口袋防误触", @"Respect Pocket Suppression"),
            self, @selector(setRespectSuppress:specifier:), @selector(getRespectSuppress:),
            kATSwitchCell, @"AT_SPEC_SUPPRESS");
        if (suppressSpec) {
            ATSpecSetProperty(suppressSpec, @YES, @"default");
            [arr addObject:suppressSpec];
        }

        id screenOffSpec = ATMakeSpec(
            ATLoc(@"熄屏时允许双击/三击", @"Allow When Screen Off"),
            self, @selector(setAllowScreenOff:specifier:), @selector(getAllowScreenOff:),
            kATSwitchCell, @"AT_SPEC_SCREEN_OFF");
        if (screenOffSpec) {
            ATSpecSetProperty(screenOffSpec, @YES, @"default");
            [arr addObject:screenOffSpec];
        }

        id lockedSpec = ATMakeSpec(
            ATLoc(@"锁屏时允许双击/三击", @"Allow When Locked"),
            self, @selector(setAllowLocked:specifier:), @selector(getAllowLocked:),
            kATSwitchCell, @"AT_SPEC_LOCKED");
        if (lockedSpec) {
            ATSpecSetProperty(lockedSpec, @YES, @"default");
            [arr addObject:lockedSpec];
        }

        id coachSpec = ATMakeSpec(
            ATLoc(@"抑制「按住以开启」提示", @"Suppress \"Hold\" Coaching"),
            self, @selector(setSuppressCoaching:specifier:), @selector(getSuppressCoaching:),
            kATSwitchCell, @"AT_SPEC_COACHING");
        if (coachSpec) {
            ATSpecSetProperty(coachSpec, @YES, @"default");
            [arr addObject:coachSpec];
        }

        id hapticSpec = ATMakeSpec(
            ATLoc(@"触发前轻触反馈", @"Pre-Trigger Tap Haptic"),
            self, @selector(setTapHaptic:specifier:), @selector(getTapHaptic:),
            kATSwitchCell, @"AT_SPEC_HAPTIC");
        if (hapticSpec) {
            ATSpecSetProperty(hapticSpec, @NO, @"default");
            [arr addObject:hapticSpec];
        }

        // 4. 更多与重置
        id moreGrp = ATMakeGroupSpec(
            @"AT_GRP_MORE",
            ATLoc(@"更多", @"More"),
            ATLoc(@"调试日志通过 os_log 输出，默认关闭；可在控制台筛选 subsystem:com.starmoor.actionbuttonplus 查看。",
                  @"Debug logs use os_log and are off by default; filter subsystem:com.starmoor.actionbuttonplus in Console."));
        if (moreGrp) [arr addObject:moreGrp];

        id clearBtn = ATMakeSpec(
            ATLoc(@"清除双击与三击动作", @"Clear Double & Triple Actions"),
            self, NULL, NULL, kATButtonCell, @"AT_SPEC_CLEAR_ACTIONS");
        if (clearBtn) {
            if ([clearBtn respondsToSelector:@selector(setButtonAction:)]) {
                ((void (*)(id, SEL, SEL))objc_msgSend)(clearBtn, @selector(setButtonAction:), @selector(confirmClearMultiTapActions:));
            } else {
                ATSpecSetProperty(clearBtn, NSStringFromSelector(@selector(confirmClearMultiTapActions:)), @"action");
            }
            [arr addObject:clearBtn];
        }

        id langSpec = ATMakeSpec(
            ATLoc(@"语言", @"Language"),
            self, NULL, @selector(getLanguageValue:),
            kATTitleValueCell, @"AT_SPEC_LANG");
        if (langSpec) [arr addObject:langSpec];

        id debugSpec = ATMakeSpec(
            ATLoc(@"调试日志", @"Debug Log"),
            self, @selector(setDebugLog:specifier:), @selector(getDebugLog:),
            kATSwitchCell, @"AT_SPEC_DEBUG");
        if (debugSpec) {
            ATSpecSetProperty(debugSpec, @NO, @"default");
            [arr addObject:debugSpec];
        }

        id aboutSpec = ATMakeSpec(
            ATLoc(@"关于", @"About"),
            self, NULL, @selector(getAboutValue:),
            kATTitleValueCell, @"AT_SPEC_ABOUT");
        if (aboutSpec) [arr addObject:aboutSpec];

        _specifiers = [arr copy];
    }
    return _specifiers;
}

#pragma mark - Getters / Setters

- (id)getEnabled:(id)sp
{
    return @(ATReadPrefBool(CFSTR(ATKEY_ENABLED), ATDEF_ENABLED));
}

- (void)setEnabled:(id)val specifier:(id)sp
{
    ATWritePrefAndNotify(CFSTR(ATKEY_ENABLED), (__bridge CFPropertyListRef)@([val boolValue]));
    [self reloadSpecifierID:@"AT_SPEC_STATUS" animated:NO];
}

- (id)getStatusText:(id)sp
{
    uint64_t st = [self readRuntimeState];
    if (!(st & ATSTATE_SB_ALIVE)) {
        return ATLoc(@"未检测到 SpringBoard 注入", @"SpringBoard Not Hooked");
    }
    if (!(st & ATSTATE_BUTTON_HOOKED)) {
        return ATLoc(@"未检测到物理操作按钮", @"No Action Button Detected");
    }
    if (!ATReadPrefBool(CFSTR(ATKEY_ENABLED), ATDEF_ENABLED)) {
        return ATLoc(@"已停用", @"Disabled");
    }
    BOOL hasD = (st & ATSTATE_DOUBLE_CONFIGURED) != 0;
    BOOL hasT = (st & ATSTATE_TRIPLE_CONFIGURED) != 0;
    if (hasD && hasT) return ATLoc(@"已就绪（双击 + 三击）", @"Active (Double + Triple)");
    if (hasD)         return ATLoc(@"已就绪（仅双击）", @"Active (Double Only)");
    if (hasT)         return ATLoc(@"已就绪（仅三击）", @"Active (Triple Only)");
    return ATLoc(@"已就绪（待配置动作）", @"Ready (No Multi-Tap Set)");
}

- (id)getLongActionSummary:(id)sp
{
    NSDictionary *sbDict = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.apple.springboard.plist"];
    NSData *arch = [sbDict[AT_SB_KEY_ARCHIVE] isKindOfClass:[NSData class]] ? sbDict[AT_SB_KEY_ARCHIVE] : nil;
    NSString *sec = [sbDict[AT_SB_KEY_SECTION] isKindOfClass:[NSString class]] ? sbDict[AT_SB_KEY_SECTION] : nil;
    if (!sbDict) {
        CFPreferencesAppSynchronize((__bridge CFStringRef)AT_SB_DOMAIN);
        CFPropertyListRef archRef = CFPreferencesCopyAppValue((__bridge CFStringRef)AT_SB_KEY_ARCHIVE,
                                                              (__bridge CFStringRef)AT_SB_DOMAIN);
        CFPropertyListRef secRef = CFPreferencesCopyAppValue((__bridge CFStringRef)AT_SB_KEY_SECTION,
                                                             (__bridge CFStringRef)AT_SB_DOMAIN);
        arch = archRef ? CFBridgingRelease(archRef) : nil;
        sec = secRef ? CFBridgingRelease(secRef) : nil;
        if (![arch isKindOfClass:[NSData class]]) arch = nil;
        if (![sec isKindOfClass:[NSString class]]) sec = nil;
    }

    if ((!arch || arch.length == 0) && sec.length == 0) {
        return ATLoc(@"系统默认（静音模式）", @"Default (Silent Mode)");
    }
    return ATDescribeStaccatoAction(arch, sec, nil, ATIsChineseUI());
}

- (id)getDoubleActionSummary:(id)sp
{
    NSDictionary *p = ATCopyLivePrefsDict();
    NSData *arch = [p[@ATKEY_DOUBLE_ARCHIVE] isKindOfClass:[NSData class]] ? p[@ATKEY_DOUBLE_ARCHIVE] : nil;
    NSString *sec = [p[@ATKEY_DOUBLE_SECTION] isKindOfClass:[NSString class]] ? p[@ATKEY_DOUBLE_SECTION] : nil;
    NSString *name = [p[@ATKEY_DOUBLE_NAME] isKindOfClass:[NSString class]] ? p[@ATKEY_DOUBLE_NAME] : nil;
    return ATDescribeStaccatoAction(arch, sec, name, ATIsChineseUI());
}

- (id)getTripleActionSummary:(id)sp
{
    NSDictionary *p = ATCopyLivePrefsDict();
    NSData *arch = [p[@ATKEY_TRIPLE_ARCHIVE] isKindOfClass:[NSData class]] ? p[@ATKEY_TRIPLE_ARCHIVE] : nil;
    NSString *sec = [p[@ATKEY_TRIPLE_SECTION] isKindOfClass:[NSString class]] ? p[@ATKEY_TRIPLE_SECTION] : nil;
    NSString *name = [p[@ATKEY_TRIPLE_NAME] isKindOfClass:[NSString class]] ? p[@ATKEY_TRIPLE_NAME] : nil;
    return ATDescribeStaccatoAction(arch, sec, name, ATIsChineseUI());
}

- (id)getMultiTapText:(id)sp
{
    int v = ATReadPrefInt(CFSTR(ATKEY_MULTI_TAP_MS), ATDEF_MULTI_TAP_MS, ATMIN_MULTI_TAP_MS, ATMAX_MULTI_TAP_MS);
    return [NSString stringWithFormat:@"%d ms", v];
}

- (id)getMultiTapValue:(id)sp
{
    return @(ATReadPrefInt(CFSTR(ATKEY_MULTI_TAP_MS), ATDEF_MULTI_TAP_MS, ATMIN_MULTI_TAP_MS, ATMAX_MULTI_TAP_MS));
}

- (void)setMultiTapValue:(id)val specifier:(id)sp
{
    int v = ATRoundStepInt([val doubleValue], ATMIN_MULTI_TAP_MS, ATMAX_MULTI_TAP_MS, ATSTEP_MULTI_TAP_MS);
    ATWritePrefAndNotify(CFSTR(ATKEY_MULTI_TAP_MS), (__bridge CFPropertyListRef)@(v));
    [self reloadSpecifierID:@"AT_SPEC_MULTITAP_VAL" animated:NO];
}

- (id)getPreviewDelayText:(id)sp
{
    int v = ATReadPrefInt(CFSTR(ATKEY_PREVIEW_DELAY_MS), ATDEF_PREVIEW_DELAY_MS, ATMIN_PREVIEW_DELAY_MS, ATMAX_PREVIEW_DELAY_MS);
    return [NSString stringWithFormat:@"%d ms", v];
}

- (id)getPreviewDelayValue:(id)sp
{
    return @(ATReadPrefInt(CFSTR(ATKEY_PREVIEW_DELAY_MS), ATDEF_PREVIEW_DELAY_MS, ATMIN_PREVIEW_DELAY_MS, ATMAX_PREVIEW_DELAY_MS));
}

- (void)setPreviewDelayValue:(id)val specifier:(id)sp
{
    int v = ATRoundStepInt([val doubleValue], ATMIN_PREVIEW_DELAY_MS, ATMAX_PREVIEW_DELAY_MS, ATSTEP_PREVIEW_DELAY_MS);
    ATWritePrefAndNotify(CFSTR(ATKEY_PREVIEW_DELAY_MS), (__bridge CFPropertyListRef)@(v));
    [self reloadSpecifierID:@"AT_SPEC_PREVIEW_VAL" animated:NO];
}

- (id)getCustomLPEnabled:(id)sp
{
    return @(ATReadPrefBool(CFSTR(ATKEY_CUSTOM_LP_ENABLED), ATDEF_CUSTOM_LP_ENABLED));
}

- (void)setCustomLPEnabled:(id)val specifier:(id)sp
{
    BOOL on = [val boolValue];
    ATWritePrefAndNotify(CFSTR(ATKEY_CUSTOM_LP_ENABLED), (__bridge CFPropertyListRef)@(on));
    if (on != _showingCustomLPSlider) {
        _showingCustomLPSlider = on;
        if (on) {
            [self insertContiguousSpecifiers:[self buildCustomLPSliderSpecifiers]
                            afterSpecifierID:@"AT_SPEC_CUSTOM_LP_SW"
                                    animated:YES];
        } else {
            [self removeSpecifierID:@"AT_SPEC_CUSTOM_LP_SLIDER" animated:YES];
            [self removeSpecifierID:@"AT_SPEC_CUSTOM_LP_VAL" animated:YES];
        }
    }
}

- (id)getCustomLPText:(id)sp
{
    int v = ATReadPrefInt(CFSTR(ATKEY_CUSTOM_LP_MS), ATDEF_CUSTOM_LP_MS, ATMIN_CUSTOM_LP_MS, ATMAX_CUSTOM_LP_MS);
    return [NSString stringWithFormat:@"%d ms", v];
}

- (id)getCustomLPValue:(id)sp
{
    return @(ATReadPrefInt(CFSTR(ATKEY_CUSTOM_LP_MS), ATDEF_CUSTOM_LP_MS, ATMIN_CUSTOM_LP_MS, ATMAX_CUSTOM_LP_MS));
}

- (void)setCustomLPValue:(id)val specifier:(id)sp
{
    int v = ATRoundStepInt([val doubleValue], ATMIN_CUSTOM_LP_MS, ATMAX_CUSTOM_LP_MS, ATSTEP_CUSTOM_LP_MS);
    ATWritePrefAndNotify(CFSTR(ATKEY_CUSTOM_LP_MS), (__bridge CFPropertyListRef)@(v));
    [self reloadSpecifierID:@"AT_SPEC_CUSTOM_LP_VAL" animated:NO];
}

- (id)getRespectSuppress:(id)sp
{
    return @(ATReadPrefBool(CFSTR(ATKEY_RESPECT_SUPPRESS), ATDEF_RESPECT_SUPPRESS));
}

- (void)setRespectSuppress:(id)val specifier:(id)sp
{
    ATWritePrefAndNotify(CFSTR(ATKEY_RESPECT_SUPPRESS), (__bridge CFPropertyListRef)@([val boolValue]));
}

- (id)getAllowScreenOff:(id)sp
{
    return @(ATReadPrefBool(CFSTR(ATKEY_ALLOW_SCREEN_OFF), ATDEF_ALLOW_SCREEN_OFF));
}

- (void)setAllowScreenOff:(id)val specifier:(id)sp
{
    ATWritePrefAndNotify(CFSTR(ATKEY_ALLOW_SCREEN_OFF), (__bridge CFPropertyListRef)@([val boolValue]));
}

- (id)getAllowLocked:(id)sp
{
    return @(ATReadPrefBool(CFSTR(ATKEY_ALLOW_LOCKED), ATDEF_ALLOW_LOCKED));
}

- (void)setAllowLocked:(id)val specifier:(id)sp
{
    ATWritePrefAndNotify(CFSTR(ATKEY_ALLOW_LOCKED), (__bridge CFPropertyListRef)@([val boolValue]));
}

- (id)getSuppressCoaching:(id)sp
{
    return @(ATReadPrefBool(CFSTR(ATKEY_SUPPRESS_COACHING), ATDEF_SUPPRESS_COACHING));
}

- (void)setSuppressCoaching:(id)val specifier:(id)sp
{
    ATWritePrefAndNotify(CFSTR(ATKEY_SUPPRESS_COACHING), (__bridge CFPropertyListRef)@([val boolValue]));
}

- (id)getTapHaptic:(id)sp
{
    return @(ATReadPrefBool(CFSTR(ATKEY_TAP_HAPTIC), ATDEF_TAP_HAPTIC));
}

- (void)setTapHaptic:(id)val specifier:(id)sp
{
    ATWritePrefAndNotify(CFSTR(ATKEY_TAP_HAPTIC), (__bridge CFPropertyListRef)@([val boolValue]));
}

- (id)getDebugLog:(id)sp
{
    return @(ATReadPrefBool(CFSTR(ATKEY_DEBUG_LOG), ATDEF_DEBUG_LOG));
}

- (void)setDebugLog:(id)val specifier:(id)sp
{
    ATWritePrefAndNotify(CFSTR(ATKEY_DEBUG_LOG), (__bridge CFPropertyListRef)@([val boolValue]));
}

- (id)getLanguageValue:(id)sp
{
    return ATCurrentLangDisplayName();
}

- (id)getAboutValue:(id)sp
{
    return @AT_VERSION;
}

#pragma mark - 原生「动作按钮」页面跳转

- (void)openNativeActionButton:(id)sp
{
    [self openActionButtonForSlot:ATSlotLong];
}

- (void)openActionButtonForSlot:(ATTriggerSlot)slot
{
    [[NSNotificationCenter defaultCenter] postNotificationName:AT_LOCAL_OPEN_SLOT_NOTE
                                                        object:nil
                                                      userInfo:@{ @"slot": @(slot) }];

    UINavigationController *nav = self.navigationController;
    Class abCls = objc_getClass("ActionButtonSettings");
    if (!abCls) {
        NSBundle *b = [NSBundle bundleWithPath:@"/System/Library/PreferenceBundles/ActionButtonSettings.bundle"];
        [b load];
        abCls = [b principalClass] ?: objc_getClass("ActionButtonSettings");
    }

    if (abCls && nav) {
        for (UIViewController *existing in nav.viewControllers) {
            if ([existing isKindOfClass:abCls]) {
                [nav popToViewController:existing animated:YES];
                return;
            }
        }
        UIViewController *vc = [[abCls alloc] init];
        if (vc) {
            id rootCtrl = [self respondsToSelector:@selector(rootController)] ? [self rootController] : nav;
            if ([vc respondsToSelector:@selector(setRootController:)] && rootCtrl) {
                ((void (*)(id, SEL, id))objc_msgSend)(vc, @selector(setRootController:), rootCtrl);
            }
            if ([vc respondsToSelector:@selector(setParentController:)]) {
                ((void (*)(id, SEL, id))objc_msgSend)(vc, @selector(setParentController:), self);
            }
            [nav pushViewController:vc animated:YES];
            return;
        }
    }

    Class wsCls = objc_getClass("LSApplicationWorkspace");
    if (wsCls && [wsCls respondsToSelector:@selector(defaultWorkspace)]) {
        id ws = ((id (*)(Class, SEL))objc_msgSend)(wsCls, @selector(defaultWorkspace));
        NSURL *url = [NSURL URLWithString:@"prefs:root=ACTION_BUTTON"];
        if (ws && url && [ws respondsToSelector:@selector(openSensitiveURL:withOptions:)]) {
            ((BOOL (*)(id, SEL, id, id))objc_msgSend)(ws, @selector(openSensitiveURL:withOptions:), url, nil);
        }
    }
}

- (void)confirmClearMultiTapActions:(id)sp
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:ATLoc(@"清除双击与三击动作？", @"Clear Double & Triple Actions?")
                                                                   message:ATLoc(@"这会清除已设置的双击与三击动作，原生长按配置不受影响。",
                                                                                 @"This clears your Double and Triple Press actions. Your native Long Press action will remain untouched.")
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:ATLoc(@"取消", @"Cancel")
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:ATLoc(@"清除", @"Clear")
                                              style:UIAlertActionStyleDestructive
                                            handler:^(__unused UIAlertAction *act) {
        ATSetPrefValue(@ATKEY_DOUBLE_ARCHIVE, nil);
        ATSetPrefValue(@ATKEY_DOUBLE_SECTION, nil);
        ATSetPrefValue(@ATKEY_DOUBLE_NAME, nil);
        ATSetPrefValue(@ATKEY_TRIPLE_ARCHIVE, nil);
        ATSetPrefValue(@ATKEY_TRIPLE_SECTION, nil);
        ATSetPrefValue(@ATKEY_TRIPLE_NAME, nil);
        ATNotifyPrefsChanged();
        [self reloadSpecifierID:@"AT_SPEC_SLOT_DOUBLE" animated:NO];
        [self reloadSpecifierID:@"AT_SPEC_SLOT_TRIPLE" animated:NO];
        [self reloadSpecifierID:@"AT_SPEC_STATUS" animated:NO];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - TableView 交互

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    IMP superImp = ATSuperIMPFor([self class], _cmd);
    UITableViewCell *cell = superImp
        ? ((UITableViewCell *(*)(id, SEL, id, id))superImp)(self, _cmd, tableView, indexPath)
        : nil;
    id sp = ATSpecAtIndexPath(self, indexPath);
    NSString *ident = ATSpecIdent(sp);
    if (cell && ([ident isEqualToString:@"AT_SPEC_SLOT_LONG"] ||
                 [ident isEqualToString:@"AT_SPEC_SLOT_DOUBLE"] ||
                 [ident isEqualToString:@"AT_SPEC_SLOT_TRIPLE"] ||
                 [ident isEqualToString:@"AT_SPEC_LANG"] ||
                 [ident isEqualToString:@"AT_SPEC_ABOUT"])) {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    id sp = ATSpecAtIndexPath(self, indexPath);
    NSString *ident = ATSpecIdent(sp);
    if ([ident isEqualToString:@"AT_SPEC_SLOT_LONG"]) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        [self openActionButtonForSlot:ATSlotLong];
        return;
    }
    if ([ident isEqualToString:@"AT_SPEC_SLOT_DOUBLE"]) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        [self openActionButtonForSlot:ATSlotDouble];
        return;
    }
    if ([ident isEqualToString:@"AT_SPEC_SLOT_TRIPLE"]) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        [self openActionButtonForSlot:ATSlotTriple];
        return;
    }
    if ([ident isEqualToString:@"AT_SPEC_LANG"]) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
        __weak typeof(self) weakSelf = self;
        ATPresentLanguagePicker(self, cell, ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            s->_renderedLangCode = ATResolvedLangCode();
            [s updateLocalizedTitle];
            [s reloadSpecifiers];
        });
        return;
    }
    if ([ident isEqualToString:@"AT_SPEC_ABOUT"]) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        ATPresentAboutAlert(self);
        return;
    }
    IMP superImp = ATSuperIMPFor([self class], _cmd);
    if (superImp) {
        ((void (*)(id, SEL, id, id))superImp)(self, _cmd, tableView, indexPath);
    }
}

@end
