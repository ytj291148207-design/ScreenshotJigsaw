#import "SJOverlayController.h"
#import "SJWindowPresenter.h"

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <unistd.h>

static const NSInteger kSJButtonTag = 0x5A5A17;
static const CGFloat kSJButtonSize = 46.0;
static const NSTimeInterval kSJTickInterval = 0.2;
/// 窗口刚出现时先等一小会儿，避免按钮在截图卡片还没布局好时闪一下。
static const NSTimeInterval kSJAttachGrace = 1.2;

#pragma mark - 日志

/// 依次尝试两个可写路径，方便用户用 Filza 直接把日志发回来。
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

#pragma mark -

@interface SJOverlayController ()
@property (nonatomic, strong, nullable) UIButton *button;
@property (nonatomic, strong, nullable) NSTimer *timer;
@property (nonatomic, weak, nullable) UIWindow *hostWindow;
@property (nonatomic, assign) BOOL panelOpen;
@property (nonatomic, assign) BOOL attachedOnce;
@property (nonatomic, assign) NSTimeInterval windowAppearedAt;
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

- (void)start {
    NSString *process = [NSProcessInfo processInfo].processName ?: @"?";
    SJLog(@"v1.0.1 loaded, process=%@ pid=%d", process, getpid());

    // 只处理截图服务；SpringBoard 里渲染的是远程视图，不在这里加按钮。
    if ([process isEqualToString:@"SpringBoard"]) {
        SJLog(@"skip: SpringBoard");
        return;
    }

    [self startTimer];
}

- (void)startTimer {
    if (self.timer) return;
    __weak typeof(self) weakSelf = self;
    self.timer = [NSTimer timerWithTimeInterval:kSJTickInterval repeats:YES block:^(NSTimer *timer) {
        [weakSelf tick];
    }];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
    [self tick];
}

#pragma mark - 主循环

- (void)tick {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self tick];
        });
        return;
    }

    UIWindow *window = [self screenshotWindow];
    if (!window) {
        self.windowAppearedAt = 0.0;
        [self detachButton];
        return;
    }

    if (self.windowAppearedAt <= 0.0) {
        self.windowAppearedAt = [NSDate timeIntervalSinceReferenceDate];
        SJLog(@"window appeared: %@ %@", NSStringFromClass([window class]), NSStringFromCGSize(window.bounds.size));
    }

    UIView *card = [self previewCardInWindow:window];
    if (!card) {
        card = [self largestImageViewInWindow:window];
    }

    BOOL waited = ([NSDate timeIntervalSinceReferenceDate] - self.windowAppearedAt) > kSJAttachGrace;
    if (!card && !waited) return;

    self.hostWindow = window;
    [self attachButtonToWindow:window];
    [self layoutButtonForCard:card inWindow:window];
}

- (nullable UIWindow *)screenshotWindow {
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

    for (UIWindow *window in [windows reverseObjectEnumerator]) {
        if (window == [SJWindowPresenter panelWindow]) continue;
        if (window.hidden || window.alpha < 0.01) continue;
        if (window.bounds.size.width < 200.0 || window.bounds.size.height < 200.0) continue;
        return window;
    }
    return nil;
}

#pragma mark - 找到截图卡片

/// 截图卡片的类名形如 SSSScreenshotView；注意 SSSScreenshotsView 是容器，
/// 名字里多一个 s，不会被 "ScreenshotView" 匹配到。
- (nullable UIView *)previewCardInWindow:(UIWindow *)window {
    UIView *root = window.rootViewController.view ?: window;
    UIView *best = nil;
    CGFloat bestArea = 0.0;

    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    NSUInteger guard = 0;
    while (stack.count > 0 && guard++ < 5000) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];

        if (SJClassNameContains(view, "ScreenshotView") && view.window == window &&
            !view.hidden && view.alpha > 0.01) {
            CGRect rect = [view convertRect:view.bounds toView:window];
            if (!CGRectIsEmpty(rect) && CGRectIntersectsRect(rect, window.bounds)) {
                CGFloat area = rect.size.width * rect.size.height;
                if (area > bestArea) {
                    bestArea = area;
                    best = view;
                }
            }
        }
        [stack addObjectsFromArray:view.subviews];
    }
    return best;
}

