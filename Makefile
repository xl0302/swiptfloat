# SwiptFloat — Theos Makefile
# 目标环境: iPhone X (A11) / iOS 16.7.16 / palera1n rootless / ElleKit
#
# 编译(需要 macOS + Theos + iOS 16 SDK):
#   make package        # 生成 packages/com.pcxx.swipfloat_0.0.1_iphoneos-arm64.deb
# 安装:
#   scp 上面的 deb 到手机: dpkg -i com.pcxx.swipfloat_*.deb ; killall -9 SpringBoard

# rootless 越狱必须加这一行，deb 会装到 /var/jb/ 下
export THEOS_PACKAGE_SCHEME = rootless

# 最后一个字段是 minimum deployment target；iOS 16.7 设备用 15.0 即可覆盖
TARGET := iphone:clang:16.5:15.0
ARCHS  = arm64

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = SwiptFloat

SwiptFloat_FILES      = Tweak.x SFConfig.m SFMCPClient.m SFServiceStatus.m SFFloatingButton.m
SwiptFloat_CFLAGS     = -fobjc-arc -Wno-deprecated-declarations -Wno-objc-root-class
SwiptFloat_FRAMEWORKS = UIKit Foundation
# SFConfig.m 用 sqlite3 直接读 Swipt 的 preferences 库
SwiptFloat_LIBRARIES  = sqlite3

include $(THEOS_MAKE_PATH)/tweak.mk

after-install::
	install.exec "killall -9 SpringBoard || true"
