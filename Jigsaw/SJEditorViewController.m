#import "SJEditorViewController.h"
#import "SJComposer.h"
#import "SJWindowPresenter.h"
#import <PhotosUI/PhotosUI.h>

#pragma mark - Thumbnail Cell

@interface SJThumbCell : UICollectionViewCell
@property (nonatomic, strong) UIImageView *thumbView;
@property (nonatomic, strong) UILabel *indexLabel;
@property (nonatomic, copy, nullable) void (^onDelete)(void);
@end

@implementation SJThumbCell

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.contentView.layer.cornerRadius = 9.0;
        self.contentView.layer.cornerCurve = kCACornerCurveContinuous;
        self.contentView.clipsToBounds = NO;

        _thumbView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _thumbView.contentMode = UIViewContentModeScaleAspectFill;
        _thumbView.clipsToBounds = YES;
        _thumbView.layer.cornerRadius = 9.0;
        _thumbView.layer.cornerCurve = kCACornerCurveContinuous;
        _thumbView.layer.borderWidth = 1.0;
        _thumbView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
        _thumbView.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:_thumbView];

        _indexLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _indexLabel.font = [UIFont monospacedDigitSystemFontOfSize:10.0 weight:UIFontWeightSemibold];
        _indexLabel.textColor = [UIColor whiteColor];
        _indexLabel.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.62];
        _indexLabel.textAlignment = NSTextAlignmentCenter;
        _indexLabel.layer.cornerRadius = 8.0;
        _indexLabel.clipsToBounds = YES;
        _indexLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:_indexLabel];

        UIButton *deleteButton = [UIButton buttonWithType:UIButtonTypeCustom];
        UIImage *xImage = [UIImage systemImageNamed:@"xmark.circle.fill"];
        [deleteButton setImage:xImage forState:UIControlStateNormal];
        deleteButton.tintColor = [UIColor whiteColor];
        deleteButton.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];
        deleteButton.layer.cornerRadius = 10.0;
        deleteButton.translatesAutoresizingMaskIntoConstraints = NO;
        [deleteButton addTarget:self action:@selector(handleDelete) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:deleteButton];

        [NSLayoutConstraint activateConstraints:@[
            [_thumbView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor],
            [_thumbView.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor],
            [_thumbView.topAnchor constraintEqualToAnchor:self.contentView.topAnchor],
            [_thumbView.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor],

            [_indexLabel.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:4.0],
            [_indexLabel.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-4.0],
            [_indexLabel.widthAnchor constraintEqualToConstant:16.0],
            [_indexLabel.heightAnchor constraintEqualToConstant:16.0],

            [deleteButton.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:3.0],
            [deleteButton.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-3.0],
            [deleteButton.widthAnchor constraintEqualToConstant:18.0],
            [deleteButton.heightAnchor constraintEqualToConstant:18.0],
        ]];
    }
    return self;
}

- (void)handleDelete {
    if (self.onDelete) self.onDelete();
}

@end

#pragma mark - Editor

@interface SJEditorViewController () <
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    UICollectionViewDelegateFlowLayout,
    PHPickerViewControllerDelegate
>

@property (nonatomic, strong) NSMutableArray<UIImage *> *images;

@property (nonatomic, strong) UIImageView *previewView;
@property (nonatomic, strong) UILabel *emptyLabel;
@property (nonatomic, strong) UICollectionView *stripView;
@property (nonatomic, strong) UISegmentedControl *axisSegment;
@property (nonatomic, strong) UISegmentedControl *gapSegment;
@property (nonatomic, strong) UISegmentedControl *bgSegment;
@property (nonatomic, strong) UIButton *addButton;
@property (nonatomic, strong) UIButton *saveButton;
@property (nonatomic, strong) UIView *busyOverlay;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UILabel *busyLabel;

@property (nonatomic, assign) BOOL vertical;
@property (nonatomic, assign) CGFloat gapValue;
@property (nonatomic, strong) UIColor *canvasColor;
@property (nonatomic, assign) BOOL busy;
@property (nonatomic, assign) NSUInteger previewToken;

@end

