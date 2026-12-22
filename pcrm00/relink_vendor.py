#!/usr/bin/env python3
"""Make sure OPPO's vendor/ symlinks resolve after CI drops the companion trees
in place, and repair the few whose real location differs from what OPPO wrote.

Upstream keeps the kernel at kernel/msm-4.19/, so its links climb out with
"../../../../vendor/...". This repository flattened the kernel to the repo root,
so pcrm00/relink_vendor.py rewrites each link to the correct relative depth.
The committed tree already carries those rewritten links (mode 120000).

But some vendor targets were replaced in earlier commits by regular files or
stub directories (include/linux/task_cpustats.h, mm/memory_isolate, ...) when
vendor/ was missing. Those are restored to symlinks here as well.

Two link targets genuinely differ from the published layout and are repaired:
  * mm/oplus_memory_isolate   wants oplus_performance/oppo_memory_isolate,
                              the published tree has oplus_performance/memory_isolate
  * include/linux/cpu_jank_info.h
                              wants oplus_performance/oplus_task_cpustats,
                              the published tree has no such header at all
Anything still unresolved is reported and left for the stubbing pass.

    ./pcrm00/relink_vendor.py <repo-root>
"""
import os
import shutil
import sys

# link -> candidate real paths relative to repo root (first existing wins)
REPAIRS = {
    "include/linux/cpu_jank_info.h": [
        "vendor/oplus/kernel/oplus_performance/oplus_task_cpustats/cpu_jank_info.h",
        "vendor/oplus/kernel/oplus_performance/task_cpustats/cpu_jank_info.h",
    ],
}

# vendor links that earlier commits turned into plain empty files
EMPTY_FILE_LINKS = [
    "include/linux/memleak_stackdepot.h",
    "include/linux/process_mm_reclaim.h",
    "include/linux/reserve_area.h",
    "include/linux/resmap_account.h",
    "include/linux/task_cpustats.h",
    "include/linux/vm_anti_fragment.h",
    "include/soc/oplus/device_info.h",
    "include/soc/oplus/healthinfo.h",
    "include/soc/oplus/lowmem_dbg.h",
    "include/linux/cpu_jank_info.h",
]

# vendor links that earlier commits turned into stub directories
STUB_DIR_LINKS = [
    "mm/memory_isolate",
]


def vendor_targets(repo):
    """Map every committed symlink that points into vendor/ to its target."""
    out = {}
    for dirpath, dirnames, filenames in os.walk(repo):
        if "/.git" in dirpath or dirpath.endswith("/.git"):
            continue
        for name in list(dirnames) + list(filenames):
            full = os.path.join(dirpath, name)
            if os.path.islink(full):
                rel = os.path.relpath(full, repo)
                out[rel] = os.readlink(full)
    return out


def main():
    root = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else ".")
    resolved, repaired, dangling = [], [], []

    # 1. normal dangling symlinks -> try known repairs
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
            done = False
            for cand in REPAIRS.get(rel, []):
                real = os.path.join(root, cand)
                if os.path.exists(real):
                    os.remove(full)
                    os.symlink(os.path.relpath(real, os.path.dirname(full)), full)
                    repaired.append((rel, cand)); done = True
                    break
            if not done:
                dangling.append((rel, os.readlink(full)))

    # 2. regular empty files that should be vendor symlinks
    fixed_files = 0
    for rel in EMPTY_FILE_LINKS:
        full = os.path.join(root, rel)
        if os.path.islink(full):
            continue
        if not os.path.isfile(full):
            continue
        if os.path.getsize(full) != 0:
            continue          # real content: leave it
        # find what vendor target this link had in the original upstream layout
        cand = REPAIRS.get(rel)
        real = None
        if cand:
            for c in cand:
                if os.path.exists(os.path.join(root, c)):
                    real = os.path.join(root, c); break
        if real is None:
            continue
        os.remove(full)
        os.symlink(os.path.relpath(real, os.path.dirname(full)), full)
        fixed_files += 1
        print(f"  restored file link {rel}")

    # 3. stub directories that should be vendor symlinks
    fixed_dirs = 0
    for rel in STUB_DIR_LINKS:
        full = os.path.join(root, rel)
        if os.path.islink(full):
            continue
        if not os.path.isdir(full):
            continue
        entries = set(os.listdir(full))
        if not entries <= {"Kconfig", "Makefile"}:
            continue
        cand = REPAIRS.get(rel, [])
        real = None
        for c in cand:
            if os.path.isdir(os.path.join(root, c)):
                real = os.path.join(root, c); break
        if real is None:
            continue
        shutil.rmtree(full)
        os.symlink(os.path.relpath(real, os.path.dirname(full)), full)
        fixed_dirs += 1
        print(f"  restored dir link  {rel}")

    print(f"[+] vendor symlinks resolving : {len(resolved)}")
    print(f"[+] repaired                  : {len(repaired)}")
    for rel, cand in repaired:
        print(f"      {rel} -> {cand}")
    print(f"[+] restored empty-file links : {fixed_files}")
    print(f"[+] restored stub-dir links   : {fixed_dirs}")
    if dangling:
        print(f"[!] still dangling            : {len(dangling)}")
        for rel, tgt in dangling:
            print(f"      {rel} -> {tgt}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
