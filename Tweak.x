#import <UIKit/UIKit.h>
#import "SFFloatingButton.h"

// SpringBoard 进程内注入后挂载悬浮按钮。
//
// 重要：不能依赖 UIApplicationDidFinishLaunchingNotification。
// tweak 的 %ctor 在 SpringBoard 里执行时，该通知通常早已发出，
// 监听它会导致回调永远不触发 —— 这正是"装上了但没球"的根因。
// 改为无条件延迟到主线程挂载，不依赖任何通知时机。

static void SFInstallWhenReady(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // 延迟 3 秒，确保 SpringBoard 的 window 层级已经稳定
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            NSLog(@"[SwiptFloat] installing, keyWindow=%@", [UIApplication sharedApplication].keyWindow);
            [SFFloatingButton install];
            NSLog(@"[SwiptFloat] install done");
        });
    });
}

%ctor {
    @autoreleasepool {
        NSLog(@"[SwiptFloat] ctor fired in process");
        SFInstallWhenReady();
    }
}
