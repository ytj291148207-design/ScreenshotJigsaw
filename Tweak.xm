#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Jigsaw/SJOverlayController.h"

/// 不链接 substrate：用自己的 swizzle，避免某些越狱环境里 CydiaSubstrate.framework
/// 缺失导致整个 dylib 根本加载不进来。
static IMP SJSwizzle(Class cls, SEL sel, IMP replacement) {
    Method method = class_getInstanceMethod(cls, sel);
    if (!method) return NULL;
    if (class_addMethod(cls, sel, method_getImplementation(method), method_getTypeEncoding(method))) {
        method = class_getInstanceMethod(cls, sel);
        if (!method) return NULL;
    }
    return method_setImplementation(method, replacement);
}

#pragma mark - 远程弹窗控制器（截图 UI 的真实宿主）

static IMP SJAlertOrigDidLoad = NULL;
static IMP SJAlertOrigDidAppear = NULL;
static IMP SJAlertOrigWillDisappear = NULL;

static void SJAlertDidLoad(id self, SEL _cmd) {
    if (SJAlertOrigDidLoad) {
        ((void (*)(id, SEL))SJAlertOrigDidLoad)(self, _cmd);
    }
    @try {
        [[SJOverlayController sharedController] considerHost:self];
    } @catch (__unused NSException *exception) {
    }
}

static void SJAlertDidAppear(id self, SEL _cmd, BOOL animated) {
    if (SJAlertOrigDidAppear) {
        ((void (*)(id, SEL, BOOL))SJAlertOrigDidAppear)(self, _cmd, animated);
    }
    @try {
        [[SJOverlayController sharedController] considerHost:self];
    } @catch (__unused NSException *exception) {
    }
}

static void SJAlertWillDisappear(id self, SEL _cmd, BOOL animated) {
    if (SJAlertOrigWillDisappear) {
        ((void (*)(id, SEL, BOOL))SJAlertOrigWillDisappear)(self, _cmd, animated);
    }
    @try {
        [[SJOverlayController sharedController] hostWillDisappear:self];
    } @catch (__unused NSException *exception) {
    }
}

#pragma mark - UIViewController 兜底（类名可能随版本变化）

static IMP SJVCOrigDidLoad = NULL;
static IMP SJVCOrigDidAppear = NULL;
static IMP SJVCOrigWillDisappear = NULL;

static void SJVCDidLoad(id self, SEL _cmd) {
    if (SJVCOrigDidLoad) {
        ((void (*)(id, SEL))SJVCOrigDidLoad)(self, _cmd);
    }
    @try {
        [[SJOverlayController sharedController] considerHost:self];
    } @catch (__unused NSException *exception) {
    }
}

static void SJVCDidAppear(id self, SEL _cmd, BOOL animated) {
    if (SJVCOrigDidAppear) {
        ((void (*)(id, SEL, BOOL))SJVCOrigDidAppear)(self, _cmd, animated);
    }
    @try {
        [[SJOverlayController sharedController] considerHost:self];
    } @catch (__unused NSException *exception) {
    }
}

static void SJVCWillDisappear(id self, SEL _cmd, BOOL animated) {
    if (SJVCOrigWillDisappear) {
        ((void (*)(id, SEL, BOOL))SJVCOrigWillDisappear)(self, _cmd, animated);
    }
    @try {
        [[SJOverlayController sharedController] hostWillDisappear:self];
    } @catch (__unused NSException *exception) {
    }
}

static Class SJFindRemoteAlertClass(void) {
    Class known = NSClassFromString(@"SSSDittoRemoteAlertViewController");
    if (known) return known;

    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return Nil;
    Class *classes = (Class *)malloc(sizeof(Class) * (NSUInteger)count);
    if (!classes) return Nil;
    count = objc_getClassList(classes, (int)count);
    Class found = Nil;
    for (int i = 0; i < count; i++) {
        const char *name = class_getName(classes[i]);
        if (!name) continue;
        if (strstr(name, "DittoRemoteAlert")) {
            found = classes[i];
            break;
        }
    }
    free(classes);
    return found;
}

__attribute__((constructor))
static void SJInitialize(void) {
    @autoreleasepool {
        Class alertClass = SJFindRemoteAlertClass();
        if (alertClass) {
            SJAlertOrigDidLoad = SJSwizzle(alertClass, @selector(viewDidLoad), (IMP)SJAlertDidLoad);
            SJAlertOrigDidAppear = SJSwizzle(alertClass, @selector(viewDidAppear:), (IMP)SJAlertDidAppear);
            SJAlertOrigWillDisappear = SJSwizzle(alertClass, @selector(viewWillDisappear:), (IMP)SJAlertWillDisappear);
            NSLog(@"[ScreenshotJigsaw] hooked %s", class_getName(alertClass));
        }

        // 版本差异兜底：挂在 UIViewController 上，由控制器按类名筛选
        SJVCOrigDidLoad = SJSwizzle([UIViewController class], @selector(viewDidLoad), (IMP)SJVCDidLoad);
        SJVCOrigDidAppear = SJSwizzle([UIViewController class], @selector(viewDidAppear:), (IMP)SJVCDidAppear);
        SJVCOrigWillDisappear = SJSwizzle([UIViewController class], @selector(viewWillDisappear:), (IMP)SJVCWillDisappear);

        [[SJOverlayController sharedController] start];
    }
}
