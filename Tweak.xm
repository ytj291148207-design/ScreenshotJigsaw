#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <substrate.h>
#import "Jigsaw/SJHookManager.h"

static IMP SJOrig_viewDidAppear = NULL;
static IMP SJOrig_viewDidLayout = NULL;
static IMP SJOrig_viewWillDisappear = NULL;
static Class SJHookTargetClass = Nil;

static void SJ_viewDidAppear(id self, SEL _cmd, BOOL animated) {
    if (SJOrig_viewDidAppear) {
        ((void (*)(id, SEL, BOOL))SJOrig_viewDidAppear)(self, _cmd, animated);
    }
    @try {
        [[SJHookManager sharedManager] hostDidAppear:self];
    } @catch (NSException *e) {
        NSLog(@"[ScreenshotJigsaw] attach failed: %@", e);
    }
}

static void SJ_viewDidLayout(id self, SEL _cmd) {
    if (SJOrig_viewDidLayout) {
        ((void (*)(id, SEL))SJOrig_viewDidLayout)(self, _cmd);
    }
    @try {
        [[SJHookManager sharedManager] hostDidLayout:self];
    } @catch (NSException *e) {}
}

static void SJ_viewWillDisappear(id self, SEL _cmd, BOOL animated) {
    if (SJOrig_viewWillDisappear) {
        ((void (*)(id, SEL, BOOL))SJOrig_viewWillDisappear)(self, _cmd, animated);
    }
    @try {
        [[SJHookManager sharedManager] hostWillDisappear:self];
    } @catch (NSException *e) {}
}

static BOOL SJIsViewControllerClass(Class cls) {
    Class c = cls;
    while (c) {
        if (c == [UIViewController class]) return YES;
        c = class_getSuperclass(c);
    }
    return NO;
}

static Class SJFindScreenshotControllerClass(void) {
    // 已知类名（iOS 13 - 17 主线均为 SSSScreenshotViewController）
    NSArray<NSString *> *preferred = @[
        @"SSSScreenshotViewController",
        @"SSSScreenshotServiceViewController",
        @"SSSScreenshotEditingViewController",
        @"SSSScreenshotMainViewController"
    ];
    for (NSString *name in preferred) {
        Class cls = objc_getClass(name.UTF8String);
        if (cls && SJIsViewControllerClass(cls)) return cls;
    }

    // 兜底：扫描 SSS 前缀、名称含 ScreenshotViewController 的视图控制器
    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return Nil;
    Class *classes = (Class *)malloc(sizeof(Class) * (NSUInteger)count);
    if (!classes) return Nil;
    count = objc_getClassList(classes, (int)count);
    Class found = Nil;
    for (int i = 0; i < count; i++) {
        Class cls = classes[i];
        const char *name = class_getName(cls);
        if (!name || strncmp(name, "SSS", 3) != 0) continue;
        if (!strstr(name, "Screenshot")) continue;
        if (!strstr(name, "ViewController")) continue;
        if (!SJIsViewControllerClass(cls)) continue;
        found = cls;
        break;
    }
    free(classes);
    return found;
}

static void SJInstallHooks(void) {
    if (SJHookTargetClass) return;
    Class cls = SJFindScreenshotControllerClass();
    if (!cls) return;

    SEL selAppear = @selector(viewDidAppear:);
    SEL selLayout = @selector(viewDidLayoutSubviews);
    SEL selDisappear = @selector(viewWillDisappear:);

    if (class_getInstanceMethod(cls, selAppear)) {
        MSHookMessageEx(cls, selAppear, (IMP)SJ_viewDidAppear, &SJOrig_viewDidAppear);
    }
    if (class_getInstanceMethod(cls, selLayout)) {
        MSHookMessageEx(cls, selLayout, (IMP)SJ_viewDidLayout, &SJOrig_viewDidLayout);
    }
    if (class_getInstanceMethod(cls, selDisappear)) {
        MSHookMessageEx(cls, selDisappear, (IMP)SJ_viewWillDisappear, &SJOrig_viewWillDisappear);
    }

    SJHookTargetClass = cls;
    NSLog(@"[ScreenshotJigsaw] hooked %s", class_getName(cls));
}

%ctor {
    @autoreleasepool {
        SJInstallHooks();
        // ScreenshotServices 框架可能晚于插件加载，补两次
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SJInstallHooks();
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SJInstallHooks();
        });
    }
}
