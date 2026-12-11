#import "SJHookManager.h"
#import "SJWindowPresenter.h"
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>

static const void *kSJHostKey = &kSJHostKey;
static const NSInteger kSJButtonTag = 0x5A5A17;

/// 弱引用宿主控制器，避免截图浮层销毁后留下悬垂指针。
@interface SJWeakBox : NSObject
@property (nonatomic, weak, nullable) id object;
@end

@implementation SJWeakBox
@end

@interface SJHookManager ()
@property (nonatomic, strong, nullable) UIButton *jigsawButton;
@end

@implementation SJHookManager

+ (instancetype)sharedManager {
    static SJHookManager *manager = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        manager = [[SJHookManager alloc] init];
    });
    return manager;
}

#pragma mark - Button

- (UIButton *)jigsawButton {
    if (_jigsawButton) return _jigsawButton;

    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.tag = kSJButtonTag;
    button.translatesAutoresizingMaskIntoConstraints = YES;
    button.frame = CGRectMake(0, 0, 46, 46);
    button.accessibilityLabel = @"拼图";
    button.accessibilityHint = @"把当前截图和其他截图拼成长图";

    UIImage *icon = [UIImage systemImageNamed:@"rectangle.split.1x2.fill"];
    if (!icon) icon = [UIImage systemImageNamed:@"square.grid.2x2.fill"];
    if (!icon) icon = [UIImage systemImageNamed:@"plus"];

    if (@available(iOS 15.0, *)) {
        UIButtonConfiguration *config = [UIButtonConfiguration filledButtonConfiguration];
        config.image = icon;
        config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        config.baseBackgroundColor = [UIColor colorWithWhite:0.08 alpha:0.66];
        config.baseForegroundColor = [UIColor whiteColor];
        config.contentInsets = NSDirectionalEdgeInsetsMake(11, 11, 11, 11);
        button.configuration = config;
    } else {
        [button setImage:icon forState:UIControlStateNormal];
        button.tintColor = [UIColor whiteColor];
        button.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.66];
        button.imageView.contentMode = UIViewContentModeScaleAspectFit;
    }

    button.layer.cornerRadius = 23.0;
    button.layer.cornerCurve = kCACornerCurveContinuous;
    button.layer.shadowColor = [UIColor blackColor].CGColor;
    button.layer.shadowOpacity = 0.28;
    button.layer.shadowRadius = 8.0;
    button.layer.shadowOffset = CGSizeMake(0, 2);
    button.clipsToBounds = NO;

    [button addTarget:self action:@selector(handleJigsawTap) forControlEvents:UIControlEventTouchUpInside];

    _jigsawButton = button;
    return _jigsawButton;
}

- (void)handleJigsawTap {
    if ([SJWindowPresenter isUsingCustomWindow]) return;
    SJWeakBox *box = objc_getAssociatedObject(self.jigsawButton, kSJHostKey);
    UIViewController *host = box.object;
    UIImage *screenshot = [self screenshotImageFromHost:host];
    [SJWindowPresenter presentFromHost:host initialImage:screenshot];
}

#pragma mark - Attach / detach

