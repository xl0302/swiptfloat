#import "SFServiceStatus.h"

@implementation SFServiceInfo
+ (NSString *)statusText:(NSInteger)code {
    switch (code) {
        case 1: return @"已停止";
        case 2: return @"启动中";
        case 3: return @"运行中";
        case 4: return @"失败";
        default: return @"未知";
    }
}
@end

#pragma mark - 极简 protobuf wire 读取器

/// 只读 varint(0) 与 length-delimited(2) 两种 wire type，足够解析 ServiceState。
@interface SFProtoReader : NSObject
@property (nonatomic, strong) NSData *data;
@property (nonatomic) NSUInteger offset;
- (instancetype)initWithData:(NSData *)data;
- (BOOL)hasMore;
- (uint64_t)readVarint;
- (NSData *)readLengthDelimited;
- (void)skipField:(int)wireType;
@end

@implementation SFProtoReader
- (instancetype)initWithData:(NSData *)data {
    self = [super init];
    if (self) { _data = data; _offset = 0; }
    return self;
}
- (BOOL)hasMore { return self.offset < self.data.length; }
- (uint64_t)readVarint {
    uint64_t value = 0;
    int shift = 0;
    const uint8_t *bytes = self.data.bytes;
    while (self.offset < self.data.length && shift < 64) {
        uint8_t b = bytes[self.offset++];
        value |= (uint64_t)(b & 0x7F) << shift;
        if (!(b & 0x80)) return value;
        shift += 7;
    }
    return 0;
}
- (NSData *)readLengthDelimited {
    uint64_t length = [self readVarint];
    if (self.offset + length > self.data.length) {
        self.offset = self.data.length;
        return [NSData data];
    }
    NSData *out = [self.data subdataWithRange:NSMakeRange(self.offset, (NSUInteger)length)];
    self.offset += (NSUInteger)length;
    return out;
}
- (void)skipField:(int)wireType {
    switch (wireType) {
        case 0: [self readVarint]; break;
        case 1: self.offset = MIN(self.offset + 8, self.data.length); break;
        case 2: [self readLengthDelimited]; break;
        case 5: self.offset = MIN(self.offset + 4, self.data.length); break;
        default: break;
    }
}
@end

#pragma mark - 响应解析

/// gRPC-Web 响应体 = 若干 frame：[1B flag][4B 大端长度][payload]，flag&0x80 为 trailer。
/// 取第一个数据 frame 的 payload 作为 ListSwipletsResponse 的 protobuf 编码。
static NSData *SFGrpcWebPayload(NSData *body) {
    const uint8_t *bytes = body.bytes;
    NSUInteger offset = 0;
    while (offset + 5 <= body.length) {
        uint8_t flag = bytes[offset];
        uint32_t length = ((uint32_t)bytes[offset + 1] << 24) |
                          ((uint32_t)bytes[offset + 2] << 16) |
                          ((uint32_t)bytes[offset + 3] << 8) |
                          (uint32_t)bytes[offset + 4];
        offset += 5;
        if (offset + length > body.length) break;
        if ((flag & 0x80) == 0) {  // 数据帧
            return [body subdataWithRange:NSMakeRange(offset, length)];
        }
        offset += length;
    }
    return nil;
}

/// 解析 ScriptError{name=1,message=2,stack=3} 里的 message
static NSString *SFParseError(NSData *data) {
    SFProtoReader *r = [[SFProtoReader alloc] initWithData:data];
    NSString *message = nil;
    while (r.hasMore) {
        uint64_t key = [r readVarint];
        int field = (int)(key >> 3), wire = (int)(key & 7);
        if (field == 2 && wire == 2) {
            NSData *s = [r readLengthDelimited];
            message = [[NSString alloc] initWithData:s encoding:NSUTF8StringEncoding];
        } else {
            [r skipField:wire];
        }
    }
    return message;
}

/// 解析 ServiceState{enabled=1,status=2,error=3,since=4}
static void SFApplyServiceState(SFServiceInfo *info, NSData *data) {
    SFProtoReader *r = [[SFProtoReader alloc] initWithData:data];
    while (r.hasMore) {
        uint64_t key = [r readVarint];
        int field = (int)(key >> 3), wire = (int)(key & 7);
        if (field == 1 && wire == 0) {
            info.enabled = [r readVarint] != 0;
        } else if (field == 2 && wire == 0) {
            info.statusCode = (NSInteger)[r readVarint];
        } else if (field == 3 && wire == 2) {
            info.errorMessage = SFParseError([r readLengthDelimited]);
        } else {
            [r skipField:wire];
        }
    }
}