@implementation SJEditorViewController

- (instancetype)initWithInitialImage:(nullable UIImage *)image {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _images = [NSMutableArray array];
        if (image && image.size.width > 1.0 && image.size.height > 1.0) {
            [_images addObject:image];
        }
        _vertical = YES;
        _gapValue = 12.0;
        _canvasColor = [UIColor whiteColor];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    self.title = @"拼图";

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                                                                         target:self
                                                                                         action:@selector(handleCancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"保存"
                                                                              style:UIBarButtonItemStyleDone
                                                                             target:self
                                                                             action:@selector(handleSave)];

    [self buildInterface];
    [self reloadAll];
}

#pragma mark - UI

- (void)buildInterface {
    UIView *previewContainer = [[UIView alloc] initWithFrame:CGRectZero];
    previewContainer.translatesAutoresizingMaskIntoConstraints = NO;
    previewContainer.backgroundColor = [UIColor secondarySystemBackgroundColor];
    previewContainer.layer.cornerRadius = 14.0;
    previewContainer.layer.cornerCurve = kCACornerCurveContinuous;
    [self.view addSubview:previewContainer];

    _previewView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _previewView.translatesAutoresizingMaskIntoConstraints = NO;
    _previewView.contentMode = UIViewContentModeScaleAspectFit;
    _previewView.clipsToBounds = YES;
    _previewView.layer.cornerRadius = 8.0;
    _previewView.layer.cornerCurve = kCACornerCurveContinuous;
    [previewContainer addSubview:_previewView];

    _emptyLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _emptyLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _emptyLabel.text = @"还没有截图\n点击下方「添加截图」开始拼图";
    _emptyLabel.numberOfLines = 0;
    _emptyLabel.textAlignment = NSTextAlignmentCenter;
    _emptyLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    _emptyLabel.textColor = [UIColor secondaryLabelColor];
    [previewContainer addSubview:_emptyLabel];

    UICollectionViewFlowLayout *flowLayout = [[UICollectionViewFlowLayout alloc] init];
    flowLayout.scrollDirection = UICollectionViewScrollDirectionHorizontal;
    flowLayout.itemSize = CGSizeMake(72.0, 72.0);
    flowLayout.minimumLineSpacing = 10.0;
    flowLayout.sectionInset = UIEdgeInsetsMake(0.0, 16.0, 0.0, 16.0);

    _stripView = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:flowLayout];
    _stripView.translatesAutoresizingMaskIntoConstraints = NO;
    _stripView.backgroundColor = [UIColor clearColor];
    _stripView.showsHorizontalScrollIndicator = NO;
    _stripView.alwaysBounceHorizontal = YES;
    _stripView.dataSource = self;
    _stripView.delegate = self;
    [_stripView registerClass:[SJThumbCell class] forCellWithReuseIdentifier:@"SJThumbCell"];
    [self.view addSubview:_stripView];

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
    longPress.minimumPressDuration = 0.35;
    [_stripView addGestureRecognizer:longPress];

    _axisSegment = [[UISegmentedControl alloc] initWithItems:@[@"纵向", @"横向"]];
    _axisSegment.selectedSegmentIndex = 0;
    [_axisSegment addTarget:self action:@selector(handleAxisChange) forControlEvents:UIControlEventValueChanged];

    _gapSegment = [[UISegmentedControl alloc] initWithItems:@[@"无", @"小", @"中", @"大"]];
    _gapSegment.selectedSegmentIndex = 2;
    [_gapSegment addTarget:self action:@selector(handleGapChange) forControlEvents:UIControlEventValueChanged];

    _bgSegment = [[UISegmentedControl alloc] initWithItems:@[@"白", @"黑", @"灰"]];
    _bgSegment.selectedSegmentIndex = 0;
    [_bgSegment addTarget:self action:@selector(handleBackgroundChange) forControlEvents:UIControlEventValueChanged];

    UIStackView *controls = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self rowWithTitle:@"方向" control:_axisSegment],
        [self rowWithTitle:@"间距" control:_gapSegment],
        [self rowWithTitle:@"背景" control:_bgSegment],
    ]];
    controls.translatesAutoresizingMaskIntoConstraints = NO;
    controls.axis = UILayoutConstraintAxisVertical;
    controls.spacing = 9.0;
    [self.view addSubview:controls];

    _addButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_addButton setTitle:@"添加截图" forState:UIControlStateNormal];
    _addButton.titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightMedium];
    _addButton.backgroundColor = [UIColor secondarySystemBackgroundColor];
    _addButton.layer.cornerRadius = 12.0;
    _addButton.layer.cornerCurve = kCACornerCurveContinuous;
    [_addButton addTarget:self action:@selector(handleAdd) forControlEvents:UIControlEventTouchUpInside];

    _saveButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_saveButton setTitle:@"保存到相册" forState:UIControlStateNormal];
    _saveButton.titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
    _saveButton.backgroundColor = [UIColor systemBlueColor];
    [_saveButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _saveButton.layer.cornerRadius = 12.0;
    _saveButton.layer.cornerCurve = kCACornerCurveContinuous;
    [_saveButton addTarget:self action:@selector(handleSave) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *buttonRow = [[UIStackView alloc] initWithArrangedSubviews:@[_addButton, _saveButton]];
    buttonRow.translatesAutoresizingMaskIntoConstraints = NO;
    buttonRow.axis = UILayoutConstraintAxisHorizontal;
    buttonRow.spacing = 12.0;
    buttonRow.distribution = UIStackViewDistributionFillEqually;
    [self.view addSubview:buttonRow];

    _busyOverlay = [[UIView alloc] initWithFrame:CGRectZero];
    _busyOverlay.translatesAutoresizingMaskIntoConstraints = NO;
    _busyOverlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.38];
    _busyOverlay.hidden = YES;
    [self.view addSubview:_busyOverlay];

    UIView *busyCard = [[UIView alloc] initWithFrame:CGRectZero];
    busyCard.translatesAutoresizingMaskIntoConstraints = NO;
    busyCard.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.92];
    busyCard.layer.cornerRadius = 14.0;
    busyCard.layer.cornerCurve = kCACornerCurveContinuous;
    [_busyOverlay addSubview:busyCard];

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _spinner.translatesAutoresizingMaskIntoConstraints = NO;
    _spinner.color = [UIColor whiteColor];
    [busyCard addSubview:_spinner];

    _busyLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _busyLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _busyLabel.text = @"正在生成…";
    _busyLabel.textColor = [UIColor whiteColor];
    _busyLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
    [busyCard addSubview:_busyLabel];

    NSLayoutConstraint *previewMinHeight = [previewContainer.heightAnchor constraintGreaterThanOrEqualToConstant:180.0];
    previewMinHeight.priority = UILayoutPriorityDefaultHigh;

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        previewMinHeight,
        [previewContainer.topAnchor constraintEqualToAnchor:safe.topAnchor constant:10.0],
        [previewContainer.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16.0],
        [previewContainer.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16.0],

        [_previewView.leadingAnchor constraintEqualToAnchor:previewContainer.leadingAnchor constant:14.0],
        [_previewView.trailingAnchor constraintEqualToAnchor:previewContainer.trailingAnchor constant:-14.0],
        [_previewView.topAnchor constraintEqualToAnchor:previewContainer.topAnchor constant:12.0],
        [_previewView.bottomAnchor constraintEqualToAnchor:previewContainer.bottomAnchor constant:-12.0],

        [_emptyLabel.centerXAnchor constraintEqualToAnchor:previewContainer.centerXAnchor],
        [_emptyLabel.centerYAnchor constraintEqualToAnchor:previewContainer.centerYAnchor],
        [_emptyLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:previewContainer.leadingAnchor constant:20.0],

        [_stripView.topAnchor constraintEqualToAnchor:previewContainer.bottomAnchor constant:12.0],
        [_stripView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_stripView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_stripView.heightAnchor constraintEqualToConstant:72.0],

        [controls.topAnchor constraintEqualToAnchor:_stripView.bottomAnchor constant:10.0],
        [controls.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16.0],
        [controls.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16.0],

        [buttonRow.topAnchor constraintEqualToAnchor:controls.bottomAnchor constant:14.0],
        [buttonRow.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16.0],
        [buttonRow.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16.0],
        [buttonRow.heightAnchor constraintEqualToConstant:48.0],
        [buttonRow.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-10.0],

        [_busyOverlay.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_busyOverlay.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_busyOverlay.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_busyOverlay.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [busyCard.centerXAnchor constraintEqualToAnchor:_busyOverlay.centerXAnchor],
        [busyCard.centerYAnchor constraintEqualToAnchor:_busyOverlay.centerYAnchor],
        [busyCard.widthAnchor constraintEqualToConstant:148.0],
        [busyCard.heightAnchor constraintEqualToConstant:104.0],

        [_spinner.centerXAnchor constraintEqualToAnchor:busyCard.centerXAnchor],
        [_spinner.topAnchor constraintEqualToAnchor:busyCard.topAnchor constant:24.0],

        [_busyLabel.centerXAnchor constraintEqualToAnchor:busyCard.centerXAnchor],
        [_busyLabel.topAnchor constraintEqualToAnchor:_spinner.bottomAnchor constant:12.0],
    ]];
}