- (nullable UIImageView *)largestImageViewInWindow:(UIWindow *)window {
    UIView *root = window.rootViewController.view ?: window;
    UIImageView *best = nil;
    CGFloat bestArea = 0.0;

    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    NSUInteger guard = 0;
    while (stack.count > 0 && guard++ < 5000) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];

        if ([view isKindOfClass:[UIImageView class]] && view.tag != kSJButtonTag &&
            !view.hidden && view.alpha > 0.01) {
            UIImageView *imageView = (UIImageView *)view;
            CGRect rect = [view convertRect:view.bounds toView:window];
            CGFloat area = rect.size.width * rect.size.height;
            if (imageView.image && area >= 60.0 * 60.0 && area > bestArea &&
                CGRectIntersectsRect(rect, window.bounds)) {
                bestArea = area;
                best = imageView;
            }
        }
        [stack addObjectsFromArray:view.subviews];
    }
    return best;
}

#pragma mark - 按钮

- (UIButton *)button {
    if (_button) return _button;

    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.tag = kSJButtonTag;
    button.translatesAutoresizingMaskIntoConstraints = YES;
    button.frame = CGRectMake(0, 0, kSJButtonSize, kSJButtonSize);
    button.accessibilityLabel = @"拼图";
    button.accessibilityHint = @"把当前截图和其他截图拼成长图";

    UIImage *icon = [UIImage systemImageNamed:@"rectangle.split.1x2.fill"];
    if (!icon) icon = [UIImage systemImageNamed:@"square.grid.2x2.fill"];
    if (!icon) icon = [UIImage systemImageNamed:@"plus"];

    UIButtonConfiguration *config = [UIButtonConfiguration filledButtonConfiguration];
    config.image = icon;
    config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    config.baseBackgroundColor = [UIColor colorWithWhite:0.08 alpha:0.72];
    config.baseForegroundColor = [UIColor whiteColor];
    config.contentInsets = NSDirectionalEdgeInsetsMake(11, 11, 11, 11);
    button.configuration = config;

    button.layer.cornerRadius = kSJButtonSize / 2.0;
    button.layer.cornerCurve = kCACornerCurveContinuous;
    button.layer.shadowColor = [UIColor blackColor].CGColor;
    button.layer.shadowOpacity = 0.3;
    button.layer.shadowRadius = 8.0;
    button.layer.shadowOffset = CGSizeMake(0, 2);
    button.clipsToBounds = NO;

    [button addTarget:self action:@selector(handleTap) forControlEvents:UIControlEventTouchUpInside];

    _button = button;
    return _button;
}

- (void)attachButtonToWindow:(UIWindow *)window {
    UIButton *button = self.button;
    if (button.superview != window) {
        [button removeFromSuperview];
        [window addSubview:button];
    }
    [window bringSubviewToFront:button];
    button.hidden = NO;

    if (!self.attachedOnce) {
        self.attachedOnce = YES;
        SJLog(@"button attached");
    }
}

- (void)detachButton {
    if (!self.button.superview) return;
    [self.button removeFromSuperview];
    self.attachedOnce = NO;
    self.windowAppearedAt = 0.0;
}

- (void)layoutButtonForCard:(nullable UIView *)card inWindow:(UIWindow *)window {
    UIButton *button = self.button;
    const CGFloat width = window.bounds.size.width;
    const CGFloat height = window.bounds.size.height;
    UIEdgeInsets safe = window.safeAreaInsets;

    CGRect cardRect = CGRectNull;
    if (card && card.window == window) {
        cardRect = [card convertRect:card.bounds toView:window];
    }

    CGPoint origin = CGPointZero;
    if (CGRectIsNull(cardRect) || CGRectIsEmpty(cardRect)) {
        // 找不到卡片就贴在右侧垂直居中，至少保证能用
        origin = CGPointMake(width - kSJButtonSize - 16.0, height / 2.0 - kSJButtonSize / 2.0);
    } else {
        BOOL fullscreen = (cardRect.size.width >= width * 0.72 && cardRect.size.height >= height * 0.72);
        if (fullscreen) {
            // 全屏编辑态：右侧垂直居中，避开顶部工具栏和底部工具条
            origin = CGPointMake(width - kSJButtonSize - 14.0, CGRectGetMidY(cardRect) - kSJButtonSize / 2.0);
        } else {
            // 缩略图态：贴卡片右侧，垂直居中
            CGFloat x = CGRectGetMaxX(cardRect) + 10.0;
            CGFloat y = CGRectGetMidY(cardRect) - kSJButtonSize / 2.0;
            if (x + kSJButtonSize > width - 8.0) {
                x = CGRectGetMinX(cardRect) - kSJButtonSize - 10.0;
                if (x < 8.0) {
                    x = CGRectGetMidX(cardRect) - kSJButtonSize / 2.0;
                    y = CGRectGetMinY(cardRect) - kSJButtonSize - 10.0;
                    if (y < safe.top + 6.0) {
                        y = CGRectGetMaxY(cardRect) + 10.0;
                    }
                }
            }
            origin = CGPointMake(x, y);
        }
    }

    CGFloat minY = safe.top + 6.0;
    CGFloat maxY = height - safe.bottom - kSJButtonSize - 6.0;
    origin.y = MAX(minY, MIN(origin.y, MAX(minY, maxY)));
    origin.x = MAX(8.0, MIN(origin.x, width - kSJButtonSize - 8.0));

    button.frame = CGRectMake(round(origin.x), round(origin.y), kSJButtonSize, kSJButtonSize);
}

