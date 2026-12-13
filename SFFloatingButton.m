#import "SFFloatingButton.h"
#import "SFConfig.h"
#import "SFMCPClient.h"
#import "SFServiceStatus.h"

// 按钮在屏幕上的位置持久化到 SpringBoard 的偏好域
static NSString * const kPositionKey = @"SwiptFloat.buttonCenter";
// 服务状态轮询间隔（秒）
static NSTimeInterval const kStatusPollInterval = 5.0;

/// 全屏透明 window：只有悬浮按钮响应触摸，其余区域穿透给下层 App。
/// 这样状态提示 label 不会被小 window 裁掉，也不会挡住整个屏幕的交互。
@interface SFPassthroughWindow : UIWindow
@property (nonatomic, weak) UIView *interactiveView;
@end

@implementation SFPassthroughWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit == self.interactiveView || [hit isDescendantOfView:self.interactiveView]) {
        return hit;
    }
    return nil;
}
@end

@interface SFFloatingButton ()
@property (nonatomic, strong) SFPassthroughWindow *floatingWindow;
@property (nonatomic, strong) UIWindow *alertWindow;
@property (nonatomic, strong) UIView *button;
@property (nonatomic, strong) UILabel *statusLabel;
/// 按钮右上角的状态角标（颜色表示 service 状态）
@property (nonatomic, strong) UIView *stateBadge;
@property (nonatomic, strong) NSTimer *statusTimer;
@property (nonatomic, copy) NSArray<SFServiceInfo *> *serviceInfos;
@property (nonatomic) BOOL busy;
// 前向声明（实现在文件后部）
- (void)fetchServiceInfos:(void (^)(NSArray<SFServiceInfo *> *, NSError *))completion;
@end

@implementation SFFloatingButton

+ (void)install {
    static SFFloatingButton *instance = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        instance = [[self alloc] init];
        [instance buildUI];
    });
}

#pragma mark - UI 构建

- (void)buildUI {
    // 44pt 最小触控目标：按钮取 56pt
    const CGFloat size = 56.0;

    CGRect screen = [UIScreen mainScreen].bounds;
    SFPassthroughWindow *window = [[SFPassthroughWindow alloc] initWithFrame:screen];
    // Alert 级 +1：盖在普通界面之上，但不遮挡状态栏的交互区
    window.windowLevel = UIWindowLevelAlert + 1;
    window.backgroundColor = [UIColor clearColor];

    UIViewController *root = [[UIViewController alloc] init];
    root.view.backgroundColor = [UIColor clearColor];
    window.rootViewController = root;
    self.floatingWindow = window;

    UIView *button = [[UIView alloc] initWithFrame:CGRectMake(0, 0, size, size)];
    button.backgroundColor = [[UIColor systemBlueColor] colorWithAlphaComponent:0.88];
    button.layer.cornerRadius = size / 2.0;
    button.layer.shadowColor = [UIColor blackColor].CGColor;
    button.layer.shadowOpacity = 0.35;
    button.layer.shadowRadius = 6.0;
    button.layer.shadowOffset = CGSizeMake(0, 2);
    button.isAccessibilityElement = YES;
    button.accessibilityLabel = @"Swipt 悬浮按钮";
    button.accessibilityHint = @"轻点运行脚本，长按输入脚本，拖动可移动位置";
    button.accessibilityTraits = UIAccessibilityTraitButton;
    [root.view addSubview:button];
    self.button = button;
    window.interactiveView = button;

    UILabel *glyph = [[UILabel alloc] initWithFrame:button.bounds];
    glyph.text = @"S";
    glyph.textColor = [UIColor whiteColor];
    glyph.textAlignment = NSTextAlignmentCenter;
    // 语义化字体 + Dynamic Type 缩放
    glyph.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    glyph.adjustsFontForContentSizeCategory = YES;
    [button addSubview:glyph];

    // 右上角状态角标：颜色表示后台 service 状态
    const CGFloat badgeSize = 14.0;
    UIView *badge = [[UIView alloc] initWithFrame:CGRectMake(size - badgeSize + 2, -2, badgeSize, badgeSize)];
    badge.backgroundColor = [[UIColor systemGrayColor] colorWithAlphaComponent:0.9];
    badge.layer.cornerRadius = badgeSize / 2.0;
    badge.layer.borderWidth = 2.0;
    badge.layer.borderColor = [UIColor whiteColor].CGColor;
    badge.isAccessibilityElement = YES;
    badge.accessibilityLabel = @"Swipt 服务状态";
    [button addSubview:badge];
    self.stateBadge = badge;

    // 状态提示（结果 / 错误），放在按钮附近
    UILabel *status = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 240, 0)];
    status.numberOfLines = 0;
    status.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    status.adjustsFontForContentSizeCategory = YES;
    status.textColor = [UIColor whiteColor];
    status.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.78];
    status.layer.cornerRadius = 8.0;
    status.textAlignment = NSTextAlignmentCenter;
    status.alpha = 0.0;
    status.userInteractionEnabled = NO;
    [root.view addSubview:status];
    self.statusLabel = status;

    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap)];
    UILongPressGestureRecognizer *longPress =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
    longPress.minimumPressDuration = 0.6;
    UIPanGestureRecognizer *pan =
        [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];

    [button addGestureRecognizer:tap];
    [button addGestureRecognizer:longPress];
    [button addGestureRecognizer:pan];

    [self restorePosition];
    window.hidden = NO;

    // 启动服务状态轮询：立即拉一次，之后每 kStatusPollInterval 秒刷新
    [self refreshServiceStatus];
    self.statusTimer = [NSTimer scheduledTimerWithTimeInterval:kStatusPollInterval
                                                        target:self
                                                      selector:@selector(refreshServiceStatus)
                                                      userInfo:nil
                                                       repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.statusTimer forMode:NSRunLoopCommonModes];
}

