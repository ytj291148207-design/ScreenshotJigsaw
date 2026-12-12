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
| 注入进程 | `SpringBoard`（主，按钮与浮层）+ `ScreenshotServicesService`（只记录日志，便于排障） |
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
SpringBoard（屏幕上的东西都在这里）
├── 三重信号判断「刚截图了」
│   ├── UIApplicationUserDidTakeScreenshotNotification
│   ├── hook SBScreenShotter / SBScreenshotManager 里所有含 "creenshot" 的 void 方法
│   └── hook UIWindow setHidden:，有新窗口显示就扫一次视图层级
├── 找到截图界面：在窗口视图树里找类名含 SSSScreenshot / ScreenshotView / Ditto 的视图
├── 按钮挂在 SpringBoard 顶层窗口上（不在截图进程里，所以一定看得见、点得到）
│   ├── 缩略图态：贴卡片右侧垂直居中
│   ├── 全屏编辑态：贴右侧垂直居中
│   └── 找不到卡片：固定在左下角缩略图上方
├── 点击 → 独立 UIWindow 模态展示拼图面板
└── SJEditorViewController
    ├── PHPicker 多选（无需相册读取权限）
    ├── SJComposer 用 UIGraphicsImageRenderer 拼接
    └── PHPhotoLibrary add-only 写入相册
```

几个关键取舍：

- **按钮放在 SpringBoard，不放在截图服务进程里**：截图 UI 跑在 `ScreenshotServicesService`，那个进程的视图只作为远程图层被渲染，往里加子视图不会出现在屏幕上。放到 SpringBoard 的窗口里则一定可见、一定可点。
- **不依赖私有类名**：截图宿主类名跨版本会改（`SSSScreenshotsViewController` 就比 `SSSScreenshotViewController` 多一个字母 s）。这里只用类名做「加分项」，找不到也不影响按钮出现。
- **三重信号**：任一命中就会启动 14 秒的定位循环，避免某个系统版本上单一入口失效。
- **不链接 substrate**：swizzle 用 `method_setImplementation` 自己做，避免某些越狱环境缺 `CydiaSubstrate.framework` 时整个 dylib 加载失败。
- **PHPicker 而不是 PHImageManager**：PHPicker 在独立进程选择，不需要「读取相册」权限描述，避免注入进程因缺少 `NSPhotoLibraryUsageDescription` 被系统杀掉。
- **40MP 上限**：输出过大容易 OOM，超过时自动等比缩放。
- **只出 arm64 切片**：Linux 交叉工具链的 clang 无法生成 arm64e ABI v2（ptrauth）代码，强行编 arm64e 会被系统按 v2 规则调用而触发指针认证崩溃。arm64 切片在 arm64e 设备上由 dyld 以兼容模式加载，功能与稳定性都正常。若在 macOS + Xcode 下编译，可用 `make ARCHS="arm64 arm64e"` 得到原生 arm64e 版本。

---

## 目录结构

```
ScreenshotJigsaw/
├── Makefile
├── control
├── ScreenshotJigsaw.plist        # 注入进程过滤
├── Tweak.xm                      # 注入入口，启动窗口扫描器
├── Jigsaw/
│   ├── SJOverlayController.{h,m} # 找截图窗口 / 挂载与布局按钮 / 取截图
│   ├── SJWindowPresenter.{h,m}   # 独立窗口承载面板
│   ├── SJEditorViewController.{h,m} # 拼图面板 UI
│   └── SJComposer.{h,m}          # 拼接算法 + 相册保存
├── build.sh
└── README.md
```

---

## 常见问题

**按钮没出现？**

先确认装的是对应越狱类型的包（rootless 装 `-rootless.deb`，roothide 装 `-roothide.deb`），装完 respring。

**respring 之后 1.5 秒，屏幕顶部会弹一条「拼图插件已加载 · 截图后看左下角」**：

- 看到了 → 插件已在 SpringBoard 里工作，截一张图，按钮会出现在缩略图旁边
- 没看到 → 插件根本没被注入，和按钮逻辑无关，先查包类型 / 注入器

| 日志内容 | 含义 |
| --- | --- |
| 文件不存在 | 插件没被注入：包类型装错，或注入器没加载 dylib |
| `injected into SpringBoard` | 已进入 SpringBoard 进程 |
| `v1.1.0 loaded, process=SpringBoard` | 控制器启动 |
| `window watcher installed (ok)` | 窗口信号已安装 |
| `overlay window ready` 或 `button attached to ...` | 按钮已挂到窗口上 |
| `screenshot notification` | 收到了系统截图通知 |
| `button tapped` | 按钮可以正常点击 |

日志在 `/var/mobile/Library/Logs/ScreenshotJigsaw.log`，用 Filza 打开。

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
