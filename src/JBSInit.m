#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <unistd.h>

#import "JBSCommon.h"
#import "JBSHandle.h"
#import "JBSSession.h"
#import "JBSPanel.h"
#import "App/JBSAppSide.h"

static void JBSBootSpringBoard(void) {
    JBSLOG(@"=== SpringBoard 侧启动 ===");
    [[JBSHandleController shared] attach];

    /* 每次回到桌面重新挂一遍，scene 可能被系统换掉 */
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                      object:nil queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *n) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [[JBSHandleController shared] attach];
            [[JBSHandleController shared] layout];
        });
    }];
}

static void JBSBoot(void) {
    if (JBSIsSpringBoard()) {
        JBSBootSpringBoard();
        return;
    }
    JBSMode mode = JBSModeFull;
    JBSRect r = {0, 0, 0, 0};
    NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
    if (JBSSessionLookup(bid, &mode, &r)) {
        JBSLOG(@"=== App 侧启动 %@ ===", bid);
        JBSStartAppSide();
    }
}

__attribute__((constructor))
static void JiboSplitInit(void) {
    @autoreleasepool {
        JBSLogInit();
        JBSLOG(@"JiboSplit 载入 pid=%d bid=%@", getpid(),
               [[NSBundle mainBundle] bundleIdentifier] ?: @"?");
        dispatch_async(dispatch_get_main_queue(), ^{
            JBSBoot();
        });
    }
}