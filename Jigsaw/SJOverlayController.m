#import "SJOverlayController.h"
#import "SJWindowPresenter.h"

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <unistd.h>

static const NSInteger kSJButtonTag = 0x5A5A17;
static const CGFloat kSJButtonSize = 46.0;
static const NSTimeInterval kSJTickInterval = 0.15;
/// 截图之后持续观察多久（截图 UI 有出现动画，偶尔还会被重新布局）。
static const NSTimeInterval kSJActiveDuration = 14.0;
/// 这么久还没找到截图 UI，就把按钮放到固定的左下角位置，至少保证能用。
static const NSTimeInterval kSJFallbackAfter = 1.6;

#pragma mark - 日志

static NSString *SJLogPath(void) {
    static NSString *path = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSArray<NSString *> *candidates = @[
            @"/var/mobile/Library/Logs/ScreenshotJigsaw.log",
            @"/tmp/ScreenshotJigsaw.log"
        ];
        NSFileManager *manager = [NSFileManager defaultManager];
        for (NSString *candidate in candidates) {
            NSString *directory = [candidate stringByDeletingLastPathComponent];
            [manager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:NULL];
            if (![manager fileExistsAtPath:candidate]) {
                [manager createFileAtPath:candidate contents:nil attributes:nil];
            }
            if ([manager isWritableFileAtPath:candidate]) {
                path = candidate;
                break;
            }
        }
    });
    return path;
}

static void SJLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    NSLog(@"[ScreenshotJigsaw] %@", message);

    NSString *path = SJLogPath();
    if (!path) return;

    NSFileManager *manager = [NSFileManager defaultManager];
    NSDictionary *attributes = [manager attributesOfItemAtPath:path error:NULL];
    if ([attributes fileSize] > 200 * 1024) {
        [manager removeItemAtPath:path error:NULL];
    }

    NSData *data = [[message stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!handle) {
        [manager createFileAtPath:path contents:data attributes:nil];
        return;
    }
    @try {
        [handle seekToEndOfFile];
        [handle writeData:data];
        [handle closeFile];
    } @catch (__unused NSException *exception) {
    }
}

static BOOL SJClassNameContains(id object, const char *needle) {
    const char *name = object_getClassName(object);
    return name != NULL && strstr(name, needle) != NULL;
}

static UIWindowScene *SJActiveWindowScene(void) {
    if (@available(iOS 13.0, *)) {
        UIWindowScene *fallback = nil;
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *windowScene = (UIWindowScene *)scene;
            if (scene.activationState == UISceneActivationStateForegroundActive) return windowScene;
            if (!fallback) fallback = windowScene;
        }
        return fallback;
    }
    return nil;
}

#pragma mark - 触摸穿透的浮层窗口

/// 全屏透明窗口，只有按钮自己接收触摸，其余位置交给下层窗口。
@interface SJTouchWindow : UIWindow
@end

@implementation SJTouchWindow

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit == self) return nil;
    if (hit == self.rootViewController.view) return nil;
    return hit;
}

@end

#pragma mark -

@interface SJOverlayController ()
@property (nonatomic, strong, nullable) SJTouchWindow *overlayWindow;
@property (nonatomic, strong, nullable) UIButton *button;
@property (nonatomic, strong, nullable) NSTimer *timer;
@property (nonatomic, strong, nullable) NSTimer *watchTimer;
@property (nonatomic, assign) NSTimeInterval activeSince;
@property (nonatomic, assign) NSTimeInterval activeUntil;
@property (nonatomic, assign) BOOL noticeShown;
@property (nonatomic, assign) BOOL panelOpen;
@end

@implementation SJOverlayController

+ (instancetype)sharedController {
    static SJOverlayController *controller = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        controller = [[SJOverlayController alloc] init];
    });
    return controller;
}

#pragma mark - 启动

