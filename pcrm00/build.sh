#!/usr/bin/env bash
#
# Build a BakaSU + SUSFS enabled kernel image for OPPO Reno3 Pro 5G
# (PCRM00, SM7250/lito).
#
# Produces:
#   $OUT/arch/arm64/boot/Image        raw arm64 kernel (matches stock format)
#   $OUT/pcrm00/Image-dtb             Image + stock PCRM00 dtb.img  <-- payload
#   $OUT/pcrm00/.config               the exact config used
#
# The device tree is NOT rebuilt: we reuse the stock dtb.img so the hardware
# description stays byte-identical to what the phone ships with.
#
# Prerequisites (CI does these first):
#   ./pcrm00/prepare_vendor.sh <companion-repo>
#       drops OPPO's vendor/ + techpack/ trees in place so the 119 symlinks
#       resolve. Without techpack/display there is no DRM/KMS driver and the
#       device boots to a black screen - that is not a warning, it is the
#       difference between a working phone and a brick-shaped brick.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${OUT:-$ROOT/out}"
DEFCONFIG="${DEFCONFIG:-vendor/lito-perf_defconfig}"
ARCH=arm64
CC_BIN="${CC:-clang}"
LD_BIN="${LD:-ld.lld}"
CROSS_COMPILE="${CROSS_COMPILE:-aarch64-linux-gnu-}"
J="${J:-$(nproc)}"
DTB="$ROOT/pcrm00/dtb.img"

MK=(make -C "$ROOT" O="$OUT" "ARCH=$ARCH" "CC=$CC_BIN" "LD=$LD_BIN" "CROSS_COMPILE=$CROSS_COMPILE")

echo "=============================================================="
echo " OPPO Reno3 Pro 5G (PCRM00) - BakaSU + SUSFS kernel build"
echo " src      : $ROOT"
echo " out      : $OUT"
echo " defconf  : $DEFCONFIG"
echo " toolchain: CC=$CC_BIN LD=$LD_BIN CROSS_COMPILE=$CROSS_COMPILE"
echo " jobs     : $J"
echo "=============================================================="

"$CC_BIN" --version | head -2
echo

echo "[0/6] vendor/techpack sanity"
missing=0
for p in techpack/display/msm/sde techpack/display/oplus vendor/oplus/kernel/charger \
         vendor/oplus/kernel/touchpanel/oplus_touchscreen \
         vendor/qcom/proprietary/devicetree-4.19 fs/susfs.c drivers/kernelsu/Kbuild; do
    if [ ! -e "$ROOT/$p" ]; then
        echo "      MISSING $p" >&2
        missing=$((missing + 1))
    fi
done
if [ "$missing" -gt 0 ]; then
    echo "[!] $missing prerequisite(s) missing." >&2
    echo "    Run: ./pcrm00/prepare_vendor.sh <companion-repo>" >&2
    exit 1
fi
echo "      driver trees + SUSFS + BakaSU present"
echo "      techpack/display/msm/sde: $(find "$ROOT/techpack/display/msm/sde" -name '*.c' | wc -l) files"
echo "      vendor/oplus/kernel/charger: $(find "$ROOT/vendor/oplus/kernel/charger" -name '*.c' | wc -l) files"

echo "[1/6] base config"
# Prefer the config extracted from the phone's own stock kernel over the shipped
# defconfig: pcrm00/stock_config came out of `scripts/extract-ikconfig` on the
# real PCRM00 Image, so it is what the device actually runs. Set
# USE_STOCK_CONFIG=0 to fall back to $DEFCONFIG.
STOCKCFG="$ROOT/pcrm00/stock_config"
if [ "${USE_STOCK_CONFIG:-1}" = "1" ] && [ -f "$STOCKCFG" ]; then
    echo "      using stock config extracted from the device ($(grep -c '' "$STOCKCFG") lines)"
    mkdir -p "$OUT"
    cp "$STOCKCFG" "$OUT/.config"
    "${MK[@]}" olddefconfig
else
    echo "      using $DEFCONFIG"
    "${MK[@]}" $DEFCONFIG
fi

echo "[2/6] BakaSU + SUSFS config fragment"
"$ROOT/pcrm00/apply_ksu_config.sh" "$OUT/.config"
"${MK[@]}" olddefconfig

echo "[3/6] sanity check"
"$ROOT/pcrm00/check_config.sh" "$OUT/.config"

echo "[4/6] verifying the display stack really got configured"
# DRM_MSM_SDE / DSI_PARSER / MDSS_PLL are NOT Kconfig symbols: techpack/display
# exports them into the build when CONFIG_ARCH_LITO=y (see
# techpack/display/config/saipdisp.conf, included from techpack/display/Makefile).
# So grepping .config for them proves nothing. What has to hold is that
#   ARCH_LITO=y -> saipdisp.conf exists -> obj-$(CONFIG_DRM_MSM) += msm/
# and the post-build check greps the Image for sde_kms/dsi_panel, which is the
# only evidence that actually matters.
disp_fail=0
if ! grep -qx "CONFIG_ARCH_LITO=y" "$OUT/.config"; then
    echo "      MISS CONFIG_ARCH_LITO -- techpack/display would not be configured"
    disp_fail=1
fi
if ! grep -qx "CONFIG_DRM_MSM=y" "$OUT/.config"; then
    echo "      MISS CONFIG_DRM_MSM"
    disp_fail=1
fi
if [ ! -f "$ROOT/techpack/display/config/saipdisp.conf" ]; then
    echo "      MISS techpack/display/config/saipdisp.conf (lito display config)"
    disp_fail=1
fi
if ! grep -q 'CONFIG_DRM_MSM) += msm/' "$ROOT/techpack/display/Makefile"; then
    echo "      MISS techpack/display/Makefile obj rule for msm/"
    disp_fail=1
fi
echo "      sde sources to compile: $(find "$ROOT/techpack/display/msm/sde" -name '*.c' | wc -l)"
if [ "$disp_fail" -ne 0 ]; then
    echo "[!] techpack/display is not wired into the build: the kernel would boot" >&2
    echo "    with no panel and no backlight (black screen). Refusing to produce that." >&2
    exit 1
fi

echo "[5/6] compiling Image (-j$J)"
"${MK[@]}" Image 2>&1 | tee "$OUT/build.log" | grep --line-buffered -vE "^  (CC|AS|AR|LD|GEN|CALL|HOSTCC|HOSTLD|DESCEND)" || true

IMG="$OUT/arch/arm64/boot/Image"
[ -f "$IMG" ] || { echo "[!] build produced no $IMG -- see $OUT/build.log" >&2; exit 1; }

echo "[6/6] appending stock PCRM00 dtb"
[ -f "$DTB" ] || { echo "[!] missing $DTB (stock dtb.img)" >&2; exit 1; }
mkdir -p "$OUT/pcrm00"
cat "$IMG" "$DTB" > "$OUT/pcrm00/Image-dtb"
cp "$OUT/.config" "$OUT/pcrm00/.config"

echo
echo "=============================================================="
echo " done."
ls -l "$IMG" "$OUT/pcrm00/Image-dtb"
echo
echo " next: flash with pcrm00/package.sh (needs the stock boot.img)"
echo "=============================================================="
