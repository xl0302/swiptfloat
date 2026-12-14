# SwiptFloat — Theos Makefile
# 目标环境: iPhone X (A11) / iOS 16.7.16 / Dopamine rootless / ElleKit
# 注入目标: UC 浏览器（filter 见 SwiptFloat.plist）
#
# 编译(需要 macOS + Theos + iOS 16 SDK):
#   make package        # 生成 packages/com.pcxx.swipfloat_0.0.1_iphoneos-arm64.deb
# 安装:
#   scp deb 到手机: dpkg -i --force-depends com.pcxx.swipfloat_*.deb
#   然后完全退出 UC 再重新打开（已运行的 UC 不会自动加载 dylib）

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
SwiptFloat_FILTERS    = SwiptFloat.plist
# SFConfig.m 用 sqlite3 直接读 Swipt 的 preferences 库
SwiptFloat_LIBRARIES  = sqlite3

include $(THEOS_MAKE_PATH)/tweak.mk

# 注入目标是 UC，不是 SpringBoard；把 UC 杀掉让下次打开时重新加载 tweak。
after-install::
	install.exec "killall -9 UCBrowser 2>/dev/null || killall -9 UCMobile 2>/dev/null || true"
