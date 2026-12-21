#!/usr/bin/env bash
# Fail the build early if BakaSU + SUSFS did not actually end up enabled.
#
# Kconfig silently drops symbols whose dependencies are unmet, so a .config that
# "looks right" in the fragment can still be missing them. Every assertion here
# corresponds to something that would otherwise fail at compile or at runtime,
# with no useful error.
set -euo pipefail

CFG="${1:?usage: $0 <path/to/.config>}"
fail=0

need_y=(
    CONFIG_KSU
    CONFIG_KSU_SUSFS
    CONFIG_KSU_SUSFS_SUS_MOUNT
    CONFIG_KSU_SUSFS_SUS_PATH
    CONFIG_KSU_SUSFS_SUS_KSTAT
    CONFIG_KALLSYMS
    CONFIG_KALLSYMS_ALL
    CONFIG_KPROBES
    CONFIG_PROC_FS
    CONFIG_ARCH_LITO
    # SUSFS inline-hook prerequisites: the hooks live in these interfaces.
    CONFIG_FTRACE
    CONFIG_SECURITY_SELINUX
)

for k in "${need_y[@]}"; do
    if grep -qx "$k=y" "$CFG"; then
        printf "  ok   %s\n" "$k"
    else
        printf "  MISS %s (got: %s)\n" "$k" \
            "$(grep -E "^#? ?$k\b" "$CFG" | head -1 || echo nothing)"
        fail=1
    fi
done

# These must NOT be set. TRACEPOINT_HOOK is GKI2-only and BakaSU's Kbuild turns
# it into a hard $(error) on 4.19; MANUAL_HOOK is the *alternative* to
# KSU_SUSFS (same Kconfig choice) and mixing them puts two hook sets in the same
# syscalls.
for k in CONFIG_KSU_TRACEPOINT_HOOK CONFIG_KSU_MANUAL_HOOK CONFIG_MODULE_SIG_FORCE; do
    if grep -qx "$k=y" "$CFG"; then
        echo "  BAD  $k is enabled but must not be"
        fail=1
    else
        echo "  ok   $k disabled"
    fi
done

# LKM mode cannot carry these hooks (Kconfig: "depends on KSU != m").
if grep -qx "CONFIG_KSU=m" "$CFG"; then
    echo "  BAD  CONFIG_KSU=m -- SUSFS inline hook requires built-in (y) on 4.19"
    fail=1
fi

# The SUSFS source has to be in the tree *and* compiled: KSU_SUSFS=y makes
# BakaSU's Kbuild $(error) out if fs/susfs.c is absent, and fs/Makefile must
# actually carry the object.
[ -f fs/susfs.c ] || { echo "  BAD  fs/susfs.c missing (SUSFS not integrated)"; fail=1; }
grep -q 'susfs.o' fs/Makefile || { echo "  BAD  fs/Makefile does not build susfs.o"; fail=1; }
[ -f include/linux/susfs.h ] || { echo "  BAD  include/linux/susfs.h missing"; fail=1; }

# BakaSU is built from drivers/kernelsu; without the obj- line the driver is
# simply not in vmlinux and the Manager reports "not installed".
grep -q 'kernelsu' drivers/Makefile || { echo "  BAD  drivers/Makefile lacks kernelsu/"; fail=1; }
grep -q 'drivers/kernelsu/Kconfig' drivers/Kconfig || { echo "  BAD  drivers/Kconfig lacks kernelsu"; fail=1; }

[ "$fail" -eq 0 ] || { echo "[!] config check failed" >&2; exit 1; }
echo "[+] config check passed"
