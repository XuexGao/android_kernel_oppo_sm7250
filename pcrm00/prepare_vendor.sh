#!/usr/bin/env bash
#
# OPPO's public sm7250 GPL release is not self-contained. It ships 119 symlinks
# pointing at directories it never published:
#
#   vendor/oplus/kernel/...        OPPO's own drivers (charger, touchpanel,
#                                  thermal, performance, secureguard, ...)
#   vendor/qcom/proprietary/...    the device trees
#   techpack/{display,camera,video}
#
# Those trees ARE published, in the companion repository
#   https://github.com/oppo-source/android_kernel_modules_and_devicetree_oppo_sm7250
#
# This script puts them where the symlinks expect them. Nothing is stubbed
# unless the source genuinely does not exist anywhere public - a stubbed driver
# means a kernel that builds but has no screen / no charging, which is exactly
# the failure mode this script exists to stop.
#
# Layout note: upstream keeps this tree at kernel/msm-4.19/, so its links climb
# out with "../../../../vendor/...". This repository flattened the kernel to the
# repo root, so pcrm00/relink_vendor.py rewrites each link to the correct
# relative depth. Both cases end at <repo>/vendor/... or <repo>/techpack/... .
#
# Usage:
#   ./pcrm00/prepare_vendor.sh <path-to-companion-repo>
#
# CI clones the companion repo and calls this. Set STRICT=1 to fail instead of
# stubbing when something is still missing.
#
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPANION="${1:-$ROOT/vendor-src}"
LOG="$ROOT/build/vendor.log"
STRICT="${STRICT:-0}"

mkdir -p "$(dirname "$LOG")"
: > "$LOG"
say() { echo "$*" | tee -a "$LOG"; }

if [ ! -d "$COMPANION" ]; then
    echo "[!] companion repo not found at $COMPANION" >&2
    echo "    usage: $0 <path-to-android_kernel_modules_and_devicetree_oppo_sm7250>" >&2
    exit 1
fi

# ---------------------------------------------------------------------------
# 1. techpack/{display,camera,video} - display (SDE), camera and video.
#    Without techpack/display there is no DRM/KMS driver at all: the panel never
#    comes up and the device shows a black screen while the kernel is fine.
# ---------------------------------------------------------------------------
say "=== techpack ==="
mkdir -p "$ROOT/techpack"
for d in display camera video; do
    src="$COMPANION/kernel/msm-4.19/techpack/$d"
    dst="$ROOT/techpack/$d"
    if [ -d "$src" ]; then
        rm -rf "$dst"
        cp -a "$src" "$dst"
        say "  $d: $(find "$dst" -type f | wc -l) files"
    else
        say "  MISSING techpack/$d in companion repo"
    fi
done

# The root Kbuild + stub/ that make the kernel descend into techpack/*/ are
# committed in the repository (they live in OPPO's main tree, not in the
# companion repo). Fall back to the companion checkout only if a caller is
# running against an older revision of this script.
say "=== techpack scaffolding ==="
if [ ! -f "$ROOT/techpack/Kbuild" ]; then
    for cand in "$COMPANION/../techpack/Kbuild" "$COMPANION/../techpack"; do
        if [ -f "$cand/Kbuild" ]; then
            mkdir -p "$ROOT/techpack"
            cp "$cand/Kbuild" "$ROOT/techpack/Kbuild"
            [ -d "$cand/stub" ] && cp -a "$cand/stub" "$ROOT/techpack/stub"
            say "  restored Kbuild/stub from $cand"
            break
        fi
    done
fi
if [ -f "$ROOT/techpack/Kbuild" ]; then
    say "  OK   techpack/Kbuild + stub/"
else
    say "  MISSING techpack/Kbuild (should be committed in the repo)"
fi

