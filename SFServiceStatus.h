#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 一个 swiplet 的后台 service 状态（对应 proto ServiceState）
@interface SFServiceInfo : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *title;
@property (nonatomic) BOOL hasService;
@property (nonatomic) BOOL enabled;
/// 1=stopped 2=starting 3=running 4=failed（0=unspecified）
@property (nonatomic) NSInteger statusCode;
@property (nonatomic, copy, nullable) NSString *errorMessage;
+ (NSString *)statusText:(NSInteger)code;
@end

/// 通过 gRPC-Web 调 SwipletService.ListSwiplets 读取所有 swiplet 的运行状态。
/// 源码依据：internal/api/swiplets.go (ListSwiplets/serviceStateOf)、internal/proto/swiplets.proto、
///           internal/api/server.go (handler 分发 application/grpc-web)。
@interface SFServiceStatus : NSObject

/// baseURL 形如 http://127.0.0.1:<port>（不含 /mcp）
- (instancetype)initWithBaseURL:(NSURL *)baseURL token:(nullable NSString *)token NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

- (void)fetchWithCompletion:(void (^)(NSArray<SFServiceInfo *> *infos, NSError * _Nullable error))completion;

@end

NS_ASSUME_NONNULL_END
