#!/usr/bin/env bash
# Enable BakaSU (KernelSU fork) + SUSFS on top of an existing .config.
#
# Target: OPPO Reno3 Pro 5G (PCRM00) / SM7250 "lito" / kernel 4.19 (non-GKI).
#
# Hooking method notes (drivers/kernelsu/Kconfig, BakaSU v1.0.0):
#   KSU_TRACEPOINT_HOOK -> "Support for kernel 5.10+" (GKI2 only)  -> NOT usable here
#   KSU_MANUAL_HOOK     -> "Support for kernel 3.4+", but "depends on KSU != m"
#                          -> built-in only, and mutually exclusive with KSU_SUSFS
#   KSU_SUSFS           -> SUSFS inline hook; BakaSU v1.0.0's release notes
#                          recommend SUSFS via the Non-GKI backport, which is
#                          exactly what fs/susfs.c + include/linux/susfs*.h are.
#
# So this device uses KSU=y + KSU_SUSFS=y (inline hook). The su-compat path is
# then driven by the SUSFS inline hooks applied to fs/*, kernel/*, drivers/input
# by pcrm00/patches/ (see that directory's README), not by KSU_MANUAL_HOOK's
# auto hooks -- the two must not be mixed.
set -euo pipefail

CFG="${1:?usage: $0 <path/to/.config>}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCONFIG="$ROOT/scripts/config"

[ -f "$CFG" ]     || { echo "[!] no .config at $CFG" >&2; exit 1; }
[ -x "$SCONFIG" ] || { echo "[!] scripts/config missing (run a make target first)" >&2; exit 1; }
[ -f "$ROOT/fs/susfs.c" ] || {
    echo "[!] fs/susfs.c is missing. KSU_SUSFS=y makes BakaSU's Kbuild abort with" >&2
    echo "    'You have not integrated susfs in your kernel yet.'" >&2
    echo "    Apply the SUSFS backport first (see pcrm00/patches/README.md)." >&2
    exit 1
}

"$SCONFIG" --file "$CFG" \
    -e KSU \
    -d KSU_DEBUG \
    -d KSU_DISABLE_MANAGER \
    -d KSU_DISABLE_POLICY \
    -e KSU_MULTI_MANAGER_SUPPORT \
    --set-str KSU_FULL_NAME_FORMAT 'BakaSU-pcrm00-%TAG_NAME%-%KSU_VERSION%' \
    \
    -d KSU_TRACEPOINT_HOOK \
    -d KSU_MANUAL_HOOK \
    -e KSU_SUSFS \
    \
    -e KALLSYMS \
    -e KALLSYMS_ALL \
    -e PROC_FS

# --- SUSFS feature set ---------------------------------------------------
# The fake-mount / sus-path / kstat-spoof families are what makes the module
# system and root itself invisible; BakaSU's Manager exposes each of them, so
# leave them at upstream's "y" instead of hand-picking.
"$SCONFIG" --file "$CFG" \
    -e KSU_SUSFS_SUS_PATH \
    -e KSU_SUSFS_SUS_MOUNT \
    -e KSU_SUSFS_SUS_KSTAT \
    -e KSU_SUSFS_SPOOF_UNAME \
    -e KSU_SUSFS_ENABLE_LOG \
    -e KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG \
    -e KSU_SUSFS_OPEN_REDIRECT \
    -e KSU_SUSFS_SUS_MAP \
    -e KSU_SUSFS_PRIORITY_UID_FILTER \
    -d KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS

# --- vendor scheduler-assist rwsem hooks ---------------------------------
# OPLUS_FEATURE_SCHED_ASSIST (restored upstream macro) makes kernel/locking/
# rwsem.c call uxchain_rwsem_down/up/wake. Their definitions in vendor
# sched_assist_common.c are inside #ifdef CONFIG_MMAP_LOCK_OPT, and the stock
# config leaves that option off:
#   ld.lld: error: undefined symbol: uxchain_rwsem_down (and _up, _wake)
# Turn it on so the vendor code provides them. It only affects sched_assist /
# uifirst (ux_once vruntime boost); sched_assist_common.o compiles cleanly with it.
"$SCONFIG" --file "$CFG" -e MMAP_LOCK_OPT

# --- kprobes -------------------------------------------------------------
# The STOCK PCRM00 config ships "# CONFIG_KPROBES is not set". BakaSU's
# selinux_hide / runtime paths and parts of the SUSFS compat layer use kprobes,
# and kernel/oplus_pcrm00_shim.c relies on CONFIG_KPROBES semantics too, so it
# has to be on.
"$SCONFIG" --file "$CFG" -e KPROBES -e HAVE_KPROBES -e FTRACE

# --- section mismatch: warn, don't fail ----------------------------------
# The stock config has "# CONFIG_SECTION_MISMATCH_WARN_ONLY is not set", so
# modpost turns any section-mismatch warning into a fatal error. With OPPO's
# real vendor code compiled (techpack display, charger, system, ...) modpost
# reports 4 mismatches and stops the build. Upstream Kconfig defaults this to
# y ("If unsure, say Y"); the vendor code has never been annotated for the
# strict setting. Keep the warnings visible in the log but let the link go on.
"$SCONFIG" --file "$CFG" -e SECTION_MISMATCH_WARN_ONLY

