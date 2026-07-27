// ActionButtonPlus UI 本地化与通用弹窗实现（仅 Preferences 侧编译）。

#import "ATLoc.h"
#import "ATCommon.h"

// 0=en, 1=zh, -1=未初始化
static int sATResolvedLang = -1;

NSString *ATReadLangPref(void)
{
    CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR(ATKEY_LANG), CFSTR(AT_PREFS_DOMAIN));
    if (!v) return @"system";
    id obj = CFBridgingRelease(v);
    if ([obj isKindOfClass:[NSString class]]) {
        NSString *s = (NSString *)obj;
        if ([s isEqualToString:@"zh"] || [s isEqualToString:@"en"]) {
            return s;
        }
    }
    return @"system";
}

void ATInvalidateLangCache(void)
{
    sATResolvedLang = -1;
}

int ATResolvedLangCode(void)
{
    if (sATResolvedLang >= 0) return sATResolvedLang;

    NSString *pref = ATReadLangPref();
    if ([pref isEqualToString:@"zh"]) {
        sATResolvedLang = 1;
    } else if ([pref isEqualToString:@"en"]) {
        sATResolvedLang = 0;
    } else {
        NSString *sys = [NSLocale preferredLanguages].firstObject;
        sATResolvedLang = [sys hasPrefix:@"zh"] ? 1 : 0;
    }
    return sATResolvedLang;
}

BOOL ATIsChineseUI(void)
{
    return ATResolvedLangCode() == 1;
}

void ATWriteLangPref(NSString *code)
{
    NSString *val = ([code isEqualToString:@"zh"] || [code isEqualToString:@"en"])
        ? code : @"system";
    CFPreferencesSetValue(CFSTR(ATKEY_LANG), (__bridge CFPropertyListRef)val,
                          CFSTR(AT_PREFS_DOMAIN),
                          kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesAppSynchronize(CFSTR(AT_PREFS_DOMAIN));
    ATInvalidateLangCache();
    CFNotificationCenterPostNotification(CFNotificationCenterGetLocalCenter(),
                                         CFSTR(AT_NOTE_LANG_CHANGED),
                                         NULL, NULL, TRUE);
}

NSString *ATLoc(NSString *zh, NSString *en)
{
    return ATIsChineseUI() ? zh : en;
}

NSString *ATCurrentLangDisplayName(void)
{
    NSString *pref = ATReadLangPref();
    if ([pref isEqualToString:@"zh"]) return @"简体中文";
    if ([pref isEqualToString:@"en"]) return @"English";
    return ATLoc(@"跟随系统", @"Follow System");
}

void ATPresentLanguagePicker(UIViewController *vc, UIView *sourceView, void (^onChanged)(void))
{
    if (!vc) return;
    NSString *cur = ATReadLangPref();
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:ATLoc(@"语言", @"Language")
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    struct {
        NSString *code;
        NSString *label;
    } items[3] = {
        { @"system", ATLoc(@"跟随系统", @"Follow System") },
        { @"zh",     @"简体中文" },
        { @"en",     @"English" },
    };
    for (int i = 0; i < 3; i++) {
        NSString *code = items[i].code;
        NSString *title = [cur isEqualToString:code]
            ? [NSString stringWithFormat:@"✓ %@", items[i].label]
            : items[i].label;
        [sheet addAction:[UIAlertAction actionWithTitle:title
                                                  style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *act) {
            if (![cur isEqualToString:code]) {
                ATWriteLangPref(code);
                if (onChanged) onChanged();
            }
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:ATLoc(@"取消", @"Cancel")
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    UIPopoverPresentationController *pop = sheet.popoverPresentationController;
    if (pop) {
        pop.sourceView = sourceView ?: vc.view;
        pop.sourceRect = sourceView ? sourceView.bounds : CGRectMake(vc.view.bounds.size.width / 2.0, 1.0, 1.0, 1.0);
    }
    [vc presentViewController:sheet animated:YES completion:nil];
}

void ATPresentAboutAlert(UIViewController *vc)
{
    if (!vc) return;
    NSString *title = [NSString stringWithFormat:@"%@  %s",
                       ATLoc(@"动作多击", @"ActionButtonPlus"), AT_VERSION];
    NSString *msg = ATLoc(
        @"为 iPhone 动作按钮扩展双击与三击触发，保留原生长按，并复用系统原生动作库与灵动岛动画。\n\n作者：Starmoor",
        @"Adds Double Press and Triple Press triggers to the iPhone Action Button while preserving native Long Press, Dynamic Island animations, and Apple's native action catalog.\n\nAuthor: Starmoor");
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:ATLoc(@"打开 GitHub", @"Open GitHub")
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *act) {
        NSURL *url = [NSURL URLWithString:@AT_GITHUB_URL];
        if (url) [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:ATLoc(@"好", @"OK")
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [vc presentViewController:alert animated:YES completion:nil];
}
