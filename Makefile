# GeoMask Pro Tweak - Theos Makefile
# 绕过 GeoMask StoreKit 2 订阅验证

THEOS_DEVICE_IP = localhost
THEOS_DEVICE_PORT = 2222
ARCHS = arm64
TARGET := iphone:clang:latest:14.0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = GeoMaskPro

# 源文件
GeoMaskPro_FILES = Tweak.xm SK2Patcher.m

# 编译选项
GeoMaskPro_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unused-function

# 框架
GeoMaskPro_FRAMEWORKS = Foundation UIKit StoreKit

include $(THEOS_MAKE_PATH)/tweak.mk

# 快速安装到设备
after-install::
	install.exec "killall -9 GeoMask" || true

