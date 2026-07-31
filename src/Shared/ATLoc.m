// ActionButtonPlus UI 本地化与通用弹窗实现（仅 Preferences 侧编译）。

#import "ATLoc.h"
#import "ATCommon.h"

// 0=en, 1=zh, 2=ru, -1=未初始化
static int sATResolvedLang = -1;

NSString *ATReadLangPref(void)
{
    CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR(ATKEY_LANG), CFSTR(AT_PREFS_DOMAIN));
    if (!v) return @"system";
    id obj = CFBridgingRelease(v);
    if ([obj isKindOfClass:[NSString class]]) {
        NSString *s = (NSString *)obj;
        if ([s isEqualToString:@"zh"] || [s isEqualToString:@"en"] || [s isEqualToString:@"ru"]) {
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
    } else if ([pref isEqualToString:@"ru"]) {
        sATResolvedLang = 2;
    } else if ([pref isEqualToString:@"en"]) {
        sATResolvedLang = 0;
    } else {
        NSString *sys = [NSLocale preferredLanguages].firstObject;
        if ([sys hasPrefix:@"zh"]) {
            sATResolvedLang = 1;
        } else if ([sys hasPrefix:@"ru"]) {
            sATResolvedLang = 2;
        } else {
            sATResolvedLang = 0;
        }
    }
    return sATResolvedLang;
}

BOOL ATIsChineseUI(void)
{
    return ATResolvedLangCode() == 1;
}

BOOL ATIsRussianUI(void)
{
    return ATResolvedLangCode() == 2;
}

void ATWriteLangPref(NSString *code)
{
    NSString *val = ([code isEqualToString:@"zh"] || [code isEqualToString:@"en"] || [code isEqualToString:@"ru"])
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

NSString *ATLoc3(NSString *zh, NSString *en, NSString *ru)
{
    int code = ATResolvedLangCode();
    if (code == 1) return zh;
    if (code == 2) return ru;
    return en;
}

NSString *ATCurrentLangDisplayName(void)
{
    NSString *pref = ATReadLangPref();
    if ([pref isEqualToString:@"zh"]) return @"简体中文";
    if ([pref isEqualToString:@"en"]) return @"English";
    if ([pref isEqualToString:@"ru"]) return @"Русский";
    return ATLoc3(@"跟随系统", @"Follow System", @"Как в системе");
}

void ATPresentLanguagePicker(UIViewController *vc, UIView *sourceView, void (^onChanged)(void))
{
    if (!vc) return;
    NSString *cur = ATReadLangPref();
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:ATLoc3(@"语言", @"Language", @"Язык")
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    struct {
        NSString *code;
        NSString *label;
    } items[4] = {
        { @"system", ATLoc3(@"跟随系统", @"Follow System", @"Как в системе") },
        { @"zh",     @"简体中文" },
        { @"en",     @"English" },
        { @"ru",     @"Русский" },
    };
    for (int i = 0; i < 4; i++) {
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
    [sheet addAction:[UIAlertAction actionWithTitle:ATLoc3(@"取消", @"Cancel", @"Отмена")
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
    NSString *title = ATLoc3(@"动作多击", @"ActionButtonPlus", @"ActionButtonPlus");
    NSString *msg = [NSString stringWithFormat:
        ATLoc3(@"版本：%@\n作者：starmoor\n协议：MIT\nGitHub：%@",
               @"Version: %@\nAuthor: starmoor\nLicense: MIT\nGitHub: %@",
               @"Версия: %@\nАвтор: starmoor\nЛицензия: MIT\nGitHub: %@"),
        @AT_VERSION, @AT_GITHUB_URL];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:ATLoc3(@"打开 GitHub", @"Open GitHub", @"Открыть GitHub")
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *act) {
        NSURL *url = [NSURL URLWithString:@AT_GITHUB_URL];
        if (url) [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:ATLoc3(@"好", @"OK", @"ОК")
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [vc presentViewController:alert animated:YES completion:nil];
}
