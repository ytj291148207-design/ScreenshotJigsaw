#!/usr/bin/env bash
# 一键构建 rootless + roothide 两种包
#
# rootless 用官方 theos；roothide 必须用 roothide 分支的 theos：
#   git clone --recursive https://github.com/roothide/theos.git ~/theos-roothide
# 然后：
#   THEOS_ROOTHIDE=~/theos-roothide ./build.sh
set -euo pipefail

export THEOS="${THEOS:-$HOME/theos}"
THEOS_ROOTHIDE="${THEOS_ROOTHIDE:-}"
cd "$(dirname "$0")"

if [ ! -d "$THEOS" ]; then
	echo "找不到 Theos：$THEOS"
	echo "请先安装 Theos，或设置 THEOS 环境变量指向 Theos 目录。"
	exit 1
fi

mkdir -p dist

echo "==> 构建 rootless"
make clean >/dev/null
make package THEOS_PACKAGE_SCHEME=rootless FINALPACKAGE=1
cp "$(ls -t packages/*.deb | head -n 1)" "dist/ScreenshotJigsaw-rootless.deb"
echo "==> 输出 dist/ScreenshotJigsaw-rootless.deb"

if [ -n "$THEOS_ROOTHIDE" ] && [ -d "$THEOS_ROOTHIDE" ]; then
	echo "==> 构建 roothide"
	make clean >/dev/null
	THEOS="$THEOS_ROOTHIDE" make package THEOS_PACKAGE_SCHEME=roothide FINALPACKAGE=1
	cp "$(ls -t packages/*.deb | head -n 1)" "dist/ScreenshotJigsaw-roothide.deb"
	echo "==> 输出 dist/ScreenshotJigsaw-roothide.deb"
else
	echo "!! 未设置 THEOS_ROOTHIDE，跳过 roothide 包"
	echo "   roothide 需要 roothide 分支的 theos：https://github.com/roothide/theos"
fi

echo "全部完成："
ls -lh dist
