#!/usr/bin/env python3
"""Replace the 8 include directories that OPPO ships as whole-directory symlinks
into vendor/ with the real symlinks.

Upstream layout (kernel at kernel/msm-4.19/):

    include/soc/oplus/system -> ../../../../../vendor/oplus/kernel/system/include

Not a directory of individual header symlinks: the vendor headers use *quoted*
includes ("#include \"oplus_project_data_ocdt.h\""), which the compiler resolves
relative to the directory of the including file. A real directory containing
per-file symlinks breaks that lookup - clang follows the symlink and then looks
in the target's directory only for <...> includes - which is exactly what broke
the build:

    include/soc/oplus/system/oplus_project.h:7:10: fatal error:
        'oplus_project_data_ocdt.h' file not found

Earlier rounds, working without the vendor tree, replaced these directories with
hand-written stubs and shims. Now that vendor/ is present they are actively
harmful: they declare less than the real headers (or nothing at all), so callers
fail at the use site. This script removes them and puts the whole-directory
symlinks in their place, computed from the flattened repo root.

Run from prepare_vendor.sh after vendor/ is in place. Idempotent.
"""
import os
import shutil
import sys

# link path -> target relative to the repo root
LINKS = {
    "include/linux/healthinfo":   "vendor/oplus/kernel/oplus_performance/healthinfo/include",
    "include/linux/im":           "vendor/oplus/kernel/oplus_performance/im",
    "include/linux/iomonitor":    "vendor/oplus/kernel/oplus_performance/iomonitor/include",
    "include/linux/sched_assist": "vendor/oplus/kernel/oplus_performance/sched_assist",
    "include/linux/special_opt":  "vendor/oplus/kernel/oplus_performance/special_opt",
    "include/linux/tpd":          "vendor/oplus/kernel/oplus_performance/tpd",
    "include/linux/tpp":          "vendor/oplus/kernel/oplus_performance/tpp",
    "include/soc/oplus/system":   "vendor/oplus/kernel/system/include",
}


def main():
    repo = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else ".")
    linked = 0
    for rel, target in LINKS.items():
        full = os.path.join(repo, rel)
        real = os.path.join(repo, target)
        if not os.path.isdir(real):
            print(f"  SKIP {rel}: {target} absent (vendor tree missing)")
            continue
        want = os.path.relpath(real, os.path.dirname(full))
        if os.path.islink(full):
            if os.readlink(full) != want:
                os.remove(full)
                os.symlink(want, full)
                linked += 1
            continue
        if os.path.isdir(full):
            shutil.rmtree(full)
        elif os.path.lexists(full):
            os.remove(full)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        os.symlink(want, full)
        linked += 1
        print(f"  {rel:32s} -> {want}")
    print(f"  whole-directory vendor header links in place: {len(LINKS)} (changed {linked})")


if __name__ == "__main__":
    main()
