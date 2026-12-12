#import "SJWindowPresenter.h"
#import "SJEditorViewController.h"

static UIWindow *SJPanelWindow = nil;
static UINavigationController *SJPanelNavigation = nil;
static void (^SJPanelDismissHandler)(void) = nil;
static __weak UIWindow *SJPreviousKeyWindow = nil;

@implementation SJWindowPresenter

+ (UIWindowScene *)activeWindowScene {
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

+ (void)presentFromHost:(nullable UIViewController *)host initialImage:(nullable UIImage *)image {
    [self presentFromHost:host initialImage:image onDismiss:nil];
}

+ (void)presentFromHost:(nullable UIViewController *)host
           initialImage:(nullable UIImage *)image
              onDismiss:(nullable void (^)(void))onDismiss {
    if (SJPanelNavigation) return;

    SJEditorViewController *editor = [[SJEditorViewController alloc] initWithInitialImage:image];
    editor.onFinish = ^{
        [SJWindowPresenter dismiss];
    };

    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:editor];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;

    UIWindow *window = nil;
    if (@available(iOS 13.0, *)) {
        UIWindowScene *scene = [self activeWindowScene];
        if (scene) window = [[UIWindow alloc] initWithWindowScene:scene];
    }
    if (!window) {
        window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    }

    window.windowLevel = 999100.0;
    window.backgroundColor = [UIColor systemBackgroundColor];
    window.rootViewController = nav;
    window.hidden = NO;

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    SJPreviousKeyWindow = [UIApplication sharedApplication].keyWindow;
#pragma clang diagnostic pop
    [window makeKeyAndVisible];

    SJPanelWindow = window;
    SJPanelNavigation = nav;
    SJPanelDismissHandler = [onDismiss copy];
}

+ (BOOL)isUsingCustomWindow {
    return SJPanelNavigation != nil;
}

+ (nullable UIWindow *)panelWindow {
    return SJPanelWindow;
}

+ (void)dismiss {
    void (^handler)(void) = SJPanelDismissHandler;
    SJPanelDismissHandler = nil;

    UINavigationController *nav = SJPanelNavigation;
    UIWindow *window = SJPanelWindow;
    SJPanelNavigation = nil;
    SJPanelWindow = nil;
    if (!nav) {
        if (handler) handler();
        return;
    }

    if (nav.presentedViewController) {
        [nav dismissViewControllerAnimated:NO completion:nil];
    }

    window.hidden = YES;
    window.rootViewController = nil;

    UIWindow *previous = SJPreviousKeyWindow;
    SJPreviousKeyWindow = nil;
    if (previous && !previous.hidden) {
        [previous makeKeyWindow];
    }

    if (handler) handler();
}

@end