# --- drop the other SoC the devicetree cannot support --------------------
# Stock enables ARCH_LAGOON, but OPPO's published devicetree repo carries no
# lagoon board sources for this product. Keeping it on only risks a dtb build
# error.
"$SCONFIG" --file "$CFG" -d ARCH_LAGOON

# --- module signing -------------------------------------------------------
# Stock embeds OPPO's signing key. A rebuilt kernel generates a fresh one and
# would then reject every stock .ko. Only 5 modules exist (MSM_RDBG, DVB_MPQ,
# DVB_MPQ_DEMUX, LCD_CLASS_DEVICE, QCOM_LLCC_PERFMON) and none are functional,
# so relaxing the check is safe and cheap.
"$SCONFIG" --file "$CFG" -d MODULE_SIG_FORCE

# --- module versioning ----------------------------------------------------
# genksyms fails to fingerprint gsi_write_channel_scratch() (its by-value
# "union __packed" parameter trips the version generator), which makes lld emit
# "R_AARCH64_ABS32 cannot be used against __crc_gsi_write_channel_scratch".
# MODVERSIONS buys nothing for a fully built-in kernel, and dropping it removes
# the __kcrctab CRCs that cause the link error.
"$SCONFIG" --file "$CFG" -d MODVERSIONS

# --- OPPO features that DO build now -------------------------------------
# With the companion repo's vendor/ + techpack/ trees in place, the drivers
# behind these macros exist, so OPPO's own feature switches can be turned back
# on instead of being force-disabled (see OplusKernelEnvConfig.mk).
"$SCONFIG" --file "$CFG" \
    -e OPLUS_SM7250R_CHARGER \
    -e TOUCHPANEL_OPLUS \
    -e OPLUS_ION_BOOSTPOOL

# --- standalone generic Synaptics TCM driver: OFF ---------------------------
# With OPPO's vendor tree present, the real touch stack is compiled:
#   drivers/input/touchscreen/touch.c + oplus_touchscreen/   (TOUCHPANEL_OPLUS=y)
#   -> Synaptics/Syna_tcm_oncell  (TOUCHPANEL_SYNAPTICS_TCM_ONCELL=y, stock config)
#   -> Samsung/S6SY771           (TOUCHPANEL_SAMSUNG_S6SY771=y, stock config)
#   -> Goodix / Focal / Nova ... (all from the stock config)
# Syna_tcm_oncell.c is the 19101 driver (its comments call out project 19101).
#
# The stock config ALSO has CONFIG_TOUCHSCREEN_SYNAPTICS_TCM=y, which builds the
# generic standalone drivers/input/touchscreen/synaptics_tcm/ tree. Both trees
# define global completion objects:
#     synaptics_tcm_oncell.c : DECLARE_COMPLETION(response_complete)
#                              DECLARE_COMPLETION(report_complete)
#     synaptics_tcm_core.c   : DECLARE_COMPLETION(response_complete)
#     synaptics_tcm_testing.c: DECLARE_COMPLETION(report_complete)
# so vmlinux fails to link with:
#     ld.lld: error: duplicate symbol: response_complete
# That generic driver was only ever enabled as a fallback while OPPO's wrapper
# was missing; now that the wrapper is real, switch the standalone one off.
# Set ENABLE_TCM_SHIM=1 to build the standalone driver instead (and expect the
# duplicate-symbol link failure unless the other one is disabled too).
if [ "${ENABLE_TCM_SHIM:-0}" = "1" ]; then
    "$SCONFIG" --file "$CFG" \
        -e TOUCHSCREEN_SYNAPTICS_TCM \
        -e TOUCHSCREEN_SYNAPTICS_TCM_CORE \
        -e TOUCHSCREEN_SYNAPTICS_TCM_DEVICE \
        -e TOUCHSCREEN_SYNAPTICS_TCM_TOUCH \
        -e TOUCHSCREEN_SYNAPTICS_TCM_I2C \
        -e TOUCHSCREEN_SYNAPTICS_TCM_REFLASH \
        -e TOUCHSCREEN_SYNAPTICS_TCM_RECOVERY \
        -e TOUCHSCREEN_SYNAPTICS_TCM_DIAGNOSTICS
    echo "[+] standalone generic synaptics_tcm ENABLED (ENABLE_TCM_SHIM=1)"
else
    "$SCONFIG" --file "$CFG" \
        -d TOUCHSCREEN_SYNAPTICS_TCM \
        -d TOUCHSCREEN_SYNAPTICS_TCM_CORE \
        -d TOUCHSCREEN_SYNAPTICS_TCM_DEVICE \
        -d TOUCHSCREEN_SYNAPTICS_TCM_TOUCH \
        -d TOUCHSCREEN_SYNAPTICS_TCM_I2C \
        -d TOUCHSCREEN_SYNAPTICS_TCM_REFLASH \
        -d TOUCHSCREEN_SYNAPTICS_TCM_RECOVERY \
        -d TOUCHSCREEN_SYNAPTICS_TCM_DIAGNOSTICS
    echo "[+] standalone generic synaptics_tcm disabled (OPPO touch stack is real)"
fi

echo "[+] BakaSU + SUSFS config fragment applied to $CFG"
