# Skyworth SK-D849N ZWRT / ImmortalWrt (Linux 7.3.8 + Native PON + MT7916 Wi-Fi 6)

中国移动 **创维 SK-D849N** (`ZX279133` 双核 A53 @ 1.0 GHz + 512 MiB DDR3 + 256 MiB SPI-NAND + 2.5G RTL8221B + GN28L95 BOSA + MT7916AN 双频 Wi-Fi 6) 的 **ZWRT (ImmortalWrt 25.12.1 + Linux 7.3.8)** 完整适配项目.

本项目基于 [fxfall/ZWRT](https://github.com/fxfall/ZWRT), 移植并合入了自研主线 `pcie-zx279133` 驱动、Linux 7.3 树内 `mt7915e` Wi-Fi 6 无线栈以及本机出厂射频校准热插拔提取机制, 并保持 **无损双系统方案**: 完整保留原厂 `u-boot` / `kernel0` / `others` / `parameter tags` / `usercfg` / `middleware` / `wlan` 等所有关键分区 (`read-only`), 仅使用原厂空闲的 `kernel` (`0x2200000`, 32 MiB) 与 `ubi` (`0x9c00000`, 96 MiB), 随时可在 U-Boot 一条命令切回原厂系统.

---

## 功能支持状态 (v2.0.0)

| 模块 | 状态 | 说明 |
| --- | --- | --- |
| CPU / 内存 / NAND | 正常 | ZX279133 2x Cortex-A53 @ 1.0 GHz, 512 MiB DDR3, 256 MiB SPI-NAND, 片内温度传感器 |
| 文件系统 (UBI + SquashFS) | 正常 | `SquashFS-XZ` 只读根 (`/rom`, 9.0 MiB) + `UBIFS` 自动扩容可写 `/overlay` (~70.7 MiB), 坏块跳过 + 磨损均衡 + `firstboot` |
| 原生光口 PON + BOSA | 正常 | 原生 `/dev/zte-pon` (10G XG-PON / GPON / 10G-EPON) + `GN28L95` I2C DDM (`0x50`/`0x51`) + `luci-app-zte-pon` 中文管理界面 |
| 有线网络 & NPU 硬件加速 | 正常 | 1x 2.5G (`RTL8221B`, LAN1) + 3x 1G (LAN2-4), 自动读取原厂 MAC; `fw4` 默认开启 `flags offload` NPU 硬件流表 + Smart SQM (`luci-app-zte-sqm`) |
| 硬件加解密与随机数 | 正常 | BTTL SEC 硬件加解密引擎 (`/dev/crypto`) + 硬件 TRNG 真随机数 |
| PCIe 与 Wi-Fi 6 (MT7916AN) | 正常 | 自研 `pcie-zx279133` 主线驱动 + 原生 PCIe MSI 边沿中断 + Linux 7.3.8 树内 `mt7915e`; 2.4G `HE20` + 5G `HE80`/`HE160` (`CN` 国家码已解锁, 28 dBm); 内置双核 IRQ 分核 (`mt7915e-hif` -> CPU1) 与全口 RPS / Packet Steering 调优 |
| 本机出厂校准 & 真实 MAC | 自动 | 启动时通过 `/etc/hotplug.d/firmware/11-mt7916-caldata` 自动从原厂只读 `wlan` 分区提取本机 4 KiB `MT7916_EEPROM.bin`, 保留独立射频校准与真实 MAC |
| 预装实用内核模块 | 内置 | `kmod-npu-tun`, `kmod-wireguard`, `kmod-nft-tproxy`, `kmod-nft-socket`, `kmod-nft-fullcone`, `kmod-tcp-bbr`, `kmod-fs-{ext4,vfat,exfat,ntfs3}`, `kmod-usb-net-{rndis,cdc-ncm,cdc-ether}` |
| LED 指示灯与 USB | 正常 | 电源 / PON / LOS / 网络 / LAN1-4 / WLAN / WPS / USB 全部映射; USB 2.0/3.0 主控与 U 盘存储正常 |
| `sysupgrade` 在线升级 | 正常 | 支持 LuCI 网页与 SSH `sysupgrade` 一键升级 (`sk-d849n-zwrt-sysupgrade.bin`), 不触碰原厂分区 |
| 语音 FXS | 未启用 | 暂无开源驱动 |

---

## 刷机前准备

1. **硬件确认**: 仅适用于 **Skyworth SK-D849N** (`non secure boot`, `ZX279133`, `MT7916AN`, 256 MiB SPI-NAND).
2. **强烈建议先完整备份原厂分区** (特别是 `boot`, `kernel0`, `others`, `parameter tags`, `usercfg`, `middleware`, `wlan`).
3. 从 [Releases](https://github.com/nianqing126/sk-d847n-sw-build/releases) 下载对应固件并核对 `SHA256SUMS`:
   - `sk-d849n-zwrt-initramfs.itb`: 首次刷机用内存启动镜像 (不写 Flash)
   - `sk-d849n-zwrt-sysupgrade.bin`: 正式双系统刷入 / 后续在线升级镜像

---

## 安装方式 A: 原厂系统首次刷入无损双系统 (推荐, 全程自动处理坏块)

1. 接好 3.3V USB-TTL (`115200 8N1`), 电脑网线接 **LAN1 (2.5G 口)**, 电脑 IP 设为 `192.168.1.12/24`, 启动 TFTP 服务器并将 `sk-d849n-zwrt-initramfs.itb` 放入 TFTP 根目录.
2. 上电并在串口看到 `Hit any key to stop autoboot` 时按回车进入 U-Boot (`=>`), 用 TFTP 启动内存系统:
   ```text
   setenv ipaddr 192.168.1.1
   setenv serverip 192.168.1.12
   tftpboot 0x84000000 sk-d849n-zwrt-initramfs.itb
   bootm 0x84000000
   ```
3. 等待进入 ImmortalWrt 后, 将 `sk-d849n-zwrt-sysupgrade.bin` 上传到设备的 `/tmp/` 目录 (可用 `scp -O` 或浏览器打开 `http://192.168.1.1` -> `系统` -> `备份与升级`), 执行刷写:
   ```bash
   sysupgrade -n /tmp/sk-d849n-zwrt-sysupgrade.bin
   ```
   *(会自动把内核写入 `kernel @ 0x2200000`, 并在 `ubi @ 0x9c00000` 创建 `rootfs` + `rootfs_data` UBI 卷, 不触碰任何原厂分区.)*
4. 刷写完成后设备自动重启, 再次在串口拦截一次 U-Boot (`=>`), 配置双系统启动环境变量并保存:
   ```text
   setenv boot_stock "$bootcmd"
   setenv boot_imm 'nand read 0x84000000 0x2200000 0x1000000; bootm 0x84000000'
   setenv bootcmd 'run boot_imm'
   saveenv
   run boot_imm
   ```
5. 完成! 之后断电上电即自动从 NAND 启动 ZWRT (`http://192.168.1.1`, `root` 默认无密码).

---

## 安装方式 B: 从 v1.2.x 无痛升级到 v2.0.0 (无需再接 TTL)

因为 v2.0.0 延续了与 v1.2.x 完全一致的 `kernel @ 0x2200000` + `ubi @ 0x9c00000` 分区偏移:

- **注意**: 若 v1.2.x 的 `boot_imm` 中 `nand read` 长度小于 `0x900000` (如 `0xa00000` = 10 MiB 已足够加载当前 8.0 MiB 内核, 无需修改 U-Boot 变量).
- 直接上传 `sk-d849n-zwrt-sysupgrade.bin` 并执行 **不保留配置升级** (跨分支架构变更必须 `-n`):
  ```bash
  sysupgrade -n /tmp/sk-d849n-zwrt-sysupgrade.bin
  ```
  或在 LuCI `系统` -> `备份与升级` 上传并**取消勾选"保留配置"**.

---

## 注意事项 / 常见问题 (FAQ)

### 使用电口 (`lan1`~`lan4`) 拨号 PPPoE 时, Wi-Fi 正常但有线 HTTP/HTTPS 卡死

- **原因**: ZX279133 NPU 硬件微码在光猫多口模式 (`multi_port_mode`) 下仅支持 `pon` 光口做 PPPoE 硬件封装与解封装. 当使用电口 (`lan1`~`lan4`) 作为 WAN 拨号 PPPoE 并开启默认 **硬件流量卸载** (`flow_offloading_hw='1'`) 时, 有线流在握手完成后可能触发半边流误卸载导致 HTTPS 超时黑洞 (Wi-Fi 不经过硬件流表所以不受影响).
- **解决方法**: 关闭 **硬件流量卸载**, 仅保留 **软件流量卸载** (`flow_offloading='1'`, 双核 A53 跑软件流表即可轻松吃满千兆电口 PPPoE):
  - **LuCI 网页**: `网络` -> `防火墙` -> `路由/NAT 卸载` -> 保留勾选「软件流量卸载」, **取消勾选「硬件流量卸载」**, 点击保存并应用.
  - **SSH 命令行**:
    ```bash
    uci set firewall.@defaults[0].flow_offloading_hw='0'
    uci commit firewall
    /etc/init.d/firewall restart
    ```
- *(注: 若使用 `pon` 光口拨号 PPPoE, 或电口 WAN 采用 DHCP / 静态 IP 上网而非 PPPoE, 则可保持硬件流量卸载开启.)*

---

## 一键回退原厂系统

在 U-Boot 命令行中执行:

- **临时启动一次原厂系统**:
  ```text
  run boot_stock
  ```
- **永久恢复默认启动原厂系统**:
  ```text
  setenv bootcmd 'run boot_stock'
  saveenv
  reset
  ```

---

## 从源码复现编译

在 Ubuntu 24.04 / Fedora 等 Linux 环境下运行:

```bash
chmod +x scripts/build-zwrt.sh
ZWRT_REF=latest ./scripts/build-zwrt.sh      # 最新 next 提交，仅启用 SMP（关闭 WOE/D15）
ZWRT_REF=latest-woe ./scripts/build-zwrt.sh  # 最新 next 提交，WOE 硬件加速 + SMP
ZWRT_REF=author ./scripts/build-zwrt.sh      # 原作者固定提交 a7cadb833aaa（2026-12-03，仅 SMP）
```

脚本会按 `ZWRT_REF` 拉取 `fxfall/ZWRT` 对应基线（`author`=原作者固定提交 `a7cadb833aaa82de3d399e8c871a3a13ad7b1568`；`latest`=next 分支最新 HEAD 且仅启用 SMP；`latest-woe`=next 分支最新 HEAD 并保留 WOE/D15 硬件加速；也可直接传 commit SHA），按基线代际自动选用兼容的 DTS/board/defconfig 与 PCIe overlay，应用 `zwrt/patches/` 与 `zwrt/overlay/`，编译并输出全部固件与 `SHA256SUMS` 到 `out/`。

> `latest` 的「仅启用 SMP」= 关闭 WOE 0-CPU 无线卸载（把树内补丁的 `zte_woe_en` 默认值翻成 `false`）并关闭 NPU D15（`wifi_d15_en=N`），Wi-Fi 回落 `linux-sw-only`；同时保留双核 IRQ 亲和性（`mt7915e-hif`→CPU1）与全口 RPS=3 调优。需要硬件加速就选 `latest-woe` 或本地传 `WOE_MODE=woe`。

### GitHub Actions 手动编译

仅支持在 Actions 页面手动触发（`workflow_dispatch`），可填写：

- `zwrt_ref`：`latest`（最新 next 提交，仅启用 SMP）/ `latest-woe`（最新 next 提交，WOE 硬件加速+SMP）/ `author`（原作者提交，仅 SMP）
- `version`：版本号（如 `v20261217-test`，用于固件包与 Release）
- `changelog`：本次更新内容（写入 VERSION.txt / CHANGELOG.txt 和 Release 说明）

---

## 致谢

- [fxfall/ZWRT](https://github.com/fxfall/ZWRT) — ZX279133 主线 Linux 7.3 移植、原生 PON/BOSA、NPU Offload/SQM 与 BTTL SEC 驱动
- [ImmortalWrt](https://github.com/immortalwrt/immortalwrt) & [OpenWrt](https://github.com/openwrt/openwrt)
- `docs/zx279133_pcie_spec.md` — ZX279133 双口 PCIe 控制器逆向笔记
