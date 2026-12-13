#!/bin/bash
# SwiptFloat 一键打包脚本 —— 在 macOS 上运行（Windows 无法编译 iOS tweak）
# 用法：  chmod +x build-on-mac.sh && ./build-on-mac.sh
# 产出：  ./packages/com.pcxx.swipfloat_0.0.1_iphoneos-arm64.deb
set -euo pipefail

cd "$(dirname "$0")"

say() { printf '\033[1;36m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; exit 1; }

say "检查 Theos ..."
if [ -z "${THEOS:-}" ]; then
    for candidate in "$HOME/theos" "/opt/theos" "/usr/local/theos"; do
        if [ -d "$candidate" ]; then export THEOS="$candidate"; break; fi
    done
fi
[ -n "${THEOS:-}" ] || die "未找到 Theos。请先安装： bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/theos/theos/master/bin/install-theos)\""
[ -f "$THEOS/makefiles/common.mk" ] || die "THEOS=$THEOS 不是有效的 Theos 目录（缺 makefiles/common.mk）"
say "THEOS = $THEOS"

say "检查 iOS SDK ..."
sdk=""
if [ -n "${SDKROOT:-}" ] && [ -d "$SDKROOT" ]; then
    sdk="$SDKROOT"
else
    # Theos 把 SDK 放在 $THEOS/sdks
    while IFS= read -r d; do sdk="$d"; done < <(find "$THEOS/sdks" -maxdepth 1 -type d -name 'iPhoneOS*.sdk' 2>/dev/null | sort -V)
fi
[ -n "$sdk" ] || die "未找到 iPhoneOS SDK。请把 iPhoneOS16.x.sdk 放到 $THEOS/sdks/ 下，或设置 SDKROOT。"
say "SDK = $sdk"

say "检查打包工具 ..."
command -v dpkg-deb >/dev/null 2>&1 || die "缺少 dpkg-deb（Theos 自带，或用 Homebrew 安装 dpkg）"

say "检查注入过滤器 ..."
[ -f SwiptFloat.plist ] || die "缺 SwiptFloat.plist（限定只注入 SpringBoard）"

export THEOS_PACKAGE_SCHEME=rootless
export TARGET="iphone:clang:16.5:15.0"

say "清理旧产物 ..."
make clean >/dev/null 2>&1 || true
rm -rf packages

say "编译并打包 ..."
make -j"$(sysctl -n hw.ncpu 2>/dev/null || echo 2)" package

deb=$(find packages -maxdepth 1 -name '*.deb' -type f 2>/dev/null | head -1)
[ -n "$deb" ] || die "make package 结束但没找到 .deb"
say "完成：$deb"
printf '\n传到手机后执行：\n  dpkg -i %s\n  killall -9 SpringBoard\n' "$(basename "$deb")"
