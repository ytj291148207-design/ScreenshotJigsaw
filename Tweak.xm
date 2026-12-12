#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Jigsaw/SJOverlayController.h"

static IMP SJSwizzle(Class cls, SEL sel, IMP replacement) {
    Method method = class_getInstanceMethod(cls, sel);
    if (!method) return NULL;
    if (class_addMethod(cls, sel, method_getImplementation(method), method_getTypeEncoding(method))) {
        method = class_getInstanceMethod(cls, sel);
        if (!method) return NULL;
    }
    return method_setImplementation(method, replacement);
}

#pragma mark - 截图事件（多路捕获，任一生效即可）

/// SpringBoard 里跟截图有关的方法大多返回 void，只接这种，避免把取图 /
/// 判定的方法换掉导致界面异常。
static void SJScreenshotFired(id self, SEL _cmd) {
    NSLog(@"[ScreenshotJigsaw] screenshot fired: -[%s %s]",
          object_getClassName(self), sel_getName(_cmd));
    dispatch_async(dispatch_get_main_queue(), ^{
        [[SJOverlayController sharedController] triggerScreenshot];
    });
}

static void SJHookScreenshotClasses(void) {
    NSArray<NSString *> *names = @[
        @"SBScreenShotter",
        @"SBScreenshotManager",
        @"SSScreenshotManager"
    ];

    for (NSString *name in names) {
        Class cls = NSClassFromString(name);
        if (!cls) {
            NSLog(@"[ScreenshotJigsaw] class not found: %@", name);
            continue;
        }

        unsigned int count = 0;
        Method *methods = class_copyMethodList(cls, &count);
        if (!methods) continue;

        for (unsigned int i = 0; i < count; i++) {
            SEL sel = method_getName(methods[i]);
            const char *selName = sel_getName(sel);
            if (!selName || !strstr(selName, "creenshot")) continue;

            const char *types = method_getTypeEncoding(methods[i]);
            if (!types || types[0] != 'v') continue;

            method_setImplementation(methods[i], (IMP)SJScreenshotFired);
            NSLog(@"[ScreenshotJigsaw] hooked -[%@ %s]", name, selName);
        }
        free(methods);
    }
}

#pragma mark - 新窗口信号

/// 截图预览每次出现都会带一个新的窗口（或把已有窗口显示出来）。
/// 这里不判断类名，只借这个时机让控制器扫一次视图层级。
static IMP SJOrigWindowSetHidden = NULL;

static void SJWindowSetHidden(UIWindow *window, SEL _cmd, BOOL hidden) {
    if (SJOrigWindowSetHidden) {
        ((void (*)(id, SEL, BOOL))SJOrigWindowSetHidden)(window, _cmd, hidden);
    }
    if (hidden) return;

    static NSTimeInterval lastScan = 0.0;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - lastScan < 1.5) return;
    lastScan = now;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[SJOverlayController sharedController] scanForScreenshotUI];
    });
}

__attribute__((constructor))
static void SJInitialize(void) {
    @autoreleasepool {
        NSString *process = [NSProcessInfo processInfo].processName ?: @"";
        NSLog(@"[ScreenshotJigsaw] injected into %@ (pid %d)", process, getpid());

        if ([process isEqualToString:@"SpringBoard"]) {
            SJHookScreenshotClasses();
            SJOrigWindowSetHidden = SJSwizzle([UIWindow class], @selector(setHidden:), (IMP)SJWindowSetHidden);
            NSLog(@"[ScreenshotJigsaw] window watcher installed (%s)",
                  SJOrigWindowSetHidden ? "ok" : "skipped");
        }
        [[SJOverlayController sharedController] start];
    }
}
