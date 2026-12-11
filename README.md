# 截图拼图 · ScreenshotJigsaw

iOS 越狱插件：在系统截图预览卡片旁加一个圆形「拼图」按钮，把当前截图和相册里的其他截图按顺序拼成一张长图，直接存回相册。

- 兼容 **iOS 15.0 – 17.3.1**
- 同时支持 **无根（rootless）** 与 **隐根（roothide）** 越狱
- 全程本地处理，不联网、不上传

---

## 功能

| 功能 | 说明 |
| --- | --- |
| 入口 | 截图后左下角预览卡片右侧出现圆形「拼图」按钮 |
| 自动带入 | 点击按钮时，当前这张截图已经在拼图列表里 |
| 多选添加 | 从相册一次多选，最多 30 张，保持选择顺序 |
| 顺序调整 | 长按缩略图拖动排序，点右上角 × 删除 |
| 拼接方向 | 纵向长图 / 横向长图 |
| 间距 | 无 / 小（8px）/ 中（16px）/ 大（28px） |
| 背景色 | 白 / 黑 / 灰 |
| 实时预览 | 改参数即时重绘预览 |
| 输出 | 最长边 20000px，自动限制 40MP 防止内存爆掉 |
| 保存 | 一键写入相册（仅需「添加照片」权限） |

---

## 兼容性

| 项目 | 支持范围 |
| --- | --- |
| iOS | 15.0 – 17.3.1 |
| 越狱环境 | Dopamine 2（rootless）、palera1n rootless、roothide Bootstrap（隐根） |
| 设备架构 | arm64 切片，A12 及以上（arm64e）设备由 dyld 以兼容模式加载 |
| 注入进程 | `ScreenshotServicesService`（主），`SpringBoard`（兜底） |
| 包格式 | `iphoneos-arm64`（rootless）/ `iphoneos-arm64e`（roothide） |

> iOS 17.4 及以上未做验证；如系统改动了截图服务类名，按钮可能不出现，此时插件不会影响系统其他功能。

---

## 安装

### 无根（rootless）

1. 下载 `ScreenshotJigsaw-rootless.deb`
2. 用 Sileo / Zebra 安装，或 `dpkg -i` 安装
3. 注销或重启用户空间（respring）

### 隐根（roothide）

1. 下载 `ScreenshotJigsaw-roothide.deb`
2. 直接安装；若使用 roothide Bootstrap，也可安装 rootless 包后由 Patcher 转换
3. 注销或重启用户空间

依赖：`ellekit` 或 `mobilesubstrate`（两个包已声明二选一）。

---

## 使用

1. 按侧边键 + 音量加截图
2. 屏幕左下角出现截图缩略图，**缩略图右侧**有一个圆形拼图按钮
3. 点击按钮 → 打开拼图面板，当前截图已自动加入
4. 点「添加截图」从相册多选；长按缩略图可拖动排序
5. 选择方向 / 间距 / 背景，确认预览
6. 点「保存到相册」

截图浮层几秒后会自动消失，但拼图面板在独立窗口里，不会被一起关掉。

---

## 编译

需要 [Theos](https://github.com/theos/theos) 与 iOS SDK（建议 iPhoneOS16.5.sdk 或更高）。

```bash
export THEOS=$HOME/theos

# 无根
make clean
make package THEOS_PACKAGE_SCHEME=rootless FINALPACKAGE=1

# 隐根
make clean
make package THEOS_PACKAGE_SCHEME=roothide FINALPACKAGE=1
```

产物在 `packages/` 目录。

也可以直接运行：

```bash
./build.sh
```

---

## 实现原理

```
ScreenshotServicesService
├── hook SSSScreenshotViewController
│   ├── viewDidAppear:        在预览卡片旁挂载按钮
│   ├── viewDidLayoutSubviews 跟随卡片位置重排
│   └── viewWillDisappear:    卡片消失时摘除按钮
├── 取当前截图：KVC + 视图树中面积最大的 UIImageView
├── 点击按钮 → 独立 UIWindow（windowLevel = Alert + 2000）
└── SJEditorViewController
    ├── PHPicker 多选（无需相册读取权限）
    ├── SJComposer 用 UIGraphicsImageRenderer 拼接
    └── PHPhotoLibrary add-only 写入相册
```

几个关键取舍：

- **独立 UIWindow**：截图浮层会自动淡出，如果直接 present 在截图服务控制器上，面板会被一起销毁。
- **PHPicker 而不是 PHImageManager**：PHPicker 在独立进程选择，不需要「读取相册」权限描述，避免注入进程因缺少 `NSPhotoLibraryUsageDescription` 被系统杀掉。
- **40MP 上限**：截图服务进程内存配额比 App 小，输出过大容易 OOM，超过时自动等比缩放。
- **弱引用宿主**：按钮通过弱引用盒子持有控制器，浮层销毁后不会留下悬垂指针。
- **只出 arm64 切片**：Linux 交叉工具链的 clang 无法生成 arm64e ABI v2（ptrauth）代码，强行编 arm64e 会被系统按 v2 规则调用而触发指针认证崩溃。arm64 切片在 arm64e 设备上由 dyld 以兼容模式加载，功能与稳定性都正常。若在 macOS + Xcode 下编译，可用 `make ARCHS="arm64 arm64e"` 得到原生 arm64e 版本。

---

## 目录结构

```
ScreenshotJigsaw/
├── Makefile
├── control
├── ScreenshotJigsaw.plist        # 注入进程过滤
├── Tweak.xm                      # 动态 hook 入口
├── Jigsaw/
│   ├── SJHookManager.{h,m}       # 按钮挂载 / 布局 / 取截图
│   ├── SJWindowPresenter.{h,m}   # 独立窗口承载面板
│   ├── SJEditorViewController.{h,m} # 拼图面板 UI
│   └── SJComposer.{h,m}          # 拼接算法 + 相册保存
├── build.sh
└── README.md
```

---

## 常见问题

**按钮没出现？**
确认越狱环境已注入 `ScreenshotServicesService`；装完插件后需要 respring。iOS 17.4+ 未适配。

**保存失败？**
系统截图服务通常已有相册写入权限。若被拒绝，面板会提供「用分享方式保存」的兜底入口，可在分享面板里选「存储图像」。

**拼图顺序不对？**
列表顺序就是拼接顺序，长按缩略图拖动即可调整；从相册选择时按点选先后排序。

**支持实况照片 / HEIC？**
PHPicker 以 UIImage 形式读取，HEIC 会自动解码；实况照片只取静帧。

---

## 免责声明

本项目仅供学习与个人研究使用。修改系统行为存在风险，请自行评估并承担后果；请遵守所在地区法律法规。作者不对任何设备损坏或数据丢失负责。

## License

MIT
