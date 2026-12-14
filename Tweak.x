#import <UIKit/UIKit.h>
#import "SFFloatingButton.h"

// SpringBoard 进程内注入后挂载悬浮按钮。
//
// 重要：不能依赖 UIApplicationDidFinishLaunchingNotification。
// tweak 的 %ctor 在 SpringBoard 里执行时，该通知通常早已发出，
// 监听它会导致回调永远不触发 —— 这是"装上了但没球"的一个根因。
// 改为无条件延迟到主线程挂载，不依赖任何通知时机。
//
// 诊断：写标记文件到 /var/jb/var/mobile/，用文件是否存在判断卡在哪一步。
//   swipfloat-injected.txt —— %ctor 执行了（dylib 被注入成功）
//   swipfloat-mounted.txt  —— 悬浮球 UI 挂上了

static NSString * const kInjectedMarker = @"/var/jb/var/mobile/swipfloat-injected.txt";
static NSString * const kMountedMarker  = @"/var/jb/var/mobile/swipfloat-mounted.txt";

static void SFWriteMarker(NSString *path, NSString *text) {
    [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static void SFInstallWhenReady(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // 延迟 3 秒，确保 SpringBoard 的 window 层级已经稳定
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            NSLog(@"[SwiptFloat] installing, keyWindow=%@", [UIApplication sharedApplication].keyWindow);
            [SFFloatingButton install];
            SFWriteMarker(kMountedMarker, @"mounted\n");
            NSLog(@"[SwiptFloat] install done");
        });
    });
}

%ctor {
    @autoreleasepool {
        SFWriteMarker(kInjectedMarker, @"injected\n");
        NSLog(@"[SwiptFloat] ctor fired in process");
        SFInstallWhenReady();
    }
}
