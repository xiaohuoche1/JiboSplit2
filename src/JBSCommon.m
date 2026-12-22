#include <notify.h>
#include <unistd.h>
#include <sys/stat.h>
#include <stdlib.h>
#include <math.h>
#import <Foundation/Foundation.h>
#import "JBSCommon.h"

void JBSLogInit(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [[NSFileManager defaultManager] createDirectoryAtPath:@(JBS_STATE_DIR)
                                  withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *path = @(JBS_LOG_PATH);
        if (![[NSFileManager defaultManager] fileExistsAtPath:path])
            [[NSFileManager defaultManager] createFileAtPath:path contents:[NSData data] attributes:nil];
        /* 日志封顶 512KB，防无限增长 */
        NSDictionary *at = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
        if ([at[NSFileSize] unsignedLongLongValue] > 512 * 1024) {
            [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
            [[NSFileManager defaultManager] createFileAtPath:path contents:[NSData data] attributes:nil];
        }
    });
}

void JBSLog(NSString *fmt, ...) {
    JBSLogInit();
    va_list ap; va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    static NSDateFormatter *df = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ df = [NSDateFormatter new]; df.dateFormat = @"HH:mm:ss.SSS"; });
    NSString *line = [NSString stringWithFormat:@"[%@][%d] %@\n",
                      [df stringFromDate:[NSDate date]], getpid(), msg];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:@(JBS_LOG_PATH)];
    if (!fh) return;
    @try { [fh seekToEndOfFile]; [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]]; [fh closeFile]; }
    @catch (NSException *e) { }
}

BOOL JBSIsSpringBoard(void) {
    static NSString *bid = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ bid = [[NSBundle mainBundle] bundleIdentifier]; });
    return [bid isEqualToString:@"com.apple.springboard"];
}

/* FNV-1a，用来把 bundle id 压成 32 位塞进 state int */
uint32_t JBSBundleHash(NSString *bundleID) {
    if (bundleID.length == 0) return 0;
    const uint8_t *p = (const uint8_t *)bundleID.UTF8String;
    uint32_t h = 2166136261u;
    while (*p) { h ^= (uint32_t)(*p++); h *= 16777619u; }
    return h ? h : 1;
}

void JBSSessionPublish(NSString *bundleID, JBSMode mode, JBSRect frame) {
    uint32_t h = JBSBundleHash(bundleID);
    int stHash = 0, stFrame = 0, stSize = 0, stMode = 0;

    notify_set_state(notify_register_check(JBS_N_HASH, &stHash), (uint64_t)h);

    /* 坐标定点 1/1000，避免浮点进 state */
    int64_t fx = (int64_t)llround(frame.x * 1000.0);
    int64_t fy = (int64_t)llround(frame.y * 1000.0);
    int64_t fw = (int64_t)llround(frame.w * 1000.0);
    int64_t fh = (int64_t)llround(frame.h * 1000.0);
    uint64_t xy = ((uint64_t)(uint32_t)(int32_t)fx << 32) | (uint64_t)(uint32_t)(int32_t)fy;
    uint64_t wh = ((uint64_t)(uint32_t)(int32_t)fw << 32) | (uint64_t)(uint32_t)(int32_t)fh;

    notify_set_state(notify_register_check(JBS_N_FRAME, &stFrame), xy);
    notify_set_state(notify_register_check(JBS_N_SIZE, &stSize), wh);
    notify_set_state(notify_register_check(JBS_N_MODE, &stMode), (uint64_t)mode);
    notify_post(JBS_N_POST);
    JBSLOG(@"publish session bid=%@ hash=%u mode=%d frame=%.0f,%.0f,%.0f,%.0f",
           bundleID, h, (int)mode, frame.x, frame.y, frame.w, frame.h);
}

void JBSSessionClear(void) {
    int st = 0;
    notify_set_state(notify_register_check(JBS_N_HASH, &st), 0);
    notify_set_state(notify_register_check(JBS_N_MODE, &st), 0);
    notify_post(JBS_N_STOP);
    JBSLOG(@"clear session");
}

BOOL JBSSessionLookup(NSString *bundleID, JBSMode *mode, JBSRect *frame) {
    int stHash = 0, stFrame = 0, stSize = 0, stMode = 0;
    uint64_t h = 0, xy = 0, wh = 0, m = 0;
    notify_get_state(notify_register_check(JBS_N_HASH, &stHash), &h);
    if (h == 0 || h != (uint64_t)JBSBundleHash(bundleID)) return NO;
    notify_get_state(notify_register_check(JBS_N_FRAME, &stFrame), &xy);
    notify_get_state(notify_register_check(JBS_N_SIZE, &stSize), &wh);
    notify_get_state(notify_register_check(JBS_N_MODE, &stMode), &m);

    if (mode) *mode = (JBSMode)m;
    if (frame) {
        int32_t x = (int32_t)(xy >> 32), y = (int32_t)(xy & 0xFFFFFFFF);
        int32_t w = (int32_t)(wh >> 32), hh = (int32_t)(wh & 0xFFFFFFFF);
        frame->x = x / 1000.0; frame->y = y / 1000.0;
        frame->w = w / 1000.0; frame->h = hh / 1000.0;
    }
    return YES;
}