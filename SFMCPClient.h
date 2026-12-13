#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Swipt 本地 MCP (Streamable HTTP / JSON-RPC 2.0) 的极简客户端。
/// 源码依据：internal/api/mcp.go（newMCP / serveMCP / js）。
@interface SFMCPClient : NSObject

- (instancetype)initWithURL:(NSURL *)endpoint token:(nullable NSString *)token NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// 调用 MCP 的 js 工具，在设备上执行一段 JavaScript（支持 top-level await）。
/// output 是 result.content 中所有 text 片段的拼接；失败时 error 带服务端描述。
- (void)runJavaScript:(NSString *)code
               timeout:(NSTimeInterval)timeout
            completion:(void (^)(NSString * _Nullable output, NSError * _Nullable error))completion;

@end

NS_ASSUME_NONNULL_END
