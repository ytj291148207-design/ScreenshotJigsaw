#import "SJOverlayController.h"
#import "SJWindowPresenter.h"

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <unistd.h>

static const NSInteger kSJButtonTag = 0x5A5A17;
static const CGFloat kSJButtonSize = 46.0;
static const NSTimeInterval kSJTickInterval = 0.2;
/// 宿主刚出现时先等一小会儿，避免按钮在截图卡片还没布局好时闪一下。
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
@property (nonatomic, weak, nullable) UIViewController *host;
@property (nonatomic, assign) BOOL panelOpen;
@property (nonatomic, assign) BOOL toastShown;
@property (nonatomic, assign) BOOL attachedOnce;
@property (nonatomic, assign) NSTimeInterval hostAppearedAt;
@property (nonatomic, weak, nullable) id dismissTimer;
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
    SJLog(@"v1.0.2 loaded, process=%@ pid=%d", process, getpid());

    // 截图界面在 ScreenshotServicesService 里，SpringBoard 只是远程显示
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
}

#pragma mark - 宿主判断

- (BOOL)isScreenshotHost:(UIViewController *)controller {
    const char *name = object_getClassName(controller);
    if (!name) return NO;

    if (strstr(name, "DittoRemoteAlert")) return YES;
    if (strstr(name, "Screenshot") && strstr(name, "ViewController")) return YES;
    if (strstr(name, "ScreenshotsView")) return YES;
    return NO;
}

- (void)considerHost:(id)object {
    if (![object isKindOfClass:[UIViewController class]]) return;
    UIViewController *controller = (UIViewController *)object;
    if (![self isScreenshotHost:controller]) return;
    if (!controller.view) return;

    // 已经有可用宿主时不再替换，避免内外两层控制器来回抢占
    if (self.host && self.host != controller && self.host.view.superview) return;

    BOOL isNewHost = (self.host != controller);
    self.host = controller;
    if (isNewHost || self.hostAppearedAt <= 0.0) {
        self.hostAppearedAt = [NSDate timeIntervalSinceReferenceDate];
        SJLog(@"host: %s view=%.0fx%.0f window=%@",
              object_getClassName(controller),
              controller.view.bounds.size.width,
              controller.view.bounds.size.height,
              controller.view.window ? NSStringFromClass([controller.view.window class]) : @"nil");
    }

    [self attachButtonToView:controller.view];
    [self layoutForHost:controller];
}

- (void)hostWillDisappear:(id)object {
    if (self.host != object) return;
    [self detachButton];
}

#pragma mark - 主循环

- (void)tick {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self tick];
        });
        return;
    }

    UIViewController *host = self.host;
    if (host) {
        [self layoutForHost:host];
        return;
    }

    // 兜底：极少数版本可能是普通 App 形态，带窗口
    [self fallbackWindowTick];
}

#pragma mark - 视图层级

- (UIView *)contentView {
    UIViewController *host = self.host;
    return host.view;
}

- (void)attachButtonToView:(UIView *)view {
    if (!view) return;
    UIButton *button = self.button;
    if (button.superview != view) {
        [button removeFromSuperview];
        [view addSubview:button];
    }
    [view bringSubviewToFront:button];

    if (!self.attachedOnce) {
        self.attachedOnce = YES;
        SJLog(@"button attached to %s", object_getClassName(view));
    }
}

- (void)detachButton {
    if (!self.button.superview) return;
    [self.button removeFromSuperview];
    self.attachedOnce = NO;
    self.hostAppearedAt = 0.0;
}

#pragma mark - 找到截图卡片

/// 截图卡片的类名形如 SSSScreenshotView；注意 SSSScreenshotsView 是容器，
/// 名字里多一个 s，不会被 "ScreenshotView" 匹配到。
- (nullable UIView *)previewCardInView:(UIView *)root {
    UIView *best = nil;
    CGFloat bestArea = 0.0;

    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    NSUInteger guard = 0;
    while (stack.count > 0 && guard++ < 5000) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];

        if (SJClassNameContains(view, "ScreenshotView") && !view.hidden && view.alpha > 0.01) {
            CGRect rect = [view convertRect:view.bounds toView:root];
            if (!CGRectIsEmpty(rect) && CGRectIntersectsRect(rect, root.bounds)) {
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

- (nullable UIImageView *)largestImageViewInView:(UIView *)root {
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
            CGRect rect = [view convertRect:view.bounds toView:root];
            CGFloat area = rect.size.width * rect.size.height;
            if (imageView.image && area >= 60.0 * 60.0 && area > bestArea &&
                CGRectIntersectsRect(rect, root.bounds)) {
                bestArea = area;
                best = imageView;
            }
        }
        [stack addObjectsFromArray:view.subviews];
    }
    return best;
}