- (UIView *)rowWithTitle:(NSString *)title control:(UIView *)control {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.text = title;
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    label.textColor = [UIColor secondaryLabelColor];
    [label setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [label.widthAnchor constraintEqualToConstant:44.0].active = YES;

    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[label, control]];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.spacing = 10.0;
    row.alignment = UIStackViewAlignmentCenter;
    return row;
}

#pragma mark - Data

- (void)reloadAll {
    [self.stripView reloadData];
    self.emptyLabel.hidden = (self.images.count > 0);
    self.saveButton.enabled = (self.images.count > 0);
    self.navigationItem.rightBarButtonItem.enabled = (self.images.count > 0);

    if (!self.saveButton.enabled) {
        self.saveButton.backgroundColor = [UIColor tertiarySystemFillColor];
    } else {
        self.saveButton.backgroundColor = [UIColor systemBlueColor];
    }

    [self updatePreview];
    if (self.images.count > 0) {
        NSIndexPath *last = [NSIndexPath indexPathForItem:self.images.count - 1 inSection:0];
        [self.stripView scrollToItemAtIndexPath:last atScrollPosition:UICollectionViewScrollPositionCenteredHorizontally animated:YES];
    }
}

- (void)deleteImageAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.images.count) return;
    [self.images removeObjectAtIndex:(NSUInteger)index];
    [self reloadAll];
}

