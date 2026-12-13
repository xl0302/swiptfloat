#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 负责发现 Swipt 本地 API 的连接参数。
/// 数据来源优先级：手动配置文件 > Swipt 沙盒 SQLite > 内置默认值。
@interface SFConfig : NSObject

@property (nonatomic, readonly, copy) NSString *host;
@property (nonatomic, readonly) NSUInteger port;
@property (nonatomic, readonly, copy, nullable) NSString *token;
@property (nonatomic, readonly) BOOL authEnabled;
@property (nonatomic, readonly) BOOL localNetworkEnabled;
@property (nonatomic, readonly, copy) NSString *scriptPath;

+ (instancetype)sharedConfig;

/// 重新读取配置。每次悬浮按钮被点击时调用，避免 Swipt 改端口后需要 respring。
- (void)reload;

- (nullable NSURL *)mcpURL;

@end

NS_ASSUME_NONNULL_END