#pragma mark - 点击

- (void)handleTap {
    if (self.panelOpen || [SJWindowPresenter isUsingCustomWindow]) return;

    UIViewController *host = self.hostWindow.rootViewController;
    UIImage *image = [self currentScreenshotImage];
    SJLog(@"tap: host=%@ image=%@", NSStringFromClass([host class]),
          image ? NSStringFromCGSize(image.size) : @"nil");

    self.panelOpen = YES;
    [self setSystemDismissPaused:YES];

    __weak typeof(self) weakSelf = self;
    [SJWindowPresenter presentFromHost:host initialImage:image onDismiss:^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.panelOpen = NO;
        [strongSelf setSystemDismissPaused:NO];
    }];
}

#pragma mark - 取当前截图

- (nullable UIViewController *)screenshotsViewControllerIn:(nullable UIViewController *)controller depth:(NSInteger)depth {
    if (!controller || depth > 8) return nil;

    const char *name = object_getClassName(controller);
    if (name) {
        BOOL exact = strstr(name, "SSSScreenshotsViewController") != NULL;
        BOOL fuzzy = strstr(name, "Screenshot") != NULL && strstr(name, "ViewController") != NULL;
        if (exact || fuzzy) return controller;
    }
    for (UIViewController *child in controller.childViewControllers) {
        UIViewController *found = [self screenshotsViewControllerIn:child depth:depth + 1];
        if (found) return found;
    }
    return [self screenshotsViewControllerIn:controller.presentedViewController depth:depth + 1];
}

- (nullable UIImage *)currentScreenshotImage {
    UIViewController *controller = [self screenshotsViewControllerIn:self.hostWindow.rootViewController depth:0];
    if (controller) {
        id screenshot = nil;
        @try {
            screenshot = [controller valueForKey:@"currentScreenshot"];
        } @catch (__unused NSException *exception) {
        }
        if (!screenshot) {
            @try {
                screenshot = [[controller valueForKey:@"visibleScreenshots"] firstObject];
            } @catch (__unused NSException *exception) {
            }
        }
        for (NSString *key in @[@"backingImage", @"image"]) {
            @try {
                id value = [screenshot valueForKey:key];
                if ([value isKindOfClass:[UIImage class]]) return (UIImage *)value;
            } @catch (__unused NSException *exception) {
            }
        }
    }
    return [self largestImageViewInWindow:self.hostWindow].image;
}

#pragma mark - 防止截图浮层自动消失

/// 截图服务有个 6 秒无操作自动 dismiss 的计时器，面板打开时把它按住，
/// 否则面板会跟着一起被销毁。
- (void)setSystemDismissPaused:(BOOL)paused {
    UIViewController *ditto = [self dittoRootController:self.hostWindow.rootViewController depth:0];
    if (!ditto) {
        SJLog(@"dismiss timer: ditto root not found");
        return;
    }
    @try {
        id timer = [ditto valueForKey:@"_dismissTimer"];
        if (!timer) timer = [ditto valueForKey:@"dismissTimer"];
        if (!timer) {
            SJLog(@"dismiss timer: not found");
            return;
        }
        [timer setValue:@(paused) forKey:@"showingSharingUI"];
        SJLog(@"dismiss timer paused=%d", paused);
    } @catch (NSException *exception) {
        SJLog(@"dismiss timer failed: %@", exception.reason);
    }
}

- (nullable UIViewController *)dittoRootController:(nullable UIViewController *)controller depth:(NSInteger)depth {
    if (!controller || depth > 8) return nil;
    if (SJClassNameContains(controller, "DittoRoot")) return controller;

    for (UIViewController *child in controller.childViewControllers) {
        UIViewController *found = [self dittoRootController:child depth:depth + 1];
        if (found) return found;
    }
    return [self dittoRootController:controller.presentedViewController depth:depth + 1];
}

@end
