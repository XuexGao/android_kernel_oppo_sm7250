#!/usr/bin/env python3
"""Check - and if needed repair - OPPO's vendor/ symlinks.

OPPO's GPL release ships 119 symlinks into trees it publishes separately, in
android_kernel_modules_and_devicetree_oppo_sm7250 (vendor/oplus/...,
vendor/qcom/..., techpack/...). This repository flattened the kernel from
kernel/msm-4.19/ to the repository root, so every committed link was rewritten
to the depth the flattened layout needs (e.g. drivers/power/oplus ->
../../vendor/oplus/kernel/charger).

The links are therefore already correct; this script's job is to prove it after
CI has dropped the companion trees in place, and to repair the few whose real
location differs from the link OPPO wrote:

  * mm/oplus_memory_isolate   wants oplus_performance/oppo_memory_isolate,
                              the published tree has oplus_performance/memory_isolate
  * include/linux/cpu_jank_info.h
                              wants oplus_performance/oplus_task_cpustats,
                              the published tree has oplus_performance/task_cpustats

Anything still unresolved is reported and left for the stubbing pass.

    ./pcrm00/relink_vendor.py <repo-root>
"""
import os
import sys

# link -> (search dirs relative to repo root, candidate path suffixes to try)
REPAIRS = {
    "mm/oplus_memory_isolate": [
        "vendor/oplus/kernel/oplus_performance/memory_isolate",
    ],
    "include/linux/cpu_jank_info.h": [
        "vendor/oplus/kernel/oplus_performance/task_cpustats/cpu_jank_info.h",
    ],
}


def relink(root, path, new_real):
    full = os.path.join(root, path)
    linkdir = os.path.dirname(full)
    rel = os.path.relpath(new_real, linkdir)
    if os.path.islink(full):
        if os.readlink(full) == rel:
            return False
        os.remove(full)
    elif os.path.isdir(full):
        entries = set(os.listdir(full))
        if not entries <= {"Kconfig", "Makefile"}:
            return False
        import shutil
        shutil.rmtree(full)
    elif os.path.lexists(full):
        os.remove(full)
    os.makedirs(linkdir, exist_ok=True)
    os.symlink(rel, full)
    return True


def main():
    root = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else ".")
    resolved, repaired, dangling = [], [], []

    for dirpath, dirnames, filenames in os.walk(root):
        if "/.git" in dirpath or dirpath.endswith("/.git"):
            continue
        for name in list(dirnames) + list(filenames):
            full = os.path.join(dirpath, name)
            if not os.path.islink(full):
                continue
            rel = os.path.relpath(full, root)
            if os.path.exists(full):
                resolved.append(rel)
                continue
            # Try a known repair first.
            done = False
            for cand in REPAIRS.get(rel, []):
                real = os.path.join(root, cand)
                if os.path.exists(real):
                    if relink(root, rel, real):
                        repaired.append((rel, cand))
                        done = True
                    break
            if not done:
                dangling.append((rel, os.readlink(full)))

    print(f"[+] vendor symlinks resolving : {len(resolved)}")
    if repaired:
        print(f"[+] repaired                  : {len(repaired)}")
        for rel, cand in repaired:
            print(f"      {rel} -> {cand}")
    if dangling:
        print(f"[!] still dangling            : {len(dangling)}")
        for rel, tgt in dangling:
            print(f"      {rel} -> {tgt}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