#pragma mark - Preview

- (void)updatePreview {
    self.previewToken += 1;
    NSUInteger token = self.previewToken;

    if (self.images.count == 0) {
        self.previewView.image = nil;
        self.emptyLabel.hidden = NO;
        return;
    }
    self.emptyLabel.hidden = YES;

    NSArray<UIImage *> *snapshot = [self.images copy];
    BOOL vertical = self.vertical;
    CGFloat gap = self.gapValue;
    UIColor *color = self.canvasColor;

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || token != self.previewToken) return;

        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            UIImage *image = [SJComposer composeImages:snapshot
                                              vertical:vertical
                                                   gap:gap
                                       backgroundColor:color
                                          maxDimension:2400.0];
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self || token != self.previewToken) return;
                self.previewView.image = image;
            });
        });
    });
}

#pragma mark - Actions

- (void)handleAxisChange {
    self.vertical = (self.axisSegment.selectedSegmentIndex == 0);
    [self updatePreview];
}

- (void)handleGapChange {
    CGFloat values[] = {0.0, 8.0, 16.0, 28.0};
    NSInteger index = self.gapSegment.selectedSegmentIndex;
    if (index < 0 || index > 3) index = 2;
    self.gapValue = values[index];
    [self updatePreview];
}

- (void)handleBackgroundChange {
    switch (self.bgSegment.selectedSegmentIndex) {
        case 1: self.canvasColor = [UIColor blackColor]; break;
        case 2: self.canvasColor = [UIColor colorWithWhite:0.88 alpha:1.0]; break;
        default: self.canvasColor = [UIColor whiteColor]; break;
    }
    [self updatePreview];
}

