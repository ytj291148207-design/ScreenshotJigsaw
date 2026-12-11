#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, SJComposeAxis) {
    SJComposeAxisVertical = 0,
    SJComposeAxisHorizontal = 1,
};

/// 纯 CoreGraphics 拼图与相册保存。
@interface SJComposer : NSObject

/// 按顺序拼接图片；vertical=YES 纵向，NO 横向。maxDimension 限制输出最长边像素。
+ (nullable UIImage *)composeImages:(NSArray<UIImage *> *)images
                             vertical:(BOOL)vertical
                                  gap:(CGFloat)gap
                      backgroundColor:(UIColor *)color
                         maxDimension:(CGFloat)maxDimension;

+ (void)saveToPhotoLibrary:(UIImage *)image
                completion:(nullable void (^)(BOOL success, NSError * _Nullable error))completion;

@end

NS_ASSUME_NONNULL_END
