#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "Jigsaw/SJOverlayController.h"

/// 不 hook 任何方法：截图 UI 完全由 ScreenshotServicesService 自己渲染，
/// 这里只启动一个窗口扫描器，在截图卡片出现时把按钮贴上去。
__attribute__((constructor))
static void SJInitialize(void) {
    @autoreleasepool {
        [[SJOverlayController sharedController] start];
    }
}