- (void)handleAdd {
    if (self.images.count >= 30) {
        [self showToast:@"最多支持 30 张截图"];
        return;
    }
    PHPickerConfiguration *config = [[PHPickerConfiguration alloc] init];
    config.filter = [PHPickerFilter imagesFilter];
    config.selectionLimit = (int)MAX(1, 30 - (NSInteger)self.images.count);
    config.preferredAssetRepresentationMode = PHPickerConfigurationAssetRepresentationModeCurrent;

    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:config];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)handleCancel {
    if (self.busy) return;

    // 自定义窗口会被立即销毁，这里先强引用住自身，避免后续访问野指针
    SJEditorViewController *keepAlive = self;
    BOOL customWindow = [SJWindowPresenter isUsingCustomWindow];
    if (keepAlive.onFinish) keepAlive.onFinish();
    if (!customWindow) {
        UIViewController *presenter = keepAlive.navigationController.presentingViewController ?: keepAlive.presentingViewController;
        [presenter dismissViewControllerAnimated:YES completion:nil];
    }
}

- (void)handleSave {
    if (self.busy) return;
    if (self.images.count == 0) {
        [self showToast:@"请先添加截图"];
        return;
    }

    self.busy = YES;
    [self setBusyOverlayVisible:YES text:@"正在生成…"];

    NSArray<UIImage *> *snapshot = [self.images copy];
    BOOL vertical = self.vertical;
    CGFloat gap = self.gapValue;
    UIColor *color = self.canvasColor;

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *image = [SJComposer composeImages:snapshot
                                          vertical:vertical
                                               gap:gap
                                   backgroundColor:color
                                      maxDimension:20000.0];
        if (!image) {
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self) return;
                self.busy = NO;
                [self setBusyOverlayVisible:NO text:nil];
                [self showToast:@"生成失败，请重试"];
            });
            return;
        }

        [SJComposer saveToPhotoLibrary:image completion:^(BOOL success, NSError * _Nullable error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) self = weakSelf;
                if (!self) return;
                self.busy = NO;
                [self setBusyOverlayVisible:NO text:nil];
                if (success) {
                    [self showToast:@"已保存到相册"];
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        [self handleCancel];
                    });
                } else {
                    [self presentSaveError:error image:image];
                }
            });
        }];
    });
}

- (void)setBusyOverlayVisible:(BOOL)visible text:(nullable NSString *)text {
    self.busyOverlay.hidden = !visible;
    if (text) self.busyLabel.text = text;
    if (visible) {
        [self.spinner startAnimating];
    } else {
        [self.spinner stopAnimating];
    }
}

- (void)presentSaveError:(nullable NSError *)error image:(UIImage *)image {
    NSString *message = error.localizedDescription ?: @"未知错误";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"保存失败"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"用分享方式保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[image] applicationActivities:nil];
        activity.popoverPresentationController.sourceView = self.view;
        activity.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2.0,
                                                                       self.view.bounds.size.height / 2.0, 1.0, 1.0);
        [self presentViewController:activity animated:YES completion:nil];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Toast

- (void)showToast:(NSString *)text {
    if (text.length == 0) return;

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.text = text;
    label.numberOfLines = 0;
    label.textAlignment = NSTextAlignmentCenter;
    label.textColor = [UIColor whiteColor];
    label.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
    label.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.86];
    label.layer.cornerRadius = 12.0;
    label.layer.cornerCurve = kCACornerCurveContinuous;
    label.clipsToBounds = YES;
    label.alpha = 0.0;

    CGSize fit = [label sizeThatFits:CGSizeMake(self.view.bounds.size.width - 80.0, CGFLOAT_MAX)];
    label.frame = CGRectMake(0, 0, fit.width + 32.0, fit.height + 20.0);
    label.center = CGPointMake(self.view.bounds.size.width / 2.0, self.view.bounds.size.height * 0.82);
    label.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleTopMargin;
    [self.view addSubview:label];

    [UIView animateWithDuration:0.18 animations:^{
        label.alpha = 1.0;
    } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.22 delay:1.3 options:UIViewAnimationOptionCurveEaseIn animations:^{
            label.alpha = 0.0;
        } completion:^(BOOL finished) {
            [label removeFromSuperview];
        }];
    }];
}