# ---------------------------------------------------------------------------
# 2. vendor/ - OPPO's driver trees + the device trees.
# ---------------------------------------------------------------------------
say "=== vendor ==="
mkdir -p "$ROOT/vendor"
for d in oplus qcom; do
    src="$COMPANION/vendor/$d"
    if [ -d "$src" ]; then
        rm -rf "$ROOT/vendor/$d"
        cp -a "$src" "$ROOT/vendor/$d"
        say "  vendor/$d: $(find "$ROOT/vendor/$d" -type f | wc -l) files"
    else
        say "  MISSING vendor/$d in companion repo"
    fi
done

# ---------------------------------------------------------------------------
# 3. driver source trees that OPPO gates behind a Kconfig `source` line but
#    never published.
#
#    net/Kconfig has an unconditional `source "net/oplus_modules/Kconfig"`, and
#    the directory is listed in the tree's OWN .gitignore, i.e. OPPO shipped the
#    source tree without it. Kconfig aborts on a missing source, so it has to be
#    stubbed or nothing else can be configured.
#
#    drivers/soc/oplus/owakelock is normally created by OplusKernelEnvConfig.mk
#    at parse time, but only if the *_POWERINFO_STANDBY* feature is on, which
#    needs the vendor tree it links from. The `source .../owakelock/Kconfig` in
#    drivers/soc/Kconfig is unconditional per-platform, so make sure the link
#    exists regardless of feature switches.
# ---------------------------------------------------------------------------
say "=== Kconfig sources OPPO never published ==="
if [ ! -e "$ROOT/net/oplus_modules" ]; then
    mkdir -p "$ROOT/net/oplus_modules"
    printf '# stubbed: OPPO never published net/oplus_modules (listed in their own .gitignore)\n' \
        > "$ROOT/net/oplus_modules/Kconfig"
    printf '# stubbed: OPPO never published net/oplus_modules\nobj-y :=\n' \
        > "$ROOT/net/oplus_modules/Makefile"
    say "  STUB-D  net/oplus_modules   (net/Kconfig:483)"
else
    say "  present net/oplus_modules"
fi

wakelock_dir="$(find "$ROOT/vendor/oplus/kernel" -maxdepth 2 -name 'oplus_wakelock_profiler.h' 2>/dev/null | head -1)"
if [ -n "$wakelock_dir" ]; then
    src="$(dirname "$wakelock_dir")"
    ln -sfn "$src" "$ROOT/drivers/soc/oplus/owakelock"
    ln -sfn "$src/oplus_wakelock_profiler.h" "$ROOT/include/soc/oplus/oplus_wakelock_profiler.h"
    say "  link    drivers/soc/oplus/owakelock -> $(realpath --relative-to="$ROOT/drivers/soc/oplus" "$src")"
elif [ ! -e "$ROOT/drivers/soc/oplus/owakelock" ]; then
    mkdir -p "$ROOT/drivers/soc/oplus/owakelock"
    printf '# stubbed: wakelock_profiler not present in the companion repo\n' \
        > "$ROOT/drivers/soc/oplus/owakelock/Kconfig"
    printf '# stubbed: wakelock_profiler not present\nobj-y :=\n' \
        > "$ROOT/drivers/soc/oplus/owakelock/Makefile"
    say "  STUB-D  drivers/soc/oplus/owakelock"
fi

# ---------------------------------------------------------------------------
# 3b. vendor/kernel/msm-4.19 -> repo root
#
#    Some vendor sources include kernel headers through a path that assumes
#    OPPO's original layout, e.g. from vendor/oplus/kernel/charger/charger_ic/:
#
#        #include "../../../../kernel/msm-4.19/drivers/power/supply/qcom/storm-watch.h"
#
#    Upstream the kernel really lived at <android>/kernel/msm-4.19/, so that
#    climbed back into the kernel tree. Here the kernel is the repo root and
#    vendor/ is directly under it, so the same path lands in vendor/kernel/...
#    Provide that path as a link to the root instead of rewriting vendor code.
# ---------------------------------------------------------------------------
say "=== vendor/kernel/msm-4.19 compatibility link ==="
mkdir -p "$ROOT/vendor/kernel"
ln -sfn ../.. "$ROOT/vendor/kernel/msm-4.19"
say "  vendor/kernel/msm-4.19 -> $(readlink "$ROOT/vendor/kernel/msm-4.19")  (repo root)"
if [ -f "$ROOT/vendor/oplus/kernel/charger/charger_ic/oplus_battery_msm7250_R.h" ]; then
    if [ -f "$ROOT/vendor/kernel/msm-4.19/drivers/power/supply/qcom/storm-watch.h" ]; then
        say "  relative include resolves: yes"
    else
        say "  WARN relative include still broken"
    fi
