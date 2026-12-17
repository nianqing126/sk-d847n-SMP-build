#!/usr/bin/env bash
# Reproducible ZWRT build script for Skyworth SK-D849N (China Mobile)
#
# ZWRT_REF selects which upstream fxfall/ZWRT baseline to build:
#   author     -> 原作者固定提交 a7cadb833aaa (2026-12-03)，旧基线树内无 WOE，仅 SMP 调优
#   latest     -> next 分支最新 HEAD，仅启用 SMP 调优（WOE 0-CPU 卸载与 NPU D15 关闭，
#                 Wi-Fi 回退 linux-sw-only）
#   latest-woe -> next 分支最新 HEAD，WOE/D15 硬件加速 + SMP 调优（等价于稳定版加速策略）
#   <sha>      -> 也可直接传任意 commit SHA / 分支 / tag（按树内是否已有 242 PCIe 补丁自动判定代际），
#                 默认仅 SMP；需要 WOE 时显式传 WOE_MODE=woe
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="${WORK_DIR:-$ROOT_DIR/build/zwrt}"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/out}"

ZWRT_REPO="${ZWRT_REPO:-https://github.com/fxfall/ZWRT.git}"
ZWRT_AUTHOR_COMMIT="a7cadb833aaa82de3d399e8c871a3a13ad7b1568"
ZWRT_REF="${ZWRT_REF:-latest}"
WOE_MODE="${WOE_MODE:-}"
JOBS="${JOBS:-$(nproc)}"

mkdir -p "$(dirname "$WORK_DIR")" "$OUT_DIR"

if [ ! -d "$WORK_DIR/.git" ]; then
    echo "==> Initializing ZWRT repo..."
    mkdir -p "$WORK_DIR"
    git -C "$WORK_DIR" init
    git -C "$WORK_DIR" remote add origin "$ZWRT_REPO"
fi

echo "==> Fetching ZWRT refs from $ZWRT_REPO ..."
git -C "$WORK_DIR" fetch origin --tags '+refs/heads/*:refs/remotes/origin/*'

case "$ZWRT_REF" in
  author|pinned|legacy)
    ZWRT_COMMIT="$ZWRT_AUTHOR_COMMIT"
    WOE_MODE="${WOE_MODE:-smp-only}"
    echo "==> Baseline: AUTHOR pinned commit $ZWRT_COMMIT (WOE_MODE=$WOE_MODE)"
    ;;
  latest-woe|next-woe)
    ZWRT_COMMIT="$(git -C "$WORK_DIR" rev-parse refs/remotes/origin/next)"
    WOE_MODE="${WOE_MODE:-woe}"
    echo "==> Baseline: LATEST next HEAD $ZWRT_COMMIT (WOE_MODE=$WOE_MODE)"
    ;;
  latest|next)
    ZWRT_COMMIT="$(git -C "$WORK_DIR" rev-parse refs/remotes/origin/next)"
    WOE_MODE="${WOE_MODE:-smp-only}"
    echo "==> Baseline: LATEST next HEAD $ZWRT_COMMIT (WOE_MODE=$WOE_MODE)"
    ;;
  *)
    ZWRT_COMMIT="${ZWRT_COMMIT:-$ZWRT_REF}"
    WOE_MODE="${WOE_MODE:-smp-only}"
    echo "==> Baseline: CUSTOM ref $ZWRT_COMMIT (WOE_MODE=$WOE_MODE)"
    ;;
esac

case "$WOE_MODE" in
  smp-only|woe) ;;
  *)
    echo "ERROR: invalid WOE_MODE='$WOE_MODE' (expected smp-only or woe)" >&2
    exit 1
    ;;
esac

echo "==> Checking out ZWRT commit $ZWRT_COMMIT ..."
git -C "$WORK_DIR" checkout -f "$ZWRT_COMMIT"
git -C "$WORK_DIR" clean -fd -e dl -e .ccache

# 判定基线代际：next（2026-12 之后）树内已自带 PCIe（242 补丁）；作者 12-03 提交没有，需要作者的 PCIe overlay。
if [ -e "$WORK_DIR/target/linux/zte/patches-7.3/242-pci-zx279133-pcie.patch" ]; then
    BASELINE_KIND="next"
else
    BASELINE_KIND="author"
fi
echo "==> Baseline kind: $BASELINE_KIND"