#pragma mark - 服务状态

/// 拉取所有 swiplet 的后台 service 状态，更新角标颜色。
/// 状态映射：running=绿 / starting=黄 / failed=红 / stopped=灰。
- (void)refreshServiceStatus {
    __weak typeof(self) weakSelf = self;
    [self fetchServiceInfos:^(NSArray<SFServiceInfo *> *infos, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self = weakSelf;
            if (self == nil) return;
            if (error != nil) {
                [self applyBadgeColor:[UIColor systemGrayColor]];
                return;
            }
            self.serviceInfos = infos;
            // 聚合：任一 failed → 红；否则任一 starting → 黄；否则任一 running → 绿；否则灰
            BOOL anyFailed = NO, anyStarting = NO, anyRunning = NO;
            for (SFServiceInfo *info in infos) {
                if (!info.hasService) continue;
                if (info.statusCode == 4) anyFailed = YES;
                else if (info.statusCode == 2) anyStarting = YES;
                else if (info.statusCode == 3) anyRunning = YES;
            }
            UIColor *color = anyFailed ? [UIColor systemRedColor] :
                             anyStarting ? [UIColor systemYellowColor] :
                             anyRunning ? [UIColor systemGreenColor] :
                             [UIColor systemGrayColor];
            [self applyBadgeColor:color];
        });
    }];
}

- (void)applyBadgeColor:(UIColor *)color {
    [UIView animateWithDuration:0.25 animations:^{
        self.stateBadge.backgroundColor = [color colorWithAlphaComponent:0.95];
    }];
    NSString *summary = [self statusSummary];
    self.stateBadge.accessibilityLabel = summary;
    self.button.accessibilityValue = summary;
}

/// 生成状态摘要，如「ucfushi：运行中」或多个服务的聚合描述
- (NSString *)statusSummary {
    NSArray<SFServiceInfo *> *infos = self.serviceInfos ?: @[];
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (SFServiceInfo *info in infos) {
        if (!info.hasService) continue;
        NSString *name = info.title.length > 0 ? info.title : info.identifier;
        [parts addObject:[NSString stringWithFormat:@"%@：%@%@", name,
                          [SFServiceInfo statusText:info.statusCode],
                          info.errorMessage ? [NSString stringWithFormat:@"（%@）", info.errorMessage] : @""]];
    }
    return parts.count > 0 ? [parts componentsJoinedByString:@"；"] : @"无后台服务";
}

#pragma mark - 位置

- (void)restorePosition {
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:kPositionKey];
    CGPoint center = saved.length > 0 ? CGPointFromString(saved) : CGPointZero;
    if (saved.length == 0 || isnan(center.x) || isnan(center.y)) {
        // 首次安装：屏幕右侧、垂直居中偏下，避开灵动岛/刘海
        CGSize screenSize = [UIScreen mainScreen].bounds.size;
        center = CGPointMake(screenSize.width - 44.0, screenSize.height * 0.55);
    }
    self.button.center = [self clampCenter:center];
    [self positionStatusLabel];
}

/// 限制按钮中心在屏幕内，并避开状态栏与底部 Home Indicator 区域
- (CGPoint)clampCenter:(CGPoint)center {
    CGRect screen = [UIScreen mainScreen].bounds;
    CGFloat half = self.button.bounds.size.width / 2.0;
    CGFloat topSafe = 64.0;
    CGFloat bottomSafe = 48.0;
    CGFloat minX = half + 4.0;
    CGFloat maxX = screen.size.width - half - 4.0;
    CGFloat minY = topSafe + half;
    CGFloat maxY = screen.size.height - bottomSafe - half;
    center.x = MAX(minX, MIN(maxX, center.x));
    center.y = MAX(minY, MIN(maxY, center.y));
    return center;
}

- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    UIView *reference = self.floatingWindow.rootViewController.view;
    CGPoint translation = [gesture translationInView:reference];
    CGPoint center = self.button.center;
    center.x += translation.x;
    center.y += translation.y;
    self.button.center = [self clampCenter:center];
    [gesture setTranslation:CGPointZero inView:reference];
    [self positionStatusLabel];

    if (gesture.state == UIGestureRecognizerStateEnded ||
        gesture.state == UIGestureRecognizerStateCancelled) {
        NSString *value = NSStringFromCGPoint(self.button.center);
        [[NSUserDefaults standardUserDefaults] setObject:value forKey:kPositionKey];
    }
}

#pragma mark - 交互

- (void)handleTap {
    if (self.busy) return;
    SFConfig *config = [SFConfig sharedConfig];
    [config reload];

    NSString *code = [NSString stringWithContentsOfFile:config.scriptPath
                                               encoding:NSUTF8StringEncoding
                                                  error:nil];
    if (code.length == 0) {
        code = @"device.info()";
    }
    [self runCode:code];
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan || self.busy) return;

    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"Swipt 悬浮窗"
                                                                  message:nil
                                                           preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [menu addAction:[UIAlertAction actionWithTitle:@"运行 JS 脚本"
                                             style:UIAlertActionStyleDefault
                                           handler:^(UIAlertAction *a) {
        [weakSelf presentInputAlert];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"查看服务状态"
                                             style:UIAlertActionStyleDefault
                                           handler:^(UIAlertAction *a) {
        [weakSelf presentStatusAlert];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"刷新状态"
                                             style:UIAlertActionStyleDefault
                                           handler:^(UIAlertAction *a) {
        [weakSelf refreshServiceStatus];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"取消"
                                             style:UIAlertActionStyleCancel
                                           handler:^(UIAlertAction *a) {
        __strong typeof(weakSelf) self = weakSelf;
        self.alertWindow = nil;
    }]];
    [self presentAlert:menu];
}

/// 用独立 alertWindow 承载弹窗，避免干扰 SpringBoard 的 keyWindow。
- (void)presentAlert:(UIAlertController *)alert {
    UIWindow *alertWindow = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    alertWindow.windowLevel = UIWindowLevelAlert + 2;
    UIViewController *root = [[UIViewController alloc] init];
    alertWindow.rootViewController = root;
    self.alertWindow = alertWindow;
    [alertWindow makeKeyAndVisible];
    [root presentViewController:alert animated:YES completion:nil];
}

/// 长按 → 运行 JS：输入框 + 执行
- (void)presentInputAlert {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Swipt JS"
                                                                   message:@"在设备上运行 JavaScript（支持 top-level await）"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = @"device.info()";
        textField.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        textField.adjustsFontForContentSizeCategory = YES;
        textField.text = @"device.info()";
    }];

    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:^(UIAlertAction *action) {
        __strong typeof(weakSelf) self = weakSelf;
        self.alertWindow = nil;
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"运行"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        __strong typeof(weakSelf) self = weakSelf;
        NSString *code = alert.textFields.firstObject.text ?: @"";
        self.alertWindow = nil;
        if (code.length > 0) [self runCode:code];
    }]];
    [self presentAlert:alert];
}

/// 长按 → 查看服务状态：先拉最新数据，再展示每个 swiplet 的状态详情
- (void)presentStatusAlert {
    __weak typeof(self) weakSelf = self;
    [self fetchServiceInfos:^(NSArray<SFServiceInfo *> *infos, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (self == nil) return;
        if (error != nil) {
            [self showStatus:[NSString stringWithFormat:@"状态读取失败：%@", error.localizedDescription]];
            return;
        }
        NSMutableString *message = [NSMutableString string];
        if (infos.count == 0) {
            [message appendString:@"未安装任何 swiplet"];
        }
        for (SFServiceInfo *info in infos) {
            NSString *name = info.title.length > 0 ? info.title : info.identifier;
            [message appendFormat:@"%@：%@", name,
             info.hasService ? [SFServiceInfo statusText:info.statusCode] : @"无后台服务"];
            if (info.hasService) {
                [message appendFormat:@"（%@）", info.enabled ? @"已启用" : @"已停用"];
            }
            if (info.errorMessage.length > 0) {
                [message appendFormat:@"\n  错误：%@", info.errorMessage];
            }
            [message appendString:@"\n"];
        }
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Swiplet 服务状态"
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好"
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *a) {
            __strong typeof(weakSelf) inner = weakSelf;
            inner.alertWindow = nil;
        }]];
        [self presentAlert:alert];
    }];
}