#pragma mark - Reorder

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    CGPoint point = [gesture locationInView:self.stripView];
    NSIndexPath *indexPath = [self.stripView indexPathForItemAtPoint:point];

    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
            if (indexPath) {
                [self.stripView beginInteractiveMovementForItemAtIndexPath:indexPath];
            }
            break;
        case UIGestureRecognizerStateChanged:
            [self.stripView updateInteractiveMovementTargetPosition:point];
            break;
        case UIGestureRecognizerStateEnded:
            [self.stripView endInteractiveMovement];
            break;
        default:
            [self.stripView cancelInteractiveMovement];
            break;
    }
}

#pragma mark - UICollectionView

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return (NSInteger)self.images.count;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    SJThumbCell *cell = (SJThumbCell *)[collectionView dequeueReusableCellWithReuseIdentifier:@"SJThumbCell" forIndexPath:indexPath];
    cell.thumbView.image = self.images[(NSUInteger)indexPath.item];
    cell.indexLabel.text = [NSString stringWithFormat:@"%ld", (long)(indexPath.item + 1)];

    __weak typeof(self) weakSelf = self;
    __weak SJThumbCell *weakCell = cell;
    cell.onDelete = ^{
        __strong typeof(weakSelf) self = weakSelf;
        __strong SJThumbCell *strongCell = weakCell;
        if (!self || !strongCell) return;
        NSIndexPath *current = [collectionView indexPathForCell:strongCell];
        if (current) [self deleteImageAtIndex:current.item];
    };
    return cell;
}

- (BOOL)collectionView:(UICollectionView *)collectionView canMoveItemAtIndexPath:(NSIndexPath *)indexPath {
    return YES;
}

- (void)collectionView:(UICollectionView *)collectionView moveItemAtIndexPath:(NSIndexPath *)sourceIndexPath toIndexPath:(NSIndexPath *)destinationIndexPath {
    if (sourceIndexPath.item >= (NSInteger)self.images.count) return;
    UIImage *image = self.images[(NSUInteger)sourceIndexPath.item];
    [self.images removeObjectAtIndex:(NSUInteger)sourceIndexPath.item];
    NSUInteger target = MIN((NSUInteger)destinationIndexPath.item, self.images.count);
    [self.images insertObject:image atIndex:target];

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        [self.stripView reloadData];
        [self updatePreview];
    });
}

#pragma mark - PHPicker

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (results.count == 0) return;

    NSMutableArray *slots = [NSMutableArray arrayWithCapacity:results.count];
    for (NSUInteger i = 0; i < results.count; i++) {
        [slots addObject:[NSNull null]];
    }

    dispatch_group_t group = dispatch_group_create();
    for (NSUInteger i = 0; i < results.count; i++) {
        PHPickerResult *result = results[i];
        NSItemProvider *provider = result.itemProvider;
        if (![provider canLoadObjectOfClass:[UIImage class]]) continue;

        dispatch_group_enter(group);
        [provider loadObjectOfClass:[UIImage class] completionHandler:^(id<NSItemProviderReading> _Nullable object, NSError * _Nullable error) {
            if ([object isKindOfClass:[UIImage class]]) {
                @synchronized (slots) {
                    if (i < slots.count) slots[i] = object;
                }
            }
            dispatch_group_leave(group);
        }];
    }

    __weak typeof(self) weakSelf = self;
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;

        NSInteger added = 0;
        @synchronized (slots) {
            for (id object in slots) {
                if ([object isKindOfClass:[UIImage class]]) {
                    [self.images addObject:(UIImage *)object];
                    added++;
                }
            }
        }
        if (added > 0) {
            [self reloadAll];
        } else {
            [self showToast:@"没有读取到图片"];
        }
    });
}

@end