# Record the exact baseline used into out/ for traceability.
mkdir -p "$OUT_DIR"
{
    echo "ZWRT_REF=$ZWRT_REF"
    echo "ZWRT_COMMIT=$ZWRT_COMMIT"
    echo "BASELINE_KIND=$BASELINE_KIND"
    echo "WOE_MODE=$WOE_MODE"
} > "$OUT_DIR/BASELINE.txt"
git -C "$WORK_DIR" log -1 --format='ZWRT_DATE=%cI%nZWRT_SUBJECT=%s' >> "$OUT_DIR/BASELINE.txt"

# 打补丁采用容错方式：有的补丁只适用于某一代基线（如 0001 仅适用作者旧基线），不适用则跳过。
echo "==> Applying SK-D849N patches (tolerant)..."
for p in "$ROOT_DIR"/zwrt/patches/*.patch; do
    [ -e "$p" ] || continue
    echo "    applying $(basename "$p")"
    if git -C "$WORK_DIR" apply "$p"; then
        echo "    OK: $(basename "$p")"
    else
        echo "    SKIPPED (not applicable on this baseline): $(basename "$p")"
    fi
done

echo "==> Copying SK-D849N overlay files..."
cp -a "$ROOT_DIR"/zwrt/overlay/. "$WORK_DIR/"

if [ "$BASELINE_KIND" = "author" ]; then
    # 作者旧基线（a7cadb）：用作者原版 DTS/board（自带 pcie0 节点与 pci=nomsi），保留 PCIe overlay。
    echo "==> Applying AUTHOR-baseline overlay overrides (legacy PCIe DTS/board)..."
    cp -a "$ROOT_DIR"/zwrt/overlay-author/. "$WORK_DIR/"
else
    # next 基线：树内已有 PCIe + pinctrl（242 / 110 补丁），旧的重复 overlay 文件会让 242 补丁失败。
    echo "==> Removing legacy PCIe overlay files superseded by next..."
    rm -f "$WORK_DIR/target/linux/zte/files/drivers/pci/controller/dwc/pcie-zx279133.c"
    rm -f "$WORK_DIR/target/linux/zte/patches-7.3/246-pinctrl-zx279133-pcie.patch"
    rm -f "$WORK_DIR/target/linux/zte/patches-7.3/247-pci-dwc-zx279133-pcie.patch"
fi

# WOE_MODE=smp-only (latest/author 默认): 关闭无线硬件加速，只保留 SMP/IRQ/RPS 调优。
# 1) 把树内 WOE 补丁里 mt7915e 的 zte_woe_en 默认值由 true 翻成 false：模块加载即关闭
#    WOE 0-CPU 卸载，首次开机也生效（无需 /etc/modules.d 覆盖，避免与 kmod 包文件冲突）。
# 2) 叠加 overlay-no-woe：开机时把 npu 的 wifi_d15_en 写 N，Wi-Fi 落到 linux-sw-only。
if [ "$BASELINE_KIND" = "next" ] && [ "$WOE_MODE" = "smp-only" ]; then
    echo "==> WOE_MODE=smp-only: disabling WOE 0-CPU offload and NPU D15 (SMP tuning only)..."
    WOE_PATCH="$WORK_DIR/package/kernel/mt76/patches/200-zte-mt7915-woe-0cpu-offload.patch"
    if [ ! -f "$WOE_PATCH" ]; then
        echo "ERROR: WOE patch not found: $WOE_PATCH" >&2
        exit 1
    fi
    sed -i 's/^+static bool zte_woe_en = true;/+static bool zte_woe_en = false;/' "$WOE_PATCH"
    if ! grep -q '^+static bool zte_woe_en = false;' "$WOE_PATCH"; then
        echo "ERROR: failed to flip zte_woe_en default in $WOE_PATCH" >&2
        exit 1
    fi
    echo "    OK: zte_woe_en default=false"
    cp -a "$ROOT_DIR"/zwrt/overlay-no-woe/. "$WORK_DIR/"
    echo "    OK: npu wifi_d15_en=N service/uci-default copied"
else
    echo "==> WOE_MODE=$WOE_MODE: wireless hardware offload (WOE/D15) left at baseline default"
fi

# GitHub web-upload drops the executable bit. Restore +x for scripts that are
# executed directly by procd/hotplug (source-included files do not need this).
echo "==> Restoring executable bits on overlay scripts..."
SMP_BASE="$WORK_DIR/target/linux/zte/zx279133/base-files/etc"
for f in \
    "$SMP_BASE/hotplug.d/net/30-sk-d849n-rps" \
    "$SMP_BASE/init.d/sk-d849n-smp" \
    "$SMP_BASE/init.d/sk-d849n-woe-off" \
    "$SMP_BASE/uci-defaults/99-sk-d849n-smp" \
    "$SMP_BASE/uci-defaults/99-sk-d849n-woe-off" \
    "$SMP_BASE/uci-defaults/99-zz-sk-d849n-network" \
    "$WORK_DIR/package/base-files/files/etc/init.d/boardjson-fix" \
    "$WORK_DIR/package/base-files/files/etc/uci-defaults/99-boardjson-fix"
do
    if [ -f "$f" ]; then
        chmod +x "$f" && echo "    +x: $(basename "$f")"
    fi
done

cd "$WORK_DIR"

echo "==> Updating and installing feeds..."
./scripts/feeds update -a
./scripts/feeds install -a

# SK-D849N LuCI cosmetic fix: make protocol dropdown default to saved proto.
echo "==> Patching LuCI interfaces.js (auto-detect current protocol)..."
IFACE_JS="$WORK_DIR/feeds/luci/modules/luci-mod-network/htdocs/luci-static/resources/view/network/interfaces.js"
if [ -f "$IFACE_JS" ] && grep -q "proto_select.default = 'none';" "$IFACE_JS"; then
    sed -i "s/proto_select.default = 'none';/proto_select.default = uci.get('network', s.section, 'proto') || 'none';/" "$IFACE_JS"
    echo "    OK: patched $IFACE_JS"
else
    echo "    WARN: interfaces.js not found or upstream changed; skip patch (cosmetic only, safe)"
fi

# Append the build date/time to the END of LuCI "Firmware Version".
echo "==> Appending build date/time to LuCI Firmware Version..."
STATUS_JS="$WORK_DIR/feeds/luci/modules/luci-mod-status/htdocs/luci-static/resources/view/status/include/10_system.js"
BUILD_STAMP="$(TZ=Asia/Shanghai date '+%Y-%m-%d %H:%M') CST"
if [ -f "$STATUS_JS" ] && grep -q "\[firmware, luciversion.branch\]" "$STATUS_JS"; then
    sed -i "s|\[firmware, luciversion\.branch\]\.filter(Boolean)\.join(' / ')|& + ' (Build $BUILD_STAMP)'|" "$STATUS_JS"
    echo "    OK: firmware version now ends with (Build $BUILD_STAMP)"
else
    echo "    WARN: 10_system.js render pattern not found or file missing; skip (cosmetic only)"
fi

echo "==> Configuring skyworth_sk-d849n..."
if [ "$BASELINE_KIND" = "author" ]; then
    cp "$ROOT_DIR/zwrt/defconfig-author" .config
else
    cp "$ROOT_DIR/zwrt/defconfig" .config
fi
rm -rf tmp
make defconfig

echo "==> Downloading sources..."
make download -j8

echo "==> Building ZWRT firmware with $JOBS jobs..."
make -j"$JOBS" || make -j1 V=s

BIN_DIR="$WORK_DIR/bin/targets/zte/zx279133"
echo "==> Firmware files in $BIN_DIR:"
ls -lh "$BIN_DIR"/* 2>/dev/null || true

# Different baselines name images differently (immortalwrt-* on author baseline,
# ZWRT-* on next). Match by suffix instead of hardcoded prefix.
find_img() {
    local f
    f=$(find "$BIN_DIR" -maxdepth 1 -type f -name "$1" | head -n1)
    if [ -z "$f" ]; then
        echo "ERROR: no file matching '$1' in $BIN_DIR" >&2
        echo "Available files:" >&2
        ls -1 "$BIN_DIR" >&2
        return 1
    fi
    echo "$f"
}

cp "$(find_img '*-initramfs.itb')" \
   "$OUT_DIR/sk-d849n-zwrt-initramfs.itb"
cp "$(find_img '*-squashfs-sysupgrade.bin')" \
   "$OUT_DIR/sk-d849n-zwrt-sysupgrade.bin"
cp "$(find_img '*.manifest')" \
   "$OUT_DIR/sk-d849n-zwrt.manifest"

(
    cd "$OUT_DIR"
    sha256sum \
        sk-d849n-zwrt-initramfs.itb \
        sk-d849n-zwrt-sysupgrade.bin \
        sk-d849n-zwrt.manifest > SHA256SUMS
)

echo "==> Build complete! Outputs in $OUT_DIR:"
ls -lh "$OUT_DIR"