/// 拉取服务状态的复用封装
- (void)fetchServiceInfos:(void (^)(NSArray<SFServiceInfo *> *, NSError *))completion {
    SFConfig *config = [SFConfig sharedConfig];
    NSURL *mcpURL = [config mcpURL];
    if (mcpURL == nil) {
        completion(@[], [NSError errorWithDomain:@"SwiptFloat" code:-1
                                        userInfo:@{NSLocalizedDescriptionKey: @"未发现 Swipt 端口"}]);
        return;
    }
    NSURL *baseURL = [NSURL URLWithString:[NSString stringWithFormat:@"%@://%@:%lu",
                                           mcpURL.scheme, mcpURL.host, (unsigned long)[mcpURL.port unsignedIntegerValue]]];
    SFServiceStatus *status = [[SFServiceStatus alloc] initWithBaseURL:baseURL token:config.token];
    [status fetchWithCompletion:completion];
}

#pragma mark - 执行

- (void)runCode:(NSString *)code {
    SFConfig *config = [SFConfig sharedConfig];
    NSURL *url = [config mcpURL];
    if (url == nil) {
        [self showStatus:@"未发现 Swipt 端口。请先在 Swipt → 开发者设置 → Local Network 打开，或写 /var/jb/etc/swipt-float/config.plist"];
        return;
    }
    if (!config.localNetworkEnabled) {
        [self showStatus:@"警告：Swipt 的 Local Network 似乎未开启，API 可能未监听"];
    }

    self.busy = YES;
    self.button.alpha = 0.5;
    __weak typeof(self) weakSelf = self;
    SFMCPClient *client = [[SFMCPClient alloc] initWithURL:url token:config.token];
    [client runJavaScript:code timeout:30
                completion:^(NSString *output, NSError *error) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        __strong typeof(weakSelf) self = weakSelf;
                        if (self == nil) return;
                        self.busy = NO;
                        self.button.alpha = 1.0;
                        if (error != nil) {
                            [self showStatus:[NSString stringWithFormat:@"错误：%@", error.localizedDescription]];
                        } else {
                            NSString *text = output.length > 300
                                ? [[output substringToIndex:300] stringByAppendingString:@"…"]
                                : output;
                            [self showStatus:text.length > 0 ? text : @"(无输出)"];
                        }
                    });
                }];
}

#pragma mark - 状态提示

- (void)positionStatusLabel {
    if (self.statusLabel.alpha == 0.0 && self.statusLabel.text.length == 0) return;
    CGRect f = self.statusLabel.frame;
    f.origin.x = self.button.center.x - f.size.width / 2.0;
    // 优先放按钮上方，空间不够则放下方
    CGFloat above = CGRectGetMinY(self.button.frame) - f.size.height - 6.0;
    if (above >= 4.0) {
        f.origin.y = above;
    } else {
        f.origin.y = CGRectGetMaxY(self.button.frame) + 6.0;
    }
    // 横向夹在屏幕内
    CGRect screen = [UIScreen mainScreen].bounds;
    f.origin.x = MAX(8.0, MIN(screen.size.width - f.size.width - 8.0, f.origin.x));
    self.statusLabel.frame = f;
}

- (void)showStatus:(NSString *)text {
    UILabel *label = self.statusLabel;
    label.text = text;
    [label sizeToFit];
    CGRect f = label.frame;
    f.size.width = MIN(280.0, MAX(120.0, f.size.width + 20.0));
    f.size.height = MAX(32.0, f.size.height + 16.0);
    label.frame = f;
    [self positionStatusLabel];
    label.alpha = 1.0;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideStatus) object:nil];
    [self performSelector:@selector(hideStatus) withObject:nil afterDelay:4.0];
}

- (void)hideStatus {
    [UIView animateWithDuration:0.3 animations:^{
        self.statusLabel.alpha = 0.0;
    }];
}

@end
