#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 独立 UIWindow 展示拼图面板，避免截图浮层自动消失时把面板一起带走。
@interface SJWindowPresenter : NSObject

+ (void)presentFromHost:(nullable UIViewController *)host initialImage:(nullable UIImage *)image;
+ (void)presentFromHost:(nullable UIViewController *)host
           initialImage:(nullable UIImage *)image
              onDismiss:(nullable void (^)(void))onDismiss;
+ (BOOL)isUsingCustomWindow;
+ (nullable UIWindow *)panelWindow;
+ (void)dismiss;

@end

NS_ASSUME_NONNULL_END
