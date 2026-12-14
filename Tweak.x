#import <UIKit/UIKit.h>
#import "SFFloatingButton.h"
#import "SFConfig.h"

// ===== 注入 UC 版 =====
// filter 已限定 UC 浏览器进程，因此 dylib 一旦被加载就挂悬浮球。
// 诊断文件：/var/jb/var/mobile/swipfloat-diag.txt
//   BUILD ...              ← 确认装的是这个版本（uc-20261214-1）
//   CTOR proc=.. bundle=.. ← 确认 dylib 真的进了 UC，并记录真实 bundle id
//   CONFIG port=.. token=YES/NO ← 确认从 Swipt 读到本地 API 参数（UC 沙盒可能读不到）
//   MOUNT begin / MOUNT done   ← 确认挂球代码执行

static NSString * const kDiagPath = @"/var/jb/var/mobile/swipfloat-diag.txt";
static NSString * const kBuildTag  = @"uc-20261214-1";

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
        SFAppendDiag([NSString stringWithFormat:@"BUILD %@  CTOR proc=%@ bundle=%@", kBuildTag, proc, bundle]);

        // UC 启动较慢，等主界面起来再挂球，避免 window 被后续布局覆盖。
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            SFConfig *cfg = [SFConfig sharedConfig];
            SFAppendDiag([NSString stringWithFormat:@"CONFIG port=%lu token=%@ dbReadable=%@",
                          (unsigned long)cfg.port,
                          cfg.token.length > 0 ? @"YES" : @"NO",
                          cfg.mcpURL != nil ? @"YES" : @"NO"]);
            SFAppendDiag(@"MOUNT begin");
            [SFFloatingButton install];
            SFAppendDiag(@"MOUNT done");
        });
    }
}
