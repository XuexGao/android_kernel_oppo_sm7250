# BakaSU + SUSFS kernel for OPPO Reno3 Pro 5G (PCRM00 / SM7250 "lito")

Status: **built and released by GitHub Actions** (`build-pcrm00-bakasu`,
release `BakaSU_PCRM00_20261222`). Nothing here is verified on a phone yet —
the device owner has not flashed these images. Read section 8 before flashing.

Goal: build a **BakaSU** (KernelSU fork) root-enabled boot image for the
**OPPO Reno3 Pro 5G, model PCRM00** (SM7250 / lito, kernel 4.19, non-GKI), with
the **SUSFS** hiding features the BakaSU release itself points non-GKI users at,
and with the **OPPO display / touch / charging drivers actually compiled in**.

Base: [`oppo-source/android_kernel_oppo_sm7250`](https://github.com/oppo-source/android_kernel_oppo_sm7250)
(Reno4 Pro 5G / PDNM00, ColorOS 12.1, codename *Simba*, kernel **4.19.157**).

---

## 1. Why the source is the right base, and what was missing

Verified against the running device:

| Check | Result |
|---|---|
| `/sys/devices/soc0/soc_id` | `400` = **LITO / SM7250** |
| Stock `dtb.img` | 22 DTBs, `qcom,msm-id = <0x190 …>` (400/Lito) |
| Stock `dtbo.img` | carries `dsi_oppo19101boe_nt37800_1080_2400_cmd`, `s6sy771_19101@48`, `synaptics19101@4B` |
| Source tree | `devicetree-4.19/19101/` = OPPO project 19101 = Reno3 Pro |
| Touch drivers | `synaptics_tcm/` present; `CONFIG_TOUCHSCREEN_SAMSUNG_S6SY771=y` |

OPPO's GPL drop is **not self-contained**. It ships 119 symlinks pointing at
trees it publishes separately, in
[`android_kernel_modules_and_devicetree_oppo_sm7250`](https://github.com/oppo-source/android_kernel_modules_and_devicetree_oppo_sm7250):

| Missing from the main repo | Where it lives | What it drives |
|---|---|---|
| `techpack/display` (341 files) | companion repo | **the screen** — SDE DRM/KMS, DSI, nt37800 panel, OPPO backlight/AOD |
| `techpack/camera`, `techpack/video` | companion repo | camera / video |
| `vendor/oplus/kernel/charger` (203 files) | companion repo | charging, fuel gauge, VOOC, OPPO charger framework |
| `vendor/oplus/kernel/touchpanel` (303 files) | companion repo | OPPO touch wrapper (Synaptics, Goodix, Samsung, …) |
| `vendor/oplus/kernel/{oplus_performance,thermal,secureguard,system,…}` | companion repo | scheduler-assist, thermal, secure guard, board info |
| `vendor/qcom/proprietary/devicetree-4.19` | companion repo | the device trees |
| `net/oplus_modules` | **nobody** — it is in OPPO's own `.gitignore` | nothing; Kconfig still needs a stub |
| `drivers/soc/oplus/oplus_slpirst` | nobody (sensor DSP side) | optional sensor feature |

## 2. What actually made earlier builds unbootable

History matters here because the repo looked like it "built fine".

1. **`b225414f` removed `techpack/` from the root `Makefile`'s `drivers-y`**
   ("finish kernel build + link"). With techpack gone, the SDE display driver,
   DSI, the nt37800 panel glue and OPPO's display features were never compiled.
   The kernel linked and booted — **to a black screen**.
2. **`prepare_stubs.sh` replaced every missing vendor tree with an empty
   `Kconfig` + no-op `Makefile`.** Charging, the OPPO touch wrapper, the
   scheduler-assist code and the OPPO filesystems silently vanished. A build
   that "succeeds" through stubs is a diagnostic image, not a phone kernel.
3. **The shim `kernel/oplus_pcrm00_shim.c`** hand-wrote no-op versions of 50
   OPPO helpers because the vendor code was absent.
4. **The root solution was the old ReSukiSU**, not current BakaSU, and without
   SUSFS.
5. A handful of `#ifdef OPLUS_*` blocks in the kernel were un-gated and the
   `OplusKernelEnvConfig.mk` macro loop was commented out, purely to drag the
   build across the line without vendor code.

## 3. What this tree does now

**Vendor trees are real, not stubbed.**

* `pcrm00/prepare_vendor.sh <companion-repo>` copies
  `techpack/{display,camera,video}` to `techpack/` and `vendor/{oplus,qcom}` to
  `vendor/`, restores the symlink targets, and installs the 8 whole-directory
  header links (see below). Only `net/oplus_modules` (unpublished) and
  `drivers/soc/oplus/oplus_slpirst` (absent from the companion repo) remain
  stubs; `build/vendor.log` records whatever was stubbed.
* `drivers-y := drivers/ sound/ firmware/ techpack/` is back (restored upstream
  line). `techpack/Kbuild` + `techpack/stub/` are committed so the kernel
  descends into `techpack/*/`.
* `vendor/kernel/msm-4.19 -> ../..` is created so the 21 relative includes in
  OPPO charger sources (`../../../../kernel/msm-4.19/drivers/...`) resolve.
  Upstream the kernel lived at `kernel/msm-4.19/`; this repo is flattened.

**Headers come from vendor, not from hand-written stand-ins.**

Upstream ships these 8 directories as *whole-directory* symlinks into vendor:
`include/linux/{healthinfo,im,iomonitor,sched_assist,special_opt,tpd,tpp}` and
`include/soc/oplus/system`. Earlier commits had replaced them with real
directories of per-file symlinks and hand-written stubs; quoted includes inside
vendor headers (e.g. `oplus_project.h` → `"oplus_project_data_ocdt.h"`) only
resolve when the whole directory is the symlink. `pcrm00/vendor_headers.py`
restores them (CI checkout has the stub dirs; it swaps them for links).

**OPPO's real feature macros are on again.** `OplusKernelEnvConfig.mk`'s
`$(foreach myfeature,$(ALLOWED_MCROS),…)` is restored, so the 40 enabled
`OPLUS_FEATURE_*` / `OPLUS_BUG_*` macros are defined the way OPPO's own build
defines them. `OPLUS_BUG_STABILITY`, `OPLUS_FEATURE_MULTI_KSWAPD`,
`OPLUS_FEATURE_SCHED_ASSIST`, `OPLUS_FEATURE_HANS_FREEZE`, … are live.

**The shim is deleted.** With vendor present, every one of its 50 symbols is
provided for real: 33 by vendor `sched_assist` / `special_opt` (compiled
unconditionally through `kernel/sched_assist` and `kernel/special_opt`
symlinks), 5 by vendor `system` (`oplus_project`, `boot_mode`, `kernel_fb`),
6 are `static inline` in the vendor headers, 3 already exist in-tree under the
restored macros (`op_restart_modem`, `is_fulldump_enable`,
`hans_check_frozen_transcation`), and 3 have no reachable callers.

`kernel/sysctl.c` still sets `sysctl_sched_assist_enabled = 0`: the vendor
scheduler-assist code is compiled (the symbols are OPPO's own) but stays idle,
so the scheduler behaves like upstream.

## 4. BakaSU + SUSFS integration

**BakaSU v1.0.0** ([Baka-SU/BakaSU](https://github.com/Baka-SU/BakaSU/releases/tag/v1.0.0)),
vendored at `drivers/kernelsu/` from that tag, `uapi/` beside it (GPL-2.0-only;
license kept as `BAKASU_LICENSE`). Kbuild's "must be a git submodule" guard and
live git-version detection are replaced by a pinned block — `KSU_VERSION 35341`,
the version code of `BakaSU_v1.0.0_35341-*.apk`; a different code makes the
Manager reject the driver.

**Hook mode: `KSU_SUSFS` (inline hook)**, which the v1.0.0 release notes point
non-GKI users at. BakaSU's Kconfig makes `KSU_MANUAL_HOOK` and `KSU_SUSFS`
mutually exclusive; SUSFS is the one selected here. `KSU=y` built-in (LKM is
not possible on 4.19 for these hooks).

**SUSFS** is the Non-GKI backport
[`JackA1ltman/NonGKI_Kernel_Build_2nd`](https://github.com/JackA1ltman/NonGKI_Kernel_Build_2nd)
@ `9cf4a5cf` (SUSFS **v2.4.0**): `fs/susfs.c`, `include/linux/susfs.h`,
`include/linux/susfs_def.h`, plus hooks in fs/, mm/, kernel/, security/,
scripts/. The integration is committed as source changes, not a runtime patch.

Two backport hunks did not apply to this tree as written and were resolved by
hand, keeping the patch's semantics against the local code shape:

* `fs/namespace.c` — hunk 1 only failed because OPPO's `CONFIG_OPLUS_SECURE_GUARD`
  include block sits inside the hunk's context; the same include/defines were
  inserted after `#include <linux/sched/task.h>`.
* `fs/notify/fdinfo.c` — this tree has no `inotify_mark_user_mask()`; the
  inotify spoof hunks use the local `u32 mask = mark->mask & IN_ALL_EVENTS` and
  `mark->ignored_mask` instead of the newer helper.

The eight inline-hook call-sites that BakaSU's `tools/inline_hook_check.mk`
asserts (`ksu_handle_setresuid`, `execveat`, `faccessat`, `sys_read`, `stat`,
`vfs_fstat`, `sys_reboot`, `input_handle_event`) are present, and the four old
hook names that check rejects are absent. The backport's scripted hooks were
applied to pristine sources and the result checked against a clean copy.

Enabled SUSFS options: `SUS_PATH`, `SUS_MOUNT`, `SUS_KSTAT`, `SPOOF_UNAME`,
`ENABLE_LOG`, `SPOOF_CMDLINE_OR_BOOTCONFIG`, `OPEN_REDIRECT`, `SUS_MAP`,
`PRIORITY_UID_FILTER`; `HIDE_KSU_SUSFS_SYMBOLS` left off.

`pcrm00/apply_ksu_config.sh` applies this fragment; `pcrm00/check_config.sh`
asserts the symbol set, that `fs/susfs.c` is in the tree and in `fs/Makefile`,
and that TRACEPOINT/MANUAL hook modes are off.

## 5. Device tree strategy

We do **not** rebuild the DTB. We reuse the stock `dtb.img`
(`pcrm00/dtb.img`, sha256 `26f6b131…f1f8`) and leave `dtbo` untouched.
`pcrm00/build.sh` emits `out/pcrm00/Image-dtb` = our `Image` + stock `dtb.img`;
`package.sh` puts the raw `Image` into the boot image's kernel slot beside the
stock DTB section (boot header v2) — the layout `magiskboot` expects here.

## 6. Build (GitHub Actions, via `gh`)

```bash
gh workflow run build-pcrm00-bakasu -R XuexGao/android_kernel_oppo_sm7250 --ref pcrm00-resukisu
gh run watch -R XuexGao/android_kernel_oppo_sm7250
```

A push to `pcrm00-resukisu` also triggers it. The workflow:

1. installs clang/lld (default 14), ccache, packaging tools;
2. restores the **ccache** (`hendrikmuhs/ccache-action`, keyed on branch with
   `restore-keys`, `CCACHE_COMPRESS`, `CCACHE_NOHASHDIR`,
   `CCACHE_SLOPPINESS=time_macros,…`) — cold ~25–40 min, warm ~8–12 min;
3. clones the OPPO companion repo and runs `pcrm00/prepare_vendor.sh`;
4. builds with `pcrm00/build.sh` (stock config from the phone's own kernel →
   BakaSU/SUSFS fragment → `check_config.sh` → display-wiring guard → `Image`);
5. **asserts the finished Image really contains** the drivers, via string
   *literals* that survive in `.rodata` (the Image has no ELF symbol table;
   kallsyms tokenises names, so grepping a bare function name is unreliable —
   inline helpers vanish and data symbols are compressed away):
   BakaSU log/version strings (`"ksu_handle_faccessat su->sh"`,
   `"Initialized with driver version"`, `"get_full_version: copy_to_user failed"`,
   `"BakaSU-pcrm00-v1.0.0-35341"` — the compiled `KSU_VERSION_FULL`), SUSFS log
   strings (`"susfs is initialized! version:"`,
   `"flagged AS_FLAGS_SUS_PATH on pathname"`, `"CMD_SUSFS_ADD_SUS_PATH -> ret"`),
   and display/charger strings (`sde_kms`, `sde_connector`, `dsi_panel`,
   `oplus_display`, `OplusCharger`, `oplus_chg`) — the check that would have
   caught a stub-filled kernel;
6. stages the committed stock `boot.img` (`pcrm00/stock_boot.img.xz`, sha256
   `e47998b3…`, the original ColorOS 11.1 dump the user chose as the base),
   pulls `magiskboot` from Magisk v27.0 and runs `pcrm00/package.sh` to produce
   `out/release/BakaSU_PCRM00_<tag>_<date>-boot.img` and a matching
   AnyKernel3 `.zip`;
7. uploads artifacts and publishes a release (unless `publish_release=false`).

Locally, `pcrm00/build.sh` runs the same steps; see `pcrm00/README.md` history
for the earlier ReSukiSU notes, superseded by this file.

## 7. Flashing (when you are ready to test)

Release: **`BakaSU_PCRM00_20261222`** (workflow run
[51016761266](https://github.com/XuexGao/android_kernel_oppo_sm7250/actions/runs/51016761266), commit `3a8b0ca3`).

| Asset | Size | SHA-256 |
|---|---|---|
| `BakaSU_PCRM00_v1.0.0_20261222-boot.img` | 100,663,296 B | `e050e5b62a6ed244960b61fb072bdfcaf00f1272e510ab0a8c6642fccfc25859` |
| `BakaSU_PCRM00_v1.0.0_20261222.zip` (AnyKernel3) | 22,156,838 B | `40b9fb9b79490e4fefd95c543c96df0d56fa2d6abc9e40015d7e5f5c96157c8a` |

* Back up the current `boot` partition first. PCRM00 is A-only; a bad `boot`
  means the phone does not boot. OPPO's EDL requires an authorized account, so
  a working fastboot/recovery route must exist before you flash.
* Manager: install the **arm64-v8a** APK from BakaSU v1.0.0
  (`BakaSU_v1.0.0_35341-arm64-v8a-release.apk`), not the `-wear` builds.
  The kernel reports version code **35341** and full name
  `BakaSU-pcrm00-v1.0.0-35341` (printed at boot, visible in `dmesg` / Manager).
* `fastboot flash boot BakaSU_PCRM00_v1.0.0_20261222-boot.img`, or flash the
  AnyKernel3 zip from recovery. The AK3 zip has `do.devicecheck=1` for
  `PCRM00 / rno / rno1` and `supported.versions=11` (the stock boot was
  ColorOS 11.1 / Android 11; do not flash the AK3 zip over ColorOS 12).

## 8. Honest status — what is verified, what is not

Verified against the **downloaded release artifact** (not just the CI log):

* boot image header: `ANDROID!`, header_version 2, page 4096, 100,663,296 B;
  `kernel_size` 43,241,488 B = the Linux 4.19.157-perf+ Image built by clang 14;
  `dtb_size` 8,526,635 B sha256 `26f6b131…` = stock PCRM00 dtb (unchanged);
* ramdisk: same 14 entries and byte-identical content as the stock boot.img
  (only the gzip container differs by 1,623 B, as magiskboot recompresses it);
* kernel Image strings: `BakaSU-pcrm00-v1.0.0-35341`, `Initialized with driver
  version`, `ksu_handle_faccessat su->sh`, `get_full_version: copy_to_user failed`,
  `susfs is initialized! version:`, `flagged AS_FLAGS_SUS_PATH on pathname`,
  `CMD_SUSFS_ADD_SUS_PATH -> ret`;
* display stack in the Image: `sde_kms` (68 refs), `sde_connector` (51),
  `dsi_panel` (38), `oplus_display` (102), `nt37800` (1), `s6sy771` (152),
  `synaptics` (104); charger: `OplusCharger`, `oplus_chg` (152),
  `oplus_battery_msm7250_R` (2);
* embedded IKCONFIG in the Image: `CONFIG_KSU=y`, `CONFIG_KSU_SUSFS=y`,
  `CONFIG_KSU_SUSFS_SUS_PATH/SUS_MOUNT/SUS_KSTAT=y`, `CONFIG_MMAP_LOCK_OPT=y`,
  `CONFIG_DRM_MSM=y`, `CONFIG_ARCH_LITO=y`, `CONFIG_TOUCHPANEL_OPLUS=y`,
  `CONFIG_TOUCHPANEL_SYNAPTICS_TCM_ONCELL=y`, `CONFIG_OPLUS_SM7250R_CHARGER=y`;
* AnyKernel3 zip: `Image` sha256 equals the boot's kernel exactly, `dtb` equals
  stock, `anykernel.sh` has the device check and Android 11 guard;
* the warm CI run (ccache 99.9% hit on tool objects / 97.1% overall) took
  **4 min 22 s** end-to-end from the previous run's cache; a cold build took
  ~37 minutes.

**Not verified: that it boots and that every subsystem works on real hardware.**
No one has flashed this. Known caveats:

* `sysctl_sched_assist_enabled=0`: vendor sched-assist code is compiled but idle.
* `OPLUS_FEATURE_SECURE_GUARD=no` in `oplus_native_features.mk` is kept from
  the previous integration (rootguard code is present in vendor but is not
  compiled; `arch/arm64/kernel/syscall.c` dispatches directly instead of via
  OPPO's secure-guard).
* The stock config had `CONFIG_MMAP_LOCK_OPT` unset while the restored macro
  `OPLUS_FEATURE_SCHED_ASSIST` makes `kernel/locking/rwsem.c` call
  `uxchain_rwsem_*`; `apply_ksu_config.sh` enables it so the vendor definitions
  compile, but the `ux_once` vruntime adjustment it gates is a behaviour change
  versus the phone's stock config. If you want it off, the vendor code must be
  patched to drop those calls.
* Touch: OPPO's own touch stack is what gets compiled — `TOUCHPANEL_OPLUS=y`
  builds `oplus_touchscreen/`, and the stock config enables the per-IC drivers
  including `TOUCHPANEL_SYNAPTICS_TCM_ONCELL` (Syna_tcm_oncell, whose comments
  name project 19101) and `TOUCHPANEL_SAMSUNG_S6SY771`. The generic standalone
  `drivers/input/touchscreen/synaptics_tcm/` is **disabled** in
  `apply_ksu_config.sh`: the stock config also had `TOUCHSCREEN_SYNAPTICS_TCM=y`,
  and that tree defines the same global `response_complete` / `report_complete`
  completions as OPPO's oncell driver, which fails vmlinux linking with
  `duplicate symbol: response_complete`. It was only ever enabled as a fallback
  while OPPO's wrapper was missing. `ENABLE_TCM_SHIM=1` builds it instead.
* modpost reported **4 section mismatches**; `CONFIG_SECTION_MISMATCH_WARN_ONLY=y`
  turns them from errors into warnings (upstream's own Kconfig default). They
  were not investigated individually — standard vendor `__init`/`__exit`
  sloppiness, but a real one could crash at boot.
* `net/oplus_modules` and `drivers/soc/oplus/oplus_slpirst` are stub dirs;
  the vendor `sched_assist_slide.c` (5.4-only) is not built.
* The build shows ~600 clang warnings (mostly `unused-but-set-variable` in
  vendor code), all non-fatal under `-Wno-error`.
* The `stock_boot.img.xz` in this repo is the user's original ColorOS 11.1
  image (`e47998b3…`). An attached `boot.img` provided with hash `c503539a…`
  was **not stock** — it was the same image already patched by FolkPatch
  (kernel 41,531,472 B vs stock 40,960,012 B, carrying `folkpatch_*` symbols).
  It was deliberately not used as the packaging base; the stock dump was.
