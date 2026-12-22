#!/usr/bin/env python3
"""Replace the hand-written include/soc/oplus/system headers with the real ones.

include/soc/oplus/system is OPPO's own header directory: upstream ships it as a
symlink into vendor/oplus/kernel/system/include. An earlier round, working
without the vendor tree, replaced it with a directory of hand-written
stand-ins - some empty stubs, some patched copies. Those are now wrong in the
most dangerous way: they declare less than the real headers do, so a caller that
needs do_poweroff_early() compiles against a stub that does not declare it and
fails at the *use* site, far from the cause.

Run from prepare_vendor.sh after vendor/ is in place. Idempotent.
"""
import os
import sys

repo = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else ".")
shimdir = os.path.join(repo, "include/soc/oplus/system")
realdir = os.path.join(repo, "vendor/oplus/kernel/system/include")

if not os.path.isdir(realdir):
    print("  WARN vendor/oplus/kernel/system/include absent; leaving headers as-is")
    sys.exit(0)

replaced, kept = [], []
for name in sorted(os.listdir(shimdir)):
    full = os.path.join(shimdir, name)
    if not (os.path.isfile(full) or os.path.islink(full)):
        continue
    real = os.path.join(realdir, name)
    if os.path.exists(real):
        if os.path.islink(full):
            if os.readlink(full) == os.path.relpath(real, shimdir):
                replaced.append((name, "(already linked)"))
                continue
            os.remove(full)
        else:
            os.remove(full)
        os.symlink(os.path.relpath(real, shimdir), full)
        replaced.append((name, "linked"))
    else:
        kept.append(name)

print(f"  real vendor headers linked : {len(replaced)}")
for n, how in replaced:
    print(f"      {n:34s} {how}")
if kept:
    print(f"  kept hand-written          : {len(kept)} ({', '.join(kept)})")
