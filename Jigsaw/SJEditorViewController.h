#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 拼图编辑面板：预览、排序、间距/背景/方向调节、保存到相册。
@interface SJEditorViewController : UIViewController

@property (nonatomic, copy, nullable) void (^onFinish)(void);

- (instancetype)initWithInitialImage:(nullable UIImage *)image;

@end

NS_ASSUME_NONNULL_END
