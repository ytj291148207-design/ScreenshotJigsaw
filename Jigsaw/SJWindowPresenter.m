#import "SJWindowPresenter.h"
#import "SJEditorViewController.h"

static UIWindow *SJPanelWindow = nil;
static BOOL SJUsingWindow = NO;
static void (^SJPanelDismissHandler)(void) = nil;

@implementation SJWindowPresenter

+ (void)presentFromHost:(nullable UIViewController *)host initialImage:(nullable UIImage *)image {
    [self presentFromHost:host initialImage:image onDismiss:nil];
}

+ (void)presentFromHost:(nullable UIViewController *)host
           initialImage:(nullable UIImage *)image
              onDismiss:(nullable void (^)(void))onDismiss {
    if (SJPanelWindow) return;

    SJPanelDismissHandler = [onDismiss copy];

    SJEditorViewController *editor = [[SJEditorViewController alloc] initWithInitialImage:image];
    editor.onFinish = ^{
        [SJWindowPresenter dismiss];
    };

    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:editor];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;

    UIWindowScene *scene = [self activeSceneFromHost:host];
    if (scene) {
        UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];
        window.windowLevel = UIWindowLevelAlert + 2000.0;
        window.frame = scene.coordinateSpace.bounds;
        window.backgroundColor = [UIColor systemBackgroundColor];
        window.rootViewController = nav;
        window.hidden = NO;
        SJPanelWindow = window;
        SJUsingWindow = YES;
    } else if (host) {
        SJUsingWindow = NO;
        [host presentViewController:nav animated:YES completion:nil];
    } else {
        SJPanelDismissHandler = nil;
    }
}

+ (BOOL)isUsingCustomWindow {
    return SJUsingWindow;
}

+ (nullable UIWindow *)panelWindow {
    return SJPanelWindow;
}

+ (void)dismiss {
    void (^handler)(void) = SJPanelDismissHandler;
    SJPanelDismissHandler = nil;

    UIWindow *window = SJPanelWindow;
    SJPanelWindow = nil;
    SJUsingWindow = NO;

    if (window) {
        [window.rootViewController dismissViewControllerAnimated:NO completion:nil];
        window.hidden = YES;
        window.rootViewController = nil;
    }

    if (handler) handler();
}

+ (nullable UIWindowScene *)activeSceneFromHost:(nullable UIViewController *)host {
    if (host.view.window.windowScene) return host.view.window.windowScene;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]] &&
            scene.activationState == UISceneActivationStateForegroundActive) {
            return (UIWindowScene *)scene;
        }
    }
    return nil;
}

@end
