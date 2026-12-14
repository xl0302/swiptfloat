#import <UIKit/UIKit.h>
#import "SFFloatingButton.h"

// ===== 一次性定位诊断版 =====
// 不再猜 filter 怎么写。放宽 filter 到几乎所有 ObjC 进程，
// 每个被注入的进程在 %ctor 里追加一行日志（含进程名 + bundle id）。
// 只有 SpringBoard 才挂载悬浮球，避免每个 App 都弹球。
//
// 诊断文件：/var/jb/var/mobile/swipfloat-diag.txt
//   CTOR proc=<进程名> bundle=<bundleid>   ← 每个被注入的进程都会写
//   MOUNT begin / MOUNT done               ← 仅 SpringBoard
//
// 判读：
//   打开 Sileo 后再看 → 若有一堆不同进程的 CTOR 行 = 全局注入正常，
//     仅 SpringBoard 没进 = SpringBoard 专属匹配问题（改 filter/越狱开关）
//   若一条 CTOR 都没有 = Dopamine 全局 tweak injection 没生效（先在 App 里开开关）

static NSString * const kDiagPath = @"/var/jb/var/mobile/swipfloat-diag.txt";

static void SFAppendDiag(NSString *msg) {
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"HH:mm:ss";
    NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [fmt stringFromDate:[NSDate date]], msg];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:kDiagPath];
    if (fh) {
        [fh seekToEndOfFile];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    } else {
        [line writeToFile:kDiagPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}

%ctor {
    @autoreleasepool {
        NSString *proc = [[NSProcessInfo processInfo] processName] ?: @"(unknown)";
        NSString *bundle = [[NSBundle mainBundle] bundleIdentifier] ?: @"(none)";
        SFAppendDiag([NSString stringWithFormat:@"CTOR proc=%@ bundle=%@", proc, bundle]);

        if ([proc isEqualToString:@"SpringBoard"]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                SFAppendDiag(@"MOUNT begin");
                [SFFloatingButton install];
                SFAppendDiag(@"MOUNT done");
            });
        }
    }
}
