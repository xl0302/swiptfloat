#import <UIKit/UIKit.h>
#import "SFFloatingButton.h"

// SpringBoard 进程内注入：等 UIApplication 完成启动后，在主线程挂悬浮按钮。
// 用通知而不是 hook 具体方法，兼容不同 iOS 版本的 SpringBoard。

static void SFInstallWhenReady(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // 再延迟 2 秒，确保 SpringBoard 的 window 层级已经稳定
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [SFFloatingButton install];
        });
    });
}

%ctor {
    @autoreleasepool {
        if ([UIApplication sharedApplication].keyWindow != nil) {
            SFInstallWhenReady();
        } else {
            [[NSNotificationCenter defaultCenter]
                addObserverForName:UIApplicationDidFinishLaunchingNotification
                            object:nil
                             queue:[NSOperationQueue mainQueue]
                        usingBlock:^(NSNotification *note) {
                SFInstallWhenReady();
            }];
        }
    }
}