- (void)start {
    NSString *process = [NSProcessInfo processInfo].processName ?: @"?";
    SJLog(@"v1.1.0 loaded, process=%@ pid=%d", process, getpid());

    // 只在 SpringBoard 里做 UI：这里的窗口一定会被渲染到屏幕上。
    if (![process isEqualToString:@"SpringBoard"]) {
        SJLog(@"skip UI: not SpringBoard");
        return;
    }

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onScreenshotNotification:)
                                                 name:UIApplicationUserDidTakeScreenshotNotification
                                               object:nil];
    SJLog(@"watching: UIApplicationUserDidTakeScreenshotNotification");

    // 第三重兜底：如果通知和 hook 都没命中，至少还能靠窗口类名发现截图界面。
    __weak typeof(self) weakSelf = self;
    self.watchTimer = [NSTimer timerWithTimeInterval:2.0 repeats:YES block:^(NSTimer *timer) {
        [weakSelf watchTick];
    }];
    [[NSRunLoop mainRunLoop] addTimer:self.watchTimer forMode:NSRunLoopCommonModes];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf showBootNoticeIfNeeded];
    });
}

- (void)watchTick {
    if (![NSThread isMainThread]) return;
    for (UIWindow *window in [self allWindows]) {
        if (window == self.overlayWindow) continue;
        if (window.hidden || window.alpha < 0.01) continue;
        if (SJClassNameContains(window, "Screenshot") || SJClassNameContains(window, "Ditto")) {
            if (!self.timer) SJLog(@"watch: found screenshot window %s", object_getClassName(window));
            [self triggerScreenshot];
            return;
        }
    }
}

#pragma mark - 截图事件

- (void)onScreenshotNotification:(NSNotification *)notification {
    SJLog(@"screenshot notification");
    [self triggerScreenshot];
}

- (void)scanForScreenshotUI {
    if (![NSThread isMainThread]) return;
    if (self.panelOpen) return;
    if (self.timer) return;

    UIView *chrome = [self locateScreenshotChrome];
    if (!chrome) return;

    SJLog(@"window change: found chrome %s", object_getClassName(chrome));
    [self triggerScreenshot];
}

- (void)triggerScreenshot {
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (self.activeUntil <= now) {
        self.activeSince = now;
    }
    self.activeUntil = now + kSJActiveDuration;
    [self startTimer];
    [self tick];
}

- (void)startTimer {
    if (self.timer) return;
    __weak typeof(self) weakSelf = self;
    self.timer = [NSTimer timerWithTimeInterval:kSJTickInterval repeats:YES block:^(NSTimer *timer) {
        [weakSelf tick];
    }];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
}

- (void)stopTimer {
    [self.timer invalidate];
    self.timer = nil;
}

#pragma mark - 主循环

- (void)tick {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self tick];
        });
        return;
    }

    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now >= self.activeUntil) {
        [self stopTimer];
        [self hideButton];
        return;
    }

    if (self.panelOpen) return;

    UIView *chrome = [self locateScreenshotChrome];
    if (chrome) {
        [self placeButtonBesideChrome:chrome];
        return;
    }

    if (now - self.activeSince >= kSJFallbackAfter) {
        [self placeButtonAtFallback];
    }
}

#pragma mark - 窗口

- (nullable SJTouchWindow *)ensureOverlayWindow {
    if (self.overlayWindow) return self.overlayWindow;

    SJTouchWindow *window = nil;
    if (@available(iOS 13.0, *)) {
        UIWindowScene *scene = SJActiveWindowScene();
        if (scene) {
            window = [[SJTouchWindow alloc] initWithWindowScene:scene];
        }
    }
    if (!window) {
        window = [[SJTouchWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    }

    window.windowLevel = 999000.0;
    window.backgroundColor = [UIColor clearColor];
    window.opaque = NO;

    UIViewController *root = [[UIViewController alloc] init];
    root.view.backgroundColor = [UIColor clearColor];
    window.rootViewController = root;
    window.hidden = NO;

    self.overlayWindow = window;
    SJLog(@"overlay window ready: %@ level=%.0f",
          NSStringFromCGRect(window.frame), window.windowLevel);
    return window;
}

- (NSArray<UIWindow *> *)allWindows {
    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            [windows addObjectsFromArray:((UIWindowScene *)scene).windows];
        }
    }
    if (windows.count == 0) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        [windows addObjectsFromArray:[UIApplication sharedApplication].windows];
#pragma clang diagnostic pop
    }
    return windows;
}

