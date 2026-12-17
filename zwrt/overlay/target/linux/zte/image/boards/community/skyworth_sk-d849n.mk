# SPDX-License-Identifier: GPL-2.0-only
#
# Skyworth SK-D849N (China Mobile GPON/XG-PON ONU + MT7916AN Wi-Fi 6, vid=2):
# ZX279133, 512 MiB DDR, 256 MiB SPI-NAND (non-destructive dual-boot: stock
# kernel0/others/tags/usercfg/middleware/wlan preserved read-only; kernel1 32M
# @ 0x2200000 + ubi 96M @ 0x9c00000).
# 1x 2.5G RTL8226 (@ MDIO1 PHY5) + 3x 1G + USB + dual-band MT7916AN Wi-Fi 6.
# Wi-Fi uses next-branch native mt76 + WOE (zfp-woe-mtk) 0-CPU offload.
# Per-unit MT7916 calibration is extracted from read-only "wlan" partition by
# the board's own 11-mt7916-caldata hotplug (NOT zte-wlan-caldata).

define Device/skyworth_sk-d849n
  $(Device/zte-xgpon-onu-nand-ubi)
  DEVICE_VENDOR := Skyworth
  DEVICE_MODEL := SK-D849N
  DEVICE_DTS := zx279133-skyworth-d849n
  KERNEL_SIZE := 32768k
  DEVICE_PACKAGES += \
	wpad-openssl iw wifi-scripts wireless-regdb \
	kmod-mt7915e \
	kmod-nft-tproxy kmod-nft-socket kmod-inet-diag kmod-nf-conntrack-netlink \
	kmod-tcp-bbr \
	kmod-fs-ext4 kmod-fs-vfat kmod-fs-exfat kmod-fs-ntfs3 \
	kmod-nls-utf8 kmod-nls-cp437 kmod-nls-iso8859-1 \
	kmod-usb-net-rndis kmod-usb-net-cdc-ncm kmod-usb-net-cdc-ether
  SUPPORTED_DEVICES += skyworth,sk-d849n
endef
TARGET_DEVICES += skyworth_sk-d849n