fi

# ---------------------------------------------------------------------------
# 4. Point the symlinks at the trees, at the right relative depth.
# ---------------------------------------------------------------------------
say "=== symlinks ==="
python3 "$ROOT/pcrm00/relink_vendor.py" "$ROOT" 2>&1 | tee -a "$LOG"

# ---------------------------------------------------------------------------
# 4b. include/soc/oplus/system: put the real vendor headers back.
#     Earlier rounds replaced this directory with hand-written stand-ins
#     because the vendor tree was missing. Now that it is here, the stand-ins
#     actively lie: qcom_minidump_enhance.h declared nothing, so process.c
#     failed on do_poweroff_early() at the use site rather than the cause.
# ---------------------------------------------------------------------------
say "=== headers: replace hand-written stand-ins with the real ones ==="
python3 "$ROOT/pcrm00/vendor_headers.py" "$ROOT" 2>&1 | tee -a "$LOG"

# ---------------------------------------------------------------------------
# 5. Anything still dangling gets stubbed, and loudly.
# ---------------------------------------------------------------------------
say "=== residual stubs ==="
n_dir=0; n_file=0
while IFS= read -r link; do
    target="$(readlink "$link")"
    case "$link" in
        *.c|*.h|*.txt|*.S)
            rm -f "$link"; : > "$link"
            say "STUB-F  ${link#$ROOT/} -> $target"
            n_file=$((n_file + 1)); continue ;;
    esac
    rm -f "$link"
    mkdir -p "$link"
    printf '# stubbed: source not published by OPPO\n' > "$link/Kconfig"
    printf '# stubbed: source not published by OPPO\nobj-y :=\n' > "$link/Makefile"
    say "STUB-D  ${link#$ROOT/} -> $target"
    n_dir=$((n_dir + 1))
done < <(find "$ROOT" -type l -not -path "$ROOT/.git/*" | while read -r l; do
             [ -e "$l" ] || echo "$l"; done)

say ""
say "[+] techpack: $(find "$ROOT/techpack" -maxdepth 1 -mindepth 1 -type d 2>/dev/null | wc -l) subdirs, vendor: $(find "$ROOT/vendor" -maxdepth 2 -mindepth 2 -type d 2>/dev/null | wc -l) subdirs"
say "[+] residual stubs: $n_dir dirs, $n_file files (log: $LOG)"

if [ "$STRICT" = "1" ] && [ $((n_dir + n_file)) -gt 0 ]; then
    echo "[!] STRICT=1 and $((n_dir + n_file)) sources are still missing" >&2
    exit 1
fi

# ---------------------------------------------------------------------------
# 5. Kconfig shim for symbols OPPO deleted along with the vendor tree but whose
#    driver source is still in tree (Synaptics TCM touch).
# ---------------------------------------------------------------------------
SHIM='pcrm00/kconfig/shim/Kconfig'
if [ -f "$ROOT/$SHIM" ]; then
    if ! grep -q "$SHIM" "$ROOT/drivers/Kconfig"; then
        sed -i "/^endmenu\$/i source \"$SHIM\"" "$ROOT/drivers/Kconfig"
        say "[+] sourced $SHIM from drivers/Kconfig"
    else
        say "[=] $SHIM already sourced"
    fi
fi