/// 解析 Swiplet{id=1,title=2,version=3,has_service=5,service=6,actions=7}
static SFServiceInfo *SFParseSwiplet(NSData *data) {
    SFServiceInfo *info = [SFServiceInfo new];
    SFProtoReader *r = [[SFProtoReader alloc] initWithData:data];
    while (r.hasMore) {
        uint64_t key = [r readVarint];
        int field = (int)(key >> 3), wire = (int)(key & 7);
        if (field == 1 && wire == 2) {
            info.identifier = [[NSString alloc] initWithData:[r readLengthDelimited] encoding:NSUTF8StringEncoding] ?: @"";
        } else if (field == 2 && wire == 2) {
            info.title = [[NSString alloc] initWithData:[r readLengthDelimited] encoding:NSUTF8StringEncoding] ?: @"";
        } else if (field == 5 && wire == 0) {
            info.hasService = [r readVarint] != 0;
        } else if (field == 6 && wire == 2) {
            SFApplyServiceState(info, [r readLengthDelimited]);
        } else {
            [r skipField:wire];
        }
    }
    return info;
}

/// 解析 ListSwipletsResponse{swiplets=1}
static NSArray<SFServiceInfo *> *SFParseListSwiplets(NSData *payload) {
    NSMutableArray *out = [NSMutableArray array];
    SFProtoReader *r = [[SFProtoReader alloc] initWithData:payload];
    while (r.hasMore) {
        uint64_t key = [r readVarint];
        int field = (int)(key >> 3), wire = (int)(key & 7);
        if (field == 1 && wire == 2) {
            SFServiceInfo *info = SFParseSwiplet([r readLengthDelimited]);
            if (info.identifier.length > 0) [out addObject:info];
        } else {
            [r skipField:wire];
        }
    }
    return out;
}

#pragma mark - 客户端

@interface SFServiceStatus ()
@property (nonatomic, strong) NSURL *baseURL;
@property (nonatomic, copy, nullable) NSString *token;
@end

@implementation SFServiceStatus

- (instancetype)initWithBaseURL:(NSURL *)baseURL token:(NSString *)token {
    self = [super init];
    if (self) { _baseURL = baseURL; _token = token; }
    return self;
}

- (void)fetchWithCompletion:(void (^)(NSArray<SFServiceInfo *> *, NSError *))completion {
    // gRPC-Web 路径：/swipt.SwipletService/ListSwiplets
    NSString *urlString = [[self.baseURL.absoluteString stringByTrimmingCharactersInSet:
                            [NSCharacterSet characterSetWithCharactersInString:@"/"]]
                           stringByAppendingString:@"/swipt.SwipletService/ListSwiplets"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/grpc-web+proto" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"1" forHTTPHeaderField:@"X-Grpc-Web"];
    if (self.token.length > 0) {
        [request setValue:[@"Bearer " stringByAppendingString:self.token]
       forHTTPHeaderField:@"Authorization"];
    }
    // protobuf 空消息：1B 压缩标志(0) + 4B 大端长度(0)
    uint8_t emptyFrame[5] = {0, 0, 0, 0, 0};
    request.HTTPBody = [NSData dataWithBytes:emptyFrame length:5];
    request.timeoutInterval = 15.0;

    __weak typeof(self) weakSelf = self;
    [[[NSURLSession sharedSession] dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            __strong typeof(weakSelf) self = weakSelf;
            if (self == nil) {
                completion(@[], error);
                return;
            }
            if (error != nil) { completion(@[], error); return; }
            NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
            if (http.statusCode == 401) {
                completion(@[], [NSError errorWithDomain:@"SwiptFloat" code:401
                                                userInfo:@{NSLocalizedDescriptionKey: @"token 无效"}]);
                return;
            }
            if (http.statusCode >= 400) {
                completion(@[], [NSError errorWithDomain:@"SwiptFloat" code:http.statusCode
                                                userInfo:@{NSLocalizedDescriptionKey:
                    [NSString stringWithFormat:@"HTTP %ld", (long)http.statusCode]}]);
                return;
            }
            NSData *payload = SFGrpcWebPayload(data);
            if (payload == nil) {
                completion(@[], [NSError errorWithDomain:@"SwiptFloat" code:-3
                                                userInfo:@{NSLocalizedDescriptionKey: @"gRPC-Web 响应无数据帧"}]);
                return;
            }
            completion(SFParseListSwiplets(payload), nil);
        }] resume];
}

@end