#pragma mark - 找到截图界面

- (BOOL)isScreenshotChrome:(UIView *)view screenArea:(CGFloat)screenArea {
    if (view.hidden || view.alpha < 0.01) return NO;
    if (view.tag == kSJButtonTag) return NO;

    const char *name = object_getClassName(view);
    if (!name) return NO;

    BOOL matched = NO;
    if (strstr(name, "SSSScreenshot")) matched = YES;
    else if (strstr(name, "ScreenshotChrome")) matched = YES;
    else if (strstr(name, "ScreenshotWindow")) matched = YES;
    else if (strstr(name, "DittoRemoteAlert")) matched = YES;
    else if (strstr(name, "ScreenshotView")) matched = YES;

    if (!matched) return NO;

    CGFloat area = view.bounds.size.width * view.bounds.size.height;
    if (area < 40.0 * 40.0) return NO;
    if (area > screenArea * 1.25) return NO;
    return YES;
}

- (nullable UIView *)bestChromeInView:(UIView *)root screenArea:(CGFloat)screenArea {
    UIView *best = nil;
    CGFloat bestArea = 0.0;

    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    NSUInteger guard = 0;
    while (stack.count > 0 && guard++ < 6000) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];

        if (view != root && [self isScreenshotChrome:view screenArea:screenArea]) {
            CGFloat area = view.bounds.size.width * view.bounds.size.height;
            if (area > bestArea) {
                bestArea = area;
                best = view;
            }
        }
        if (view.subviews.count > 0) {
            [stack addObjectsFromArray:view.subviews];
        }
    }
    return best;
}

- (nullable UIView *)locateScreenshotChrome {
    CGSize screen = [UIScreen mainScreen].bounds.size;
    CGFloat screenArea = screen.width * screen.height;
    UIView *best = nil;
    CGFloat bestArea = 0.0;

    for (UIWindow *window in [self allWindows]) {
        if (window == self.overlayWindow) continue;
        if (window.hidden || window.alpha < 0.01) continue;
        if (window.bounds.size.width < 100.0 || window.bounds.size.height < 100.0) continue;

        UIView *candidate = [self bestChromeInView:window screenArea:screenArea];
        if (!candidate) continue;

        CGFloat area = candidate.bounds.size.width * candidate.bounds.size.height;
        if (area > bestArea) {
            bestArea = area;
            best = candidate;
        }
    }
    return best;
}

#pragma mark - 摆放按钮

- (void)placeButtonBesideChrome:(UIView *)chrome {
    [self ensureOverlayWindow];
    UIWindow *window = [self displayWindow];
    if (!window || !chrome.window) return;

    CGRect rectInWindow = [chrome convertRect:chrome.bounds toView:chrome.window];
    CGRect rect = [window convertRect:rectInWindow fromWindow:chrome.window];
    if (CGRectIsEmpty(rect)) return;

    CGFloat width = CGRectGetWidth(window.bounds);
    CGFloat height = CGRectGetHeight(window.bounds);

    BOOL fullscreen = (rect.size.width >= width * 0.7 && rect.size.height >= height * 0.7);

    CGPoint origin = CGPointZero;
    if (fullscreen) {
        origin = CGPointMake(width - kSJButtonSize - 14.0, CGRectGetMidY(rect) - kSJButtonSize / 2.0);
    } else {
        CGFloat x = CGRectGetMaxX(rect) + 10.0;
        CGFloat y = CGRectGetMidY(rect) - kSJButtonSize / 2.0;
        if (x + kSJButtonSize > width - 8.0) {
            x = CGRectGetMinX(rect) - kSJButtonSize - 10.0;
        }
        if (x < 8.0) {
            x = CGRectGetMidX(rect) - kSJButtonSize / 2.0;
            y = CGRectGetMinY(rect) - kSJButtonSize - 10.0;
            if (y < 60.0) {
                y = CGRectGetMaxY(rect) + 10.0;
            }
        }
        origin = CGPointMake(x, y);
    }

    [self placeButtonAt:origin];
}

