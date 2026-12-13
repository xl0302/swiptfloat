#import "SFMCPClient.h"

@interface SFMCPClient ()
@property (nonatomic, strong) NSURL *endpoint;
@property (nonatomic, copy, nullable) NSString *token;
@property (nonatomic, copy, nullable) NSString *sessionID;
@property (nonatomic) NSInteger rpcID;
@property (nonatomic) BOOL initialized;
@end

@implementation SFMCPClient

- (instancetype)initWithURL:(NSURL *)endpoint token:(NSString *)token {
    self = [super init];
    if (self) {
        _endpoint = endpoint;
        _token = token;
        _rpcID = 0;
    }
    return self;
}

#pragma mark - 底层 JSON-RPC

/// 解析 Streamable HTTP 响应体：可能是纯 JSON，也可能是 SSE (data: {...})。
static NSDictionary *SFParseMCPBody(NSData *data, NSString *contentType) {
    if (data.length == 0) return @{};
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if ([contentType containsString:@"text/event-stream"] || [text containsString:@"data:"]) {
        NSDictionary *last = nil;
        for (NSString *line in [text componentsSeparatedByCharactersInSet:
                                [NSCharacterSet newlineCharacterSet]]) {
            NSString *trimmed = [line stringByTrimmingCharactersInSet:
                                 [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (![trimmed hasPrefix:@"data:"]) continue;
            NSString *payload = [[trimmed substringFromIndex:5]
                                 stringByTrimmingCharactersInSet:
                                 [NSCharacterSet whitespaceCharacterSet]];
            if ([payload isEqualToString:@"[DONE]"] || payload.length == 0) continue;
            NSData *jsonData = [payload dataUsingEncoding:NSUTF8StringEncoding];
            id obj = [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]]) last = obj;
        }
        return last ?: @{};
    }
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [obj isKindOfClass:[NSDictionary class]] ? obj : @{};
}

- (void)sendMethod:(NSString *)method
            params:(nullable NSDictionary *)params
        completion:(void (^)(NSDictionary *body, NSDictionary *headers, NSError *error))completion {
    self.rpcID += 1;
    NSMutableDictionary *message = [@{
        @"jsonrpc": @"2.0",
        @"id": @(self.rpcID),
        @"method": method
    } mutableCopy];
    if (params != nil) {
        message[@"params"] = params;
    }

    NSData *body = [NSJSONSerialization dataWithJSONObject:message options:0 error:nil];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:self.endpoint];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    // 必须同时接受两种类型：Go 的 StreamableHTTPHandler 会按协商结果返回
    [request setValue:@"application/json, text/event-stream" forHTTPHeaderField:@"Accept"];
    if (self.token.length > 0) {
        [request setValue:[@"Bearer " stringByAppendingString:self.token]
       forHTTPHeaderField:@"Authorization"];
    }
    if (self.sessionID.length > 0) {
        [request setValue:self.sessionID forHTTPHeaderField:@"Mcp-Session-Id"];
    }
    request.HTTPBody = body;
    // 设备端任务最长 60s，留些余量
    request.timeoutInterval = 90.0;

    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            if (error != nil) {
                completion(@{}, @{}, error);
                return;
            }
            NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
            NSDictionary *headers = http.allHeaderFields ?: @{};
            if (http.statusCode >= 400) {
                NSString *detail = [[NSString alloc] initWithData:data
                                                          encoding:NSUTF8StringEncoding] ?: @"";
                NSError *e = [NSError errorWithDomain:@"SwiptFloat"
                                                code:http.statusCode
                                            userInfo:@{NSLocalizedDescriptionKey:
                                [NSString stringWithFormat:@"HTTP %ld: %@",
                                 (long)http.statusCode, [detail substringToIndex:MIN(detail.length, 200)]]}];
                completion(@{}, headers, e);
                return;
            }
            NSString *contentType = headers[@"Content-Type"] ?: headers[@"content-type"] ?: @"";
            completion(SFParseMCPBody(data, contentType), headers, nil);
        }];
    [task resume];
}

#pragma mark - MCP 握手

- (void)ensureInitialized:(void (^)(NSError *error))completion {
    if (self.initialized) {
        completion(nil);
        return;
    }
    NSDictionary *params = @{
        @"protocolVersion": @"2025-06-18",
        @"capabilities": @{},
        @"clientInfo": @{@"name": @"swipt-float", @"version": @"0.0.1"}
    };
    __weak typeof(self) weakSelf = self;
    [self sendMethod:@"initialize" params:params
          completion:^(NSDictionary *body, NSDictionary *headers, NSError *error) {
              if (error != nil) {
                  completion(error);
                  return;
              }
              __strong typeof(weakSelf) self = weakSelf;
              if (self == nil) {
                  completion(nil);
                  return;
              }
              // 大小写不敏感地取 session id
              NSString *sid = nil;
              for (NSString *key in headers) {
                  if ([key.lowercaseString isEqualToString:@"mcp-session-id"]) {
                      sid = headers[key];
                      break;
                  }
              }
              if ([sid isKindOfClass:[NSString class]]) {
                  self.sessionID = sid;
              }
              // 通知服务端初始化完成（无 id，属于 notification，服务端返回 202）
              [self sendMethod:@"notifications/initialized" params:nil
                    completion:^(NSDictionary *b, NSDictionary *h, NSError *e) {
                        self.initialized = YES;
                        completion(nil);
                    }];
          }];
}

#pragma mark - js 工具

- (void)runJavaScript:(NSString *)code
               timeout:(NSTimeInterval)timeout
            completion:(void (^)(NSString *output, NSError *error))completion {
    __weak typeof(self) weakSelf = self;
    [self ensureInitialized:^(NSError *error) {
        if (error != nil) {
            completion(nil, error);
            return;
        }
        __strong typeof(weakSelf) self = weakSelf;
        if (self == nil) {
            completion(nil, [NSError errorWithDomain:@"SwiptFloat" code:-1
                                            userInfo:@{NSLocalizedDescriptionKey: @"client deallocated"}]);
            return;
        }
        NSMutableDictionary *args = [@{@"code": code} mutableCopy];
        if (timeout > 0) {
            args[@"timeoutMs"] = @((NSInteger)(timeout * 1000));
        }
        [self sendMethod:@"tools/call"
                  params:@{@"name": @"js", @"arguments": args}
              completion:^(NSDictionary *body, NSDictionary *headers, NSError *error) {
                  if (error != nil) {
                      completion(nil, error);
                      return;
                  }
                  NSDictionary *result = body[@"result"];
                  if (![result isKindOfClass:[NSDictionary class]]) {
                      NSDictionary *rpcError = body[@"error"];
                      NSString *detail = [rpcError description] ?: @"empty MCP response";
                      completion(nil, [NSError errorWithDomain:@"SwiptFloat" code:-2
                                                      userInfo:@{NSLocalizedDescriptionKey: detail}]);
                      return;
                  }
                  NSMutableArray<NSString *> *chunks = [NSMutableArray array];
                  for (id item in result[@"content"] ?: @[]) {
                      if ([item isKindOfClass:[NSDictionary class]] &&
                          [item[@"type"] isEqualToString:@"text"] &&
                          [item[@"text"] isKindOfClass:[NSString class]]) {
                          [chunks addObject:item[@"text"]];
                      }
                  }
                  NSString *output = [chunks componentsJoinedByString:@"\n"];
                  if ([result[@"isError"] boolValue] && output.length == 0) {
                      output = @"(script reported an error with no output)";
                  }
                  completion(output ?: @"", nil);
              }];
    }];
}

@end
