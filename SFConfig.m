#import "SFConfig.h"
#import <sqlite3.h>

// Swipt 源码对应关系（internal/api/publish.go、Swipt/Developer/DeveloperSettings.swift）：
//   developerLocalNetworkEnabled -> Bool，是否开启本地 API
//   developerLocalPort           -> Int，随机端口 10000...49151
//   developerLocalAuthenticates  -> Bool，是否启用 Bearer 认证
//   developerLocalToken          -> String，32 位十六进制 token
// 这些值以 JSON 编码后存进 preferences 表的 data(BLOB) 列。

static NSString * const kManualConfigPath = @"/var/jb/etc/swipt-float/config.plist";
static NSString * const kDefaultScriptPath = @"/var/jb/etc/swipt-float/script.js";

/// 在所有 App 数据容器里定位 Swipt.sqlite。
/// SpringBoard 注入的 tweak 以 mobile 身份运行，且不受 App 沙盒限制，
/// 因此可以读取其他 App 的 Data 容器（前提：设备已解锁至少一次，数据已解密）。
static NSString *SFFindSwiptDatabase(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *base = @"/var/mobile/Containers/Data/Application";
    NSArray<NSString *> *uuids = [fm contentsOfDirectoryAtPath:base error:nil];
    for (NSString *uuid in uuids) {
        NSString *db = [[base stringByAppendingPathComponent:uuid]
                        stringByAppendingPathComponent:@"Library/Application Support/Swipt.sqlite"];
        if ([fm fileExistsAtPath:db]) {
            return db;
        }
    }
    // rootless 下如果通过 AppSync 等装到别处，可在此追加备用路径
    return nil;
}

/// 从 preferences 表读取一个键。GRDB 用 JSONEncoder 编码，Int 存成裸数字，
/// Bool 存成 true/false，String 存成带引号的 JSON 字符串，所以用 AllowFragments 解析。
static id SFReadPreference(sqlite3 *db, NSString *name) {
    sqlite3_stmt *stmt = NULL;
    const char *sql = "SELECT data FROM preferences WHERE name = ?;";
    if (sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) != SQLITE_OK) {
        return nil;
    }
    sqlite3_bind_text(stmt, 1, name.UTF8String, -1, SQLITE_TRANSIENT);
    id value = nil;
    if (sqlite3_step(stmt) == SQLITE_ROW) {
        const void *blob = sqlite3_column_blob(stmt, 0);
        int length = sqlite3_column_bytes(stmt, 0);
        if (blob != NULL && length > 0) {
            NSData *data = [NSData dataWithBytes:blob length:(NSUInteger)length];
            value = [NSJSONSerialization JSONObjectWithData:data
                                                    options:NSJSONReadingAllowFragments
                                                      error:nil];
        }
    }
    sqlite3_finalize(stmt);
    return value;
}

@implementation SFConfig {
    NSString *_host;
    NSUInteger _port;
    NSString *_token;
    BOOL _authEnabled;
    BOOL _localNetworkEnabled;
    NSString *_scriptPath;
}

+ (instancetype)sharedConfig {
    static SFConfig *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[self alloc] init];
        [shared reload];
    });
    return shared;
}

- (void)reload {
    _host = @"127.0.0.1";
    _port = 0;
    _token = nil;
    _authEnabled = NO;
    _localNetworkEnabled = NO;
    _scriptPath = [kDefaultScriptPath copy];

    // ---- 第一层：从 Swipt 数据库自动发现 ----
    NSString *dbPath = SFFindSwiptDatabase();
    sqlite3 *db = NULL;
    if (dbPath != nil &&
        sqlite3_open_v2(dbPath.UTF8String, &db, SQLITE_OPEN_READONLY, NULL) == SQLITE_OK) {
        id enabled = SFReadPreference(db, @"developerLocalNetworkEnabled");
        id port = SFReadPreference(db, @"developerLocalPort");
        id auth = SFReadPreference(db, @"developerLocalAuthenticates");
        id token = SFReadPreference(db, @"developerLocalToken");

        _localNetworkEnabled = [enabled respondsToSelector:@selector(boolValue)] ? [enabled boolValue] : NO;
        if ([port respondsToSelector:@selector(unsignedIntegerValue)]) {
            NSUInteger p = [port unsignedIntegerValue];
            if (p >= 1 && p <= 65535) {
                _port = p;
            }
        }
        _authEnabled = [auth respondsToSelector:@selector(boolValue)] ? [auth boolValue] : NO;
        if ([token isKindOfClass:[NSString class]] && [(NSString *)token length] > 0) {
            _token = [(NSString *)token copy];
        }
        sqlite3_close(db);
    }

    // ---- 第二层：手动配置覆盖（用于自动发现失败时兜底）----
    // config.plist 可包含：Host(String), Port(Number), Token(String),
    //                     AuthEnabled(Bool), ScriptPath(String)
    NSDictionary *manual = [NSDictionary dictionaryWithContentsOfFile:kManualConfigPath];
    if ([manual isKindOfClass:[NSDictionary class]]) {
        NSString *host = manual[@"Host"];
        if ([host isKindOfClass:[NSString class]] && host.length > 0) {
            _host = [host copy];
        }
        id port = manual[@"Port"];
        if ([port respondsToSelector:@selector(unsignedIntegerValue)]) {
            NSUInteger p = [port unsignedIntegerValue];
            if (p >= 1 && p <= 65535) {
                _port = p;
            }
        }
        NSString *token = manual[@"Token"];
        if ([token isKindOfClass:[NSString class]] && token.length > 0) {
            _token = [token copy];
            _authEnabled = YES;
        }
        id auth = manual[@"AuthEnabled"];
        if ([auth respondsToSelector:@selector(boolValue)]) {
            _authEnabled = [auth boolValue];
        }
        NSString *script = manual[@"ScriptPath"];
        if ([script isKindOfClass:[NSString class]] && script.length > 0) {
            _scriptPath = [script copy];
        }
    }
}

- (NSURL *)mcpURL {
    if (_port == 0) {
        return nil;
    }
    NSString *s = [NSString stringWithFormat:@"http://%@:%lu/mcp",
                   _host, (unsigned long)_port];
    return [NSURL URLWithString:s];
}

@end