- (void)placeButtonAtFallback {
    [self ensureOverlayWindow];
    UIWindow *window = [self displayWindow];
    if (!window) return;

    CGFloat width = CGRectGetWidth(window.bounds);
    CGFloat height = CGRectGetHeight(window.bounds);
    UIEdgeInsets safe = window.safeAreaInsets;
    CGFloat bottom = MAX(safe.bottom, 24.0);

    // 截图缩略图固定在左下角，约屏幕宽度的 26%，按钮放在它正上方。
    CGFloat thumb = width * 0.26;
    CGFloat y = height - bottom - thumb - 10.0 - kSJButtonSize;

    [self placeButtonAt:CGPointMake(16.0, y)];
}

- (nullable UIWindow *)topmostSystemWindow {
    CGSize screen = [UIScreen mainScreen].bounds.size;
    UIWindow *best = nil;
    for (UIWindow *window in [self allWindows]) {
        if (window == self.overlayWindow) continue;
        if (window.hidden || window.alpha < 0.01) continue;
        // 只要接近全屏的窗口，坐标系才和屏幕一致，按钮位置才不会偏。
        CGFloat minSide = MIN(screen.width, screen.height);
        if (MIN(window.bounds.size.width, window.bounds.size.height) < minSide * 0.9) continue;
        if (!best || window.windowLevel > best.windowLevel) best = window;
    }
    return best;
}

/// 按钮最终挂在哪。优先用 SpringBoard 自己的顶层窗口——它一定在屏幕上、
/// 一定盖在所有 App 之上；自建窗口只在极端情况下兜底。
- (nullable UIWindow *)displayWindow {
    UIWindow *system = [self topmostSystemWindow];
    if (system) return system;
    return [self ensureOverlayWindow];
}

- (void)placeButtonAt:(CGPoint)origin {
    UIWindow *window = [self displayWindow];
    if (!window) {
        SJLog(@"place skipped: no window");
        return;
    }

    CGFloat width = CGRectGetWidth(window.bounds);
    CGFloat height = CGRectGetHeight(window.bounds);

    origin.x = MAX(8.0, MIN(origin.x, width - kSJButtonSize - 8.0));
    origin.y = MAX(60.0, MIN(origin.y, height - kSJButtonSize - 40.0));

    UIButton *button = self.button;
    if (button.superview != window) {
        [button removeFromSuperview];
        [window addSubview:button];
        SJLog(@"button attached to %s", object_getClassName(window));
    }
    [window bringSubviewToFront:button];

    CGRect frame = CGRectMake(round(origin.x), round(origin.y), kSJButtonSize, kSJButtonSize);
    if (!CGRectEqualToRect(button.frame, frame)) {
        button.frame = frame;
    }
    button.hidden = NO;
}

- (void)hideButton {
    self.button.hidden = YES;
    [self.button removeFromSuperview];
}

#pragma mark - 按钮

- (UIButton *)button {
    if (_button) return _button;

    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.tag = kSJButtonTag;
    button.translatesAutoresizingMaskIntoConstraints = YES;
    button.frame = CGRectMake(0, 0, kSJButtonSize, kSJButtonSize);
    button.accessibilityLabel = @"拼图";
    button.accessibilityHint = @"把截图拼成长图";

    UIImage *icon = [UIImage systemImageNamed:@"rectangle.split.1x2.fill"];
    if (!icon) icon = [UIImage systemImageNamed:@"square.grid.2x2.fill"];
    if (!icon) icon = [UIImage systemImageNamed:@"plus"];

    if (@available(iOS 15.0, *)) {
        UIButtonConfiguration *config = [UIButtonConfiguration filledButtonConfiguration];
        config.image = icon;
        config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        config.baseBackgroundColor = [UIColor colorWithWhite:0.06 alpha:0.78];
        config.baseForegroundColor = [UIColor whiteColor];
        config.contentInsets = NSDirectionalEdgeInsetsMake(11, 11, 11, 11);
        button.configuration = config;
    } else {
        [button setImage:icon forState:UIControlStateNormal];
        button.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.78];
        button.tintColor = [UIColor whiteColor];
    }

    button.layer.cornerRadius = kSJButtonSize / 2.0;
    button.layer.cornerCurve = kCACornerCurveContinuous;
    button.layer.shadowColor = [UIColor blackColor].CGColor;
    button.layer.shadowOpacity = 0.35;
    button.layer.shadowRadius = 8.0;
    button.layer.shadowOffset = CGSizeMake(0, 2);
    button.clipsToBounds = NO;

    [button addTarget:self action:@selector(handleTap) forControlEvents:UIControlEventTouchUpInside];

    button.hidden = YES;
    _button = button;
    return _button;
}

