// ActionButtonPlus 轻量 os_log + 按需文件日志封装：仅在用户开启 debugLog 时输出。

#pragma once

#import <Foundation/Foundation.h>
#include <os/log.h>
#include <stdarg.h>
#include <stdio.h>
#include <sys/stat.h>

#ifndef AT_JBROOT
#if defined(THEOS_PACKAGE_SCHEME_ROOTHIDE)
#include <roothide.h>
#define AT_JBROOT(path) jbroot(path)
#else
#import <rootless.h>
#define AT_JBROOT(path) ROOT_PATH_NS(path)
#endif
#endif

static BOOL gATDebugLog = NO;

static inline os_log_t ATLogHandle(void)
{
    static os_log_t sLog = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sLog = os_log_create("com.starmoor.actionbuttonplus", "ActionButtonPlus");
    });
    return sLog;
}

static inline void ATLogWrite(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
static inline void ATLogWrite(NSString *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    if (!msg) return;

    os_log(ATLogHandle(), "[ActionButtonPlus] %{public}@", msg);

    static dispatch_queue_t sLogQueue = nil;
    static NSString *sLogPath = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sLogQueue = dispatch_queue_create("com.starmoor.actionbuttonplus.log", DISPATCH_QUEUE_SERIAL);
        sLogPath = AT_JBROOT(@"/var/mobile/Library/Caches/actionbuttonplus_sb.log");
    });

    NSDate *now = [NSDate date];
    dispatch_async(sLogQueue, ^{
        static NSDateFormatter *sFmt = nil;
        if (!sFmt) {
            sFmt = [[NSDateFormatter alloc] init];
            sFmt.dateFormat = @"HH:mm:ss.SSS";
        }
        NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [sFmt stringFromDate:now], msg];
        const char *cpath = sLogPath.UTF8String;
        if (!cpath) return;
        struct stat st;
        const char *mode = (stat(cpath, &st) == 0 && st.st_size > 32768) ? "w" : "a";
        FILE *fp = fopen(cpath, mode);
        if (fp) {
            fputs(line.UTF8String, fp);
            fclose(fp);
        }
    });
}

#define ATLog(fmt, ...)                                                    \
    do {                                                                   \
        if (__builtin_expect(gATDebugLog, 0)) {                            \
            ATLogWrite(@fmt, ##__VA_ARGS__);                               \
        }                                                                  \
    } while (0)
