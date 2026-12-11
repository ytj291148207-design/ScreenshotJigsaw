export TARGET = iphone:clang:latest:15.0
# 只出 arm64：Linux 上的交叉 clang 无法正确生成 arm64e ABI v2（ptrauth）代码，
# 强行编 arm64e 会在 A12+ 设备的 arm64e 进程里触发指针认证崩溃。
# arm64 切片在 arm64e 设备上由 dyld 以兼容模式加载，功能完全正常。
export ARCHS = arm64
export THEOS_PACKAGE_SCHEME ?= rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = ScreenshotJigsaw

ScreenshotJigsaw_FILES = Tweak.xm \
	Jigsaw/SJHookManager.m \
	Jigsaw/SJWindowPresenter.m \
	Jigsaw/SJEditorViewController.m \
	Jigsaw/SJComposer.m

ScreenshotJigsaw_CFLAGS = -fobjc-arc
ScreenshotJigsaw_FRAMEWORKS = UIKit Foundation Photos PhotosUI CoreGraphics QuartzCore
ScreenshotJigsaw_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk
