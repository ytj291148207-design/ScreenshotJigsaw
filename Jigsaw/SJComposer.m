#import "SJComposer.h"
#import <Photos/Photos.h>

@implementation SJComposer

+ (nullable UIImage *)composeImages:(NSArray<UIImage *> *)images
                           vertical:(BOOL)vertical
                                gap:(CGFloat)gap
                    backgroundColor:(UIColor *)color
                       maxDimension:(CGFloat)maxDimension
{
    NSMutableArray<UIImage *> *list = [NSMutableArray array];
    for (id obj in images) {
        if (![obj isKindOfClass:[UIImage class]]) continue;
        UIImage *img = (UIImage *)obj;
        if (img.size.width < 1.0 || img.size.height < 1.0) continue;
        [list addObject:img];
    }
    if (list.count == 0) return nil;

    gap = MAX(0.0, gap);
    if (maxDimension < 256.0) maxDimension = 20000.0;
    if (!color) color = [UIColor whiteColor];

    NSMutableArray<NSValue *> *sizes = [NSMutableArray arrayWithCapacity:list.count];
    CGFloat gapScaled = gap;
    CGFloat outW = 0.0;
    CGFloat outH = 0.0;

    if (vertical) {
        CGFloat baseW = 0.0;
        for (UIImage *img in list) baseW = MAX(baseW, img.size.width);
        baseW = MIN(baseW, maxDimension);

        CGFloat totalH = gap * (CGFloat)(list.count - 1);
        for (UIImage *img in list) {
            CGFloat nh = MAX(1.0, round(img.size.height * baseW / img.size.width));
            [sizes addObject:[NSValue valueWithCGSize:CGSizeMake(baseW, nh)]];
            totalH += nh;
        }
        if (totalH > maxDimension) {
            CGFloat scale = maxDimension / totalH;
            gapScaled = floor(gap * scale);
            baseW = MAX(1.0, floor(baseW * scale));
            [sizes removeAllObjects];
            totalH = gapScaled * (CGFloat)(list.count - 1);
            for (UIImage *img in list) {
                CGFloat nh = MAX(1.0, round(img.size.height * baseW / img.size.width));
                [sizes addObject:[NSValue valueWithCGSize:CGSizeMake(baseW, nh)]];
                totalH += nh;
            }
        }
        outW = baseW;
        outH = totalH;
    } else {
        CGFloat baseH = 0.0;
        for (UIImage *img in list) baseH = MAX(baseH, img.size.height);
        baseH = MIN(baseH, maxDimension);

        CGFloat totalW = gap * (CGFloat)(list.count - 1);
        for (UIImage *img in list) {
            CGFloat nw = MAX(1.0, round(img.size.width * baseH / img.size.height));
            [sizes addObject:[NSValue valueWithCGSize:CGSizeMake(nw, baseH)]];
            totalW += nw;
        }
        if (totalW > maxDimension) {
            CGFloat scale = maxDimension / totalW;
            gapScaled = floor(gap * scale);
            baseH = MAX(1.0, floor(baseH * scale));
            [sizes removeAllObjects];
            totalW = gapScaled * (CGFloat)(list.count - 1);
            for (UIImage *img in list) {
                CGFloat nw = MAX(1.0, round(img.size.width * baseH / img.size.height));
                [sizes addObject:[NSValue valueWithCGSize:CGSizeMake(nw, baseH)]];
                totalW += nw;
            }
        }
        outW = totalW;
        outH = baseH;
    }

    outW = MAX(1.0, ceil(outW));
    outH = MAX(1.0, ceil(outH));

    // 防止超大画布直接 OOM（截图服务进程内存有限，控制在 40MP 以内）
    if (outW * outH > 40.0 * 1000.0 * 1000.0) {
        CGFloat scale = sqrt((40.0 * 1000.0 * 1000.0) / (outW * outH));
        outW = MAX(1.0, floor(outW * scale));
        outH = MAX(1.0, floor(outH * scale));
        gapScaled = MAX(0.0, floor(gapScaled * scale));
    }

    CGFloat alpha = CGColorGetAlpha(color.CGColor);
    BOOL opaque = alpha >= 0.999;

    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = 1.0;
    fmt.opaque = opaque;

    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(outW, outH) format:fmt];
    UIImage *result = [renderer imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull ctx) {
        CGContextRef c = ctx.CGContext;
        CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
        if (opaque || alpha > 0.0) {
            CGContextSetFillColorWithColor(c, color.CGColor);
            CGContextFillRect(c, CGRectMake(0, 0, outW, outH));
        } else {
            CGContextClearRect(c, CGRectMake(0, 0, outW, outH));
        }

        CGFloat offset = 0.0;
        for (NSUInteger i = 0; i < list.count; i++) {
            CGSize s = [sizes[i] CGSizeValue];
            CGRect rect = vertical
                ? CGRectMake(0, offset, s.width, s.height)
                : CGRectMake(offset, 0, s.width, s.height);
            @autoreleasepool {
                [list[i] drawInRect:rect];
            }
            offset += (vertical ? s.height : s.width) + gapScaled;
        }
    }];

    return result;
}

+ (void)saveToPhotoLibrary:(UIImage *)image
                completion:(void (^)(BOOL, NSError * _Nullable))completion
{
    if (!image) {
        if (completion) completion(NO, [NSError errorWithDomain:@"SJComposer" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"图片为空"}]);
        return;
    }

    PHAuthorizationStatus status = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelAddOnly];
    if (status == PHAuthorizationStatusAuthorized) {
        [self sj_performSave:image completion:completion];
        return;
    }
    if (status == PHAuthorizationStatusDenied || status == PHAuthorizationStatusRestricted) {
        if (completion) completion(NO, [NSError errorWithDomain:@"SJComposer" code:1 userInfo:@{NSLocalizedDescriptionKey: @"相册写入权限被拒绝，请到「设置」中允许"}]);
        return;
    }

    [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly handler:^(PHAuthorizationStatus newStatus) {
        if (newStatus == PHAuthorizationStatusAuthorized) {
            [self sj_performSave:image completion:completion];
        } else {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) {
                    completion(NO, [NSError errorWithDomain:@"SJComposer" code:1 userInfo:@{NSLocalizedDescriptionKey: @"没有相册写入权限"}]);
                }
            });
        }
    }];
}

+ (void)sj_performSave:(UIImage *)image completion:(void (^)(BOOL, NSError * _Nullable))completion
{
    [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
        [PHAssetCreationRequest creationRequestForAssetFromImage:image];
    } completionHandler:^(BOOL success, NSError * _Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(success, error);
        });
    }];
}

@end