#pragma mark - 布局

- (void)layoutForHost:(UIViewController *)host {
    UIView *container = host.view;
    if (!container || self.button.superview != container) return;

    UIView *card = [self previewCardInView:container];
    BOOL waited = ([NSDate timeIntervalSinceReferenceDate] - self.hostAppearedAt) > kSJAttachGrace;

    // 卡片还没出现时先不挪动按钮，等界面稳定再贴过去
    if (!card && !waited) return;

    [self layoutButtonForCard:card inView:container];
}

- (void)layoutButtonForCard:(nullable UIView *)card inView:(UIView *)container {
    UIButton *button = self.button;
    const CGFloat width = CGRectGetWidth(container.bounds);
    const CGFloat height = CGRectGetHeight(container.bounds);
    UIEdgeInsets safe = UIEdgeInsetsZero;
    if (@available(iOS 11.0, *)) {
        safe = container.safeAreaInsets;
    }

    CGRect cardRect = CGRectNull;
    if (card) {
        cardRect = [card convertRect:card.bounds toView:container];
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
    button.hidden = NO;
    [self showToastIfNeededInView:container];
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

    button.hidden = YES;
    _button = button;
    return _button;
}

/// 首次挂上时弹一个很短的提示，用来区分「插件没加载」和「按钮位置不对」。
- (void)showToastIfNeededInView:(UIView *)view {
    if (self.toastShown) return;
    self.toastShown = YES;

    UILabel *label = [[UILabel alloc] init];
    label.text = @"拼图 v1.0.2";
    label.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    label.textColor = [UIColor whiteColor];
    label.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];
    label.textAlignment = NSTextAlignmentCenter;
    label.layer.cornerRadius = 11.0;
    label.layer.cornerCurve = kCACornerCurveContinuous;
    label.clipsToBounds = YES;
    label.alpha = 0.0;

    [label sizeToFit];
    CGFloat width = label.frame.size.width + 22.0;
    CGFloat top = 8.0;
    if (@available(iOS 11.0, *)) {
        top += view.safeAreaInsets.top;
    }
    label.frame = CGRectMake((CGRectGetWidth(view.bounds) - width) / 2.0, top, width, 22.0);
    label.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [view addSubview:label];

    [UIView animateWithDuration:0.2 animations:^{
        label.alpha = 1.0;
    } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.3 delay:1.2 options:0 animations:^{
            label.alpha = 0.0;
        } completion:^(BOOL finished2) {
            [label removeFromSuperview];
        }];
    }];
}

#pragma mark - 点击

- (void)handleTap {
    if (self.panelOpen || [SJWindowPresenter isUsingCustomWindow]) return;

    UIViewController *host = self.host;
    if (!host) return;

    UIImage *image = [self currentScreenshotImage];
    SJLog(@"tap: host=%s image=%@", object_getClassName(host),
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
    UIViewController *controller = [self screenshotsViewControllerIn:self.host depth:0];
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
    return [self largestImageViewInView:self.host.view].image;
}

#pragma mark - 防止截图浮层自动消失

/// 截图服务有个 6 秒无操作自动 dismiss 的计时器，面板打开时把它按住，
/// 否则面板会跟着一起被销毁。
- (void)setSystemDismissPaused:(BOOL)paused {
    id timer = self.dismissTimer;
    if (!timer) {
        UIViewController *ditto = [self dittoRootController:self.host depth:0];
        if (!ditto) {
            SJLog(@"dismiss timer: ditto root not found");
            return;
        }
        @try {
            timer = [ditto valueForKey:@"_dismissTimer"];
            if (!timer) timer = [ditto valueForKey:@"dismissTimer"];
        } @catch (__unused NSException *exception) {
        }
        if (!timer) {
            SJLog(@"dismiss timer: not found");
            return;
        }
        self.dismissTimer = timer;
    }
    @try {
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

#pragma mark - 兜底：普通 App 形态

- (void)fallbackWindowTick {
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

        UIView *card = [self previewCardInView:window];
        if (!card) continue;

        UIButton *button = self.button;
        if (button.superview != window) {
            [button removeFromSuperview];
            [window addSubview:button];
        }
        [window bringSubviewToFront:button];
        button.hidden = NO;
        [self layoutButtonForCard:card inView:window];
        return;
    }
}

@end
