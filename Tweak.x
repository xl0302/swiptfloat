#import <UIKit/UIKit.h>
#import "SFFloatingButton.h"
#import "SFConfig.h"

// ===== 注入 UC 浏览器极速版（com.ucweb.iphone.pro）=====
// filter 已限定 UC，dylib 一旦被加载就挂悬浮球。
// 诊断文件：/var/mobile/swipfloat-diag.txt （rootless 下真实可写路径）
//   BUILD ...              ← 确认装的是这个版本
//   CTOR proc=.. bundle=.. ← 确认 dylib 真的进了 UC，并记录真实 bundle id
//   CONFIG port=.. token=YES/NO ← 确认从 Swipt 读到本地 API 参数
//   MOUNT begin / MOUNT done   ← 确认挂球代码执行

// 两个候选路径都尝试写：优先真实 mobile 目录，兼顾 /var/jb 视图
static NSString * const kDiagPath  = @"/var/mobile/swipfloat-diag.txt";
static NSString * const kDiagPath2 = @"/var/jb/var/mobile/swipfloat-diag.txt";
static NSString * const kBuildTag  = @"uc-20261214-2";

static void SFWriteLine(NSString *line, NSString *path) {
    NSData *data = [[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
    if (fh) {
        [fh seekToEndOfFile];
        [fh writeData:data];
        [fh closeFile];
    } else {
        [data writeToFile:path atomically:YES];
    }
}

static void SFAppendDiag(NSString *msg) {
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"HH:mm:ss";
    NSString *line = [NSString stringWithFormat:@"[%@] %@", [fmt stringFromDate:[NSDate date]], msg];
    SFWriteLine(line, kDiagPath);
    // 若第二个路径的父目录存在，也写一份（失败静默，不影响主路径）
    if ([[NSFileManager defaultManager] fileExistsAtPath:@"/var/jb/var/mobile"]) {
        SFWriteLine(line, kDiagPath2);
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
            SFAppendDiag([NSString stringWithFormat:@"CONFIG port=%lu token=%@ mcpURL=%@",
                          (unsigned long)cfg.port,
                          cfg.token.length > 0 ? @"YES" : @"NO",
                          cfg.mcpURL != nil ? @"YES" : @"NO"]);
            SFAppendDiag(@"MOUNT begin");
            [SFFloatingButton install];
            SFAppendDiag(@"MOUNT done");
        });
    }
}
