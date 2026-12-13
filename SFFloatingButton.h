#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SFFloatingButton : NSObject

/// 在 SpringBoard 上创建悬浮按钮（单例，重复调用安全）。必须在主线程调用。
+ (void)install;

@end

NS_ASSUME_NONNULL_END