- (void)hostDidAppear:(id)host {
    if (![host isKindOfClass:[UIViewController class]]) return;
    UIViewController *controller = (UIViewController *)host;
    UIView *card = controller.view;
    if (!card) return;

    UIButton *button = [self jigsawButton];
    UIView *container = [self containerForCard:card];
    if (!container) return;

    if (button.superview != container) {
        [button removeFromSuperview];
        [container addSubview:button];
    }
    [container bringSubviewToFront:button];

    SJWeakBox *box = objc_getAssociatedObject(button, kSJHostKey);
    if (!box) {
        box = [[SJWeakBox alloc] init];
        objc_setAssociatedObject(button, kSJHostKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    box.object = controller;
    button.hidden = NO;
    [self layoutButtonForHost:controller];
}

- (void)hostDidLayout:(id)host {
    if (![host isKindOfClass:[UIViewController class]]) return;
    UIButton *button = self.jigsawButton;
    SJWeakBox *box = objc_getAssociatedObject(button, kSJHostKey);
    if (box.object != host) return;

    // 系统可能重建截图卡片的视图层级，按钮被摘掉时重新挂载
    if (!button.superview) {
        [self hostDidAppear:host];
        return;
    }
    [self layoutButtonForHost:(UIViewController *)host];
}

- (void)hostWillDisappear:(id)host {
    UIButton *button = self.jigsawButton;
    if (!button.superview) return;
    SJWeakBox *box = objc_getAssociatedObject(button, kSJHostKey);
    if (box.object != host) return;
    box.object = nil;
    [button removeFromSuperview];
}

/// 找一个不会裁剪按钮的祖先视图作为承载容器。
- (UIView *)containerForCard:(UIView *)card {
    UIView *superview = card.superview;
    if (!superview) return card;

    UIView *candidate = nil;
    UIView *cursor = superview;
    NSInteger depth = 0;
    while (cursor && depth < 6) {
        if (!cursor.clipsToBounds) {
            candidate = cursor;
            break;
        }
        cursor = cursor.superview;
        depth++;
    }
    return candidate ?: superview;
}

- (void)layoutButtonForHost:(UIViewController *)host {
    UIButton *button = self.jigsawButton;
    UIView *card = host.view;
    UIView *container = button.superview;
    if (!card || !container) return;

    const CGFloat size = 46.0;
    CGRect cardRect = [container convertRect:card.bounds fromView:card];
    CGFloat containerWidth = CGRectGetWidth(container.bounds);

    UIEdgeInsets safeInsets = UIEdgeInsetsZero;
    if (@available(iOS 11.0, *)) {
        safeInsets = card.safeAreaInsets;
    }

    CGPoint origin = CGPointZero;
    BOOL cardIsContainer = (container == card);
    BOOL nearlyFullscreen = cardRect.size.width >= containerWidth * 0.9;

    if (cardIsContainer) {
        origin = CGPointMake(CGRectGetWidth(card.bounds) - size - 14.0, safeInsets.top + 12.0);
    } else if (nearlyFullscreen) {
        // 全屏编辑态：放在卡片右上角、导航区域下方
        origin = CGPointMake(CGRectGetMaxX(cardRect) - size - 14.0,
                             CGRectGetMinY(cardRect) + safeInsets.top + 54.0);
    } else {
        // 截图浮层缩略图：贴在卡片右侧，垂直居中
        CGFloat x = CGRectGetMaxX(cardRect) + 9.0;
        if (x + size > containerWidth - 6.0) {
            x = CGRectGetMinX(cardRect) - size - 9.0;
        }
        origin = CGPointMake(x, CGRectGetMidY(cardRect) - size / 2.0);
    }

    button.frame = CGRectMake(round(origin.x), round(origin.y), size, size);
}

#pragma mark - Snapshot image

- (nullable UIImage *)screenshotImageFromHost:(UIViewController *)host {
    if (!host) return nil;

    NSArray<NSString *> *keys = @[@"screenshot", @"_screenshot", @"screenshotView", @"image"];
    for (NSString *key in keys) {
        @try {
            id value = [host valueForKey:key];
            UIImage *image = [self imageFromValue:value depth:0];
            if (image) return image;
        } @catch (__unused NSException *exception) {
        }
    }
    return [self largestImageInView:host.view];
}

- (nullable UIImage *)imageFromValue:(id)value depth:(NSInteger)depth {
    if (!value || depth > 3) return nil;
    if ([value isKindOfClass:[UIImage class]]) return (UIImage *)value;
    if ([value isKindOfClass:[UIImageView class]]) {
        UIImage *image = ((UIImageView *)value).image;
        if (image) return image;
        return nil;
    }
    if ([value isKindOfClass:[UIView class]]) {
        return [self largestImageInView:(UIView *)value];
    }
    if ([value respondsToSelector:NSSelectorFromString(@"image")]) {
        @try {
            id image = [value valueForKey:@"image"];
            if ([image isKindOfClass:[UIImage class]]) return (UIImage *)image;
        } @catch (__unused NSException *exception) {
        }
    }
    return nil;
}

- (nullable UIImage *)largestImageInView:(UIView *)root {
    if (!root) return nil;
    UIImage *best = nil;
    CGFloat bestArea = 0.0;
    [self scanView:root depth:0 best:&best bestArea:&bestArea];
    return best;
}

- (void)scanView:(UIView *)view depth:(NSInteger)depth best:(UIImage **)best bestArea:(CGFloat *)bestArea {
    if (!view || depth > 10) return;
    if (view.tag == kSJButtonTag) return;

    if ([view isKindOfClass:[UIImageView class]]) {
        UIImage *image = ((UIImageView *)view).image;
        if (image.size.width > 0.0 && image.size.height > 0.0) {
            CGFloat area = image.size.width * image.size.height;
            if (area > *bestArea) {
                *bestArea = area;
                *best = image;
            }
        }
    }
    for (UIView *subview in view.subviews) {
        [self scanView:subview depth:depth + 1 best:best bestArea:bestArea];
    }
}

@end
