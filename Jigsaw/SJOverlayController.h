#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 在截图预览旁挂「拼图」按钮。
///
/// 按钮不一定非要和截图 UI 在同一个视图树里：这里用的是 SpringBoard 里的
/// 一个独立浮层窗口，位置跟着截图 UI 的 frame 走。截图 UI 在哪个进程渲染
/// 都不影响按钮的可见性和点击。
@interface SJOverlayController : NSObject

+ (instancetype)sharedController;
- (void)start;

/// 截图事件发生（来自 hook 或系统通知），启动一轮扫描。
- (void)triggerScreenshot;

/// 有窗口显示出来时调用，判断是不是截图界面。
- (void)scanForScreenshotUI;

@end

NS_ASSUME_NONNULL_END
