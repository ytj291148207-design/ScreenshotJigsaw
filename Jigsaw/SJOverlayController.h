#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 在截图预览界面上挂「拼图」按钮。
///
/// 截图服务是以 remote alert 方式启动的，正常运行时没有 UIWindow，
/// 系统只渲染 SSSDittoRemoteAlertViewController 的 view，
/// 所以按钮必须挂到这个控制器的视图上。
@interface SJOverlayController : NSObject

+ (instancetype)sharedController;
- (void)start;

/// 控制器出现时调用（来自 hook），内部会按类名判断是不是截图宿主。
- (void)considerHost:(id)host;
- (void)hostWillDisappear:(id)host;

@end

NS_ASSUME_NONNULL_END
