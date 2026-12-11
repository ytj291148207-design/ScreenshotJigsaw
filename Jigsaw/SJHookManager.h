#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 负责把「拼图」按钮挂到系统截图预览卡片旁边，并在卡片消失时摘除。
@interface SJHookManager : NSObject

+ (instancetype)sharedManager;

- (void)hostDidAppear:(id)host;
- (void)hostDidLayout:(id)host;
- (void)hostWillDisappear:(id)host;

@end

NS_ASSUME_NONNULL_END
