# SPDX-License-Identifier: GPL-2.0-only

define KernelPackage/mt7915e-intree
  SUBMENU:=Wireless Drivers
  TITLE:=MediaTek MT7915/MT7916 PCIe wireless driver (Linux 7.3 in-tree)
  DEPENDS:=@TARGET_zte_zx279133 +wireless-regdb +kmod-crypto-arc4 +@DRIVER_11AC_SUPPORT +@DRIVER_11AX_SUPPORT
  KCONFIG:= \
	CONFIG_CRYPTO_LIB_AES_CBC_MACS=y \
	CONFIG_CRYPTO_CCM=y \
	CONFIG_CRYPTO_GCM=y \
	CONFIG_WLAN=y \
	CONFIG_WLAN_VENDOR_MEDIATEK=y \
	CONFIG_CFG80211=m \
	CONFIG_CFG80211_CERTIFICATION_ONUS=y \
	CONFIG_CFG80211_REQUIRE_SIGNED_REGDB=n \
	CONFIG_MAC80211=m \
	CONFIG_MAC80211_LEDS=y \
	CONFIG_MT76_CORE=m \
	CONFIG_MT76_LEDS=y \
	CONFIG_MT76_CONNAC_LIB=m \
	CONFIG_MT7915E=m
  FILES:= \
	$(LINUX_DIR)/net/wireless/cfg80211.ko \
	$(LINUX_DIR)/net/mac80211/mac80211.ko \
	$(LINUX_DIR)/drivers/net/wireless/mediatek/mt76/mt76.ko \
	$(LINUX_DIR)/drivers/net/wireless/mediatek/mt76/mt76-connac-lib.ko \
	$(LINUX_DIR)/drivers/net/wireless/mediatek/mt76/mt7915/mt7915e.ko
  AUTOLOAD:=$(call AutoLoad,90,cfg80211 mac80211 mt76 mt76-connac-lib mt7915e)
endef

$(eval $(call KernelPackage,mt7915e-intree))
