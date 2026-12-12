#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 在截图预览窗口上挂「拼图」按钮。
///
/// 不 hook 任何私有类：截图 UI 由 ScreenshotServicesService 进程渲染，
/// 这里定时扫描该进程的窗口，找到截图卡片后把按钮贴到它右侧。
@interface SJOverlayController : NSObject

+ (instancetype)sharedController;
- (void)start;

@end

NS_ASSUME_NONNULL_END