- (void)handleTap {
    if (self.panelOpen) return;
    SJLog(@"button tapped");
    self.panelOpen = YES;

    // 面板自己带窗口，这里的 host 只做兜底，绝不能用 SpringBoard 的
    // 根控制器去 present，否则会把主界面顶掉。
    UIViewController *host = [self ensureOverlayWindow].rootViewController;
    if (!host) {
        SJLog(@"tap: no host controller");
        self.panelOpen = NO;
        return;
    }

    __weak typeof(self) weakSelf = self;
    [SJWindowPresenter presentFromHost:host
                          initialImage:nil
                             onDismiss:^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.panelOpen = NO;
        // 面板关掉时截图卡片可能已经不在了，只有确实还在才重新挂按钮。
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *chrome = [strongSelf locateScreenshotChrome];
            if (!chrome) {
                [strongSelf hideButton];
                return;
            }
            strongSelf.activeSince = [NSDate timeIntervalSinceReferenceDate];
            strongSelf.activeUntil = strongSelf.activeSince + 6.0;
            [strongSelf startTimer];
            [strongSelf placeButtonBesideChrome:chrome];
        });
    }];
}

#pragma mark - 加载提示（区分「没装上」和「位置不对」）

- (BOOL)shouldShowBootNotice {
    NSString *marker = @"/var/mobile/Library/Preferences/com.screenshot.jigsaw.notice-1.1.0";
    NSFileManager *manager = [NSFileManager defaultManager];
    if ([manager fileExistsAtPath:marker]) return NO;
    [manager createDirectoryAtPath:[marker stringByDeletingLastPathComponent]
       withIntermediateDirectories:YES
                        attributes:nil
                             error:NULL];
    [manager createFileAtPath:marker contents:[NSData data] attributes:nil];
    return YES;
}

- (void)showBootNoticeIfNeeded {
    if (self.noticeShown) return;
    self.noticeShown = YES;
    if (![self shouldShowBootNotice]) return;

    [self ensureOverlayWindow];
    UIWindow *window = [self displayWindow];
    if (!window) return;

    UILabel *label = [[UILabel alloc] init];
    label.text = @"拼图插件已加载 · 截图后看左下角";
    label.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    label.textColor = [UIColor whiteColor];
    label.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.82];
    label.textAlignment = NSTextAlignmentCenter;
    label.layer.cornerRadius = 15.0;
    label.layer.cornerCurve = kCACornerCurveContinuous;
    label.clipsToBounds = YES;
    label.alpha = 0.0;
    label.tag = 0x5A5A18;

    [label sizeToFit];
    CGFloat labelWidth = label.frame.size.width + 28.0;
    CGFloat width = CGRectGetWidth(window.bounds);
    CGRect frame = CGRectMake((width - labelWidth) / 2.0, 60.0, labelWidth, 30.0);
    label.frame = frame;
    [window addSubview:label];

    [UIView animateWithDuration:0.25 animations:^{
        label.alpha = 1.0;
    } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.4 delay:2.6 options:0 animations:^{
            label.alpha = 0.0;
        } completion:^(BOOL finished2) {
            [label removeFromSuperview];
        }];
    }];

    SJLog(@"boot notice shown");
}

@end
