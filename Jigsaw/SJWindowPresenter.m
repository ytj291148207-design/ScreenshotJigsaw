#import "SJWindowPresenter.h"
#import "SJEditorViewController.h"

typedef NS_ENUM(NSInteger, SJPresentationMode) {
    SJPresentationModeNone = 0,
    SJPresentationModeModal,
    SJPresentationModeChild
};

static UINavigationController *SJPanelNavigation = nil;
static SJPresentationMode SJPanelMode = SJPresentationModeNone;
static void (^SJPanelDismissHandler)(void) = nil;

@implementation SJWindowPresenter

+ (void)presentFromHost:(nullable UIViewController *)host initialImage:(nullable UIImage *)image {
    [self presentFromHost:host initialImage:image onDismiss:nil];
}

+ (void)presentFromHost:(nullable UIViewController *)host
           initialImage:(nullable UIImage *)image
              onDismiss:(nullable void (^)(void))onDismiss {
    if (SJPanelNavigation) return;
    if (!host || !host.view) {
        if (onDismiss) onDismiss();
        return;
    }

    SJEditorViewController *editor = [[SJEditorViewController alloc] initWithInitialImage:image];
    editor.onFinish = ^{
        [SJWindowPresenter dismiss];
    };

    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:editor];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;

    SJPanelDismissHandler = [onDismiss copy];
    SJPanelNavigation = nav;

    if (host.view.window) {
        // 有窗口：正常模态展示，PHPicker 也能用
        SJPanelMode = SJPresentationModeModal;
        [host presentViewController:nav animated:YES completion:nil];
    } else {
        // 远程 view service 没有窗口，只能作为子控制器铺在宿主视图上
        SJPanelMode = SJPresentationModeChild;
        [host addChildViewController:nav];
        nav.view.frame = host.view.bounds;
        nav.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [host.view addSubview:nav.view];
        [nav didMoveToParentViewController:host];
    }
}

+ (BOOL)isUsingCustomWindow {
    return SJPanelNavigation != nil;
}

+ (nullable UIWindow *)panelWindow {
    return nil;
}

+ (void)dismiss {
    void (^handler)(void) = SJPanelDismissHandler;
    SJPanelDismissHandler = nil;

    UINavigationController *nav = SJPanelNavigation;
    SJPresentationMode mode = SJPanelMode;
    SJPanelNavigation = nil;
    SJPanelMode = SJPresentationModeNone;
    if (!nav) {
        if (handler) handler();
        return;
    }

    if (mode == SJPresentationModeModal) {
        [nav.presentingViewController dismissViewControllerAnimated:YES completion:nil];
    } else if (mode == SJPresentationModeChild) {
        [nav willMoveToParentViewController:nil];
        [nav.view removeFromSuperview];
        [nav removeFromParentViewController];
    }

    if (handler) handler();
}

@end
