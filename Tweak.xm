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

static BOOL SJClassImplementsSelector(Class cls, SEL sel) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    BOOL found = NO;
    for (unsigned int i = 0; i < count; i++) {
        if (sel_isEqual(method_getName(methods[i]), sel)) {
            found = YES;
            break;
        }
    }
    if (methods) free(methods);
    return found;
}

/// 只在目标类自己的方法表上 hook，避免命中父类实现（例如 UIViewController 的
/// viewDidLayoutSubviews），否则会影响整个进程的所有视图控制器。
static void SJHookInstanceMethod(Class cls, SEL sel, IMP hook, IMP *original) {
    Method method = class_getInstanceMethod(cls, sel);
    if (!method) return;

    if (!SJClassImplementsSelector(cls, sel)) {
        class_addMethod(cls, sel, method_getImplementation(method), method_getTypeEncoding(method));
        method = class_getInstanceMethod(cls, sel);
        if (!method) return;
    }
    MSHookMessageEx(cls, sel, hook, original);
}

static void SJInstallHooks(void) {
    if (SJHookTargetClass) return;
    Class cls = SJFindScreenshotControllerClass();
    if (!cls) return;

    SJHookInstanceMethod(cls, @selector(viewDidAppear:), (IMP)SJ_viewDidAppear, &SJOrig_viewDidAppear);
    SJHookInstanceMethod(cls, @selector(viewDidLayoutSubviews), (IMP)SJ_viewDidLayout, &SJOrig_viewDidLayout);
    SJHookInstanceMethod(cls, @selector(viewWillDisappear:), (IMP)SJ_viewWillDisappear, &SJOrig_viewWillDisappear);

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
