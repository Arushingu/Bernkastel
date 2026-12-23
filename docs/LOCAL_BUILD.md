# Local Build Guide (Linux x86_64 PC / VPS)

This guide explains how to build Bernkastel (`android16-6.12-2025-09`, Linux `6.12.38`, `arm64`) locally on an **x86_64 Linux** PC or VPS using Google's official Kleaf/Bazel toolchain.

> [!NOTE]
> **Why x86_64 Linux is required:** Google's ACK `common-android16-6.12-2025-09` manifest ships prebuilt `x86_64` host binaries (`clang`, `rustc`, `pahole`, `gendwarfksyms`, `dtc`, and Bazel/Kleaf). Native `aarch64` environments (such as on-device containers) cannot execute the Kleaf prebuilt toolchain directly without slow emulation, and mixing distro toolchains risks breaking `CONFIG_RUST=y` or GKI `MODVERSIONS` CRCs.

---

## 1. Host Requirements

| Resource | Recommended | Minimum |
| :--- | :--- | :--- |
| **OS / Arch** | Ubuntu 24.04 LTS / Debian 12+ / Arch Linux (`x86_64`) | Any modern `x86_64` Linux |
| **RAM** | `16 GB`+ | `8 GB` RAM + `8 GB` swap |
| **Disk** | `60 GB`+ free SSD/NVMe | `50 GB` free |
| **Network** | Stable connection (`repo sync` fetches ~12-15 GB) | Resumable with `repo sync` |

### Install Host Dependencies

**Ubuntu / Debian:**
```bash
sudo apt-get update
sudo apt-get install -y \
  git curl jq unzip zip ccache python3 perl \
  build-essential libssl-dev bison flex libelf-dev dwarves lz4
```

**Arch Linux:**
```bash
sudo pacman -S --needed \
  git curl jq unzip zip ccache python perl \
  base-devel openssl bison flex libelf pahole lz4
```

*(On a remote VPS, run long sync/build commands inside `tmux` or `screen` so an SSH disconnect does not interrupt compilation.)*

---

## 2. Initialize Workspace & Sync ACK `6.12.38`

Keep the build workspace **outside** the `Bernkastel` Git checkout so build artifacts never dirty the repository:

```bash
export BERNKASTEL="$PWD"                     # path to your cloned Bernkastel repo
export WORK="$HOME/bernkastel-build"         # scratch build root (~50 GB)
export KERNEL_ROOT="$WORK/android16-6.12-38"
export DEFCONFIG="$KERNEL_ROOT/common/arch/arm64/configs/gki_defconfig"
export SUSFS4KSU="$WORK/susfs4ksu"
export ANYKERNEL3="$WORK/AnyKernel3"

mkdir -p "$KERNEL_ROOT" "$WORK/bin" "$HOME/.cache/bazel"
curl -fsSL https://storage.googleapis.com/git-repo-downloads/repo -o "$WORK/bin/repo"
chmod +x "$WORK/bin/repo"
export PATH="$WORK/bin:$PATH"
```

Clone packaging and SUSFS dependencies:

```bash
git clone https://github.com/WildKernels/AnyKernel3.git -b gki-2.0 "$ANYKERNEL3"
rm -rf "$ANYKERNEL3/.git"
git clone --depth=1 https://gitlab.com/simonpunk/susfs4ksu.git -b gki-android16-6.12-dev "$SUSFS4KSU"
```

Sync Google ACK `common-android16-6.12-2025-09` (`6.12.38`):

```bash
cd "$KERNEL_ROOT"
repo init --depth=1 \
  -u https://android.googlesource.com/kernel/manifest \
  -b common-android16-6.12-2025-09 --repo-rev=v2.16
repo sync -c -j"$(nproc)" --no-tags --fail-fast
```

Verify the synced kernel sublevel is `38`:

```bash
grep '^SUBLEVEL = ' "$KERNEL_ROOT/common/Makefile"
```

---

## 3. Apply Security Fixes, SukiSU-Nova, SUSFS & Patches

### 3.1 Security Fixes (`CVE-2026-43499` + `6.12.39+` Backports)

```bash
cd "$KERNEL_ROOT/common"
source "$BERNKASTEL/scripts/lib/kconfig.sh"

bash "$BERNKASTEL/security_patch/apply_cve_2026_43499.sh" 38 "$BERNKASTEL/security_patch"
apply_patch_once "$BERNKASTEL/patches/stable-fixes-6.12.patch" \
  drivers/android/binder.c 'binder_free_txn_fixups\(t_outdated\);' \
  "6.12.39+ stable fixes"
```

Fix `resolve_btfids` on hosts with `glibc >= 2.38`:

```bash
sed -i '/\$(Q)\$(MAKE) -C \$(SUBCMD_SRC) OUTPUT=\$(abspath \$(dir \$@))\/ \$(abspath \$@)/s//$(Q)$(MAKE) -C $(SUBCMD_SRC) EXTRA_CFLAGS="$(CFLAGS)" OUTPUT=$(abspath $(dir $@))\/ $(abspath $@)/' \
  "$KERNEL_ROOT/common/tools/bpf/resolve_btfids/Makefile"
```

### 3.2 SukiSU-Nova & SUSFS

```bash
cd "$KERNEL_ROOT"
# Use "builtin" with SUSFS, or "main" without SUSFS
curl -fsSL https://git.nya.shirkneko.top:20003/shirkneko/SukiSU/raw/branch/main/kernel/setup.sh \
  | bash -s -- builtin

bash "$BERNKASTEL/scripts/ksu_post_setup.sh" KernelSU
bash "$BERNKASTEL/scripts/ksu_uapi_sync/sync_uapi.sh" KernelSU
bash "$BERNKASTEL/scripts/sukisu_compat/apply.sh" KernelSU
bash "$BERNKASTEL/scripts/susfs_fixes/apply.sh"

# Save clean baseline defconfig before appending fragment options
cp "$DEFCONFIG" "$DEFCONFIG.orig"
```

### 3.3 Optional Bernkastel Patches & Configs

Apply any subset of patches from `patches/` inside `$KERNEL_ROOT/common`. Below is the core performance/idle/network stack (mirroring [`.github/workflows/build.yml`](../.github/workflows/build.yml)):

```bash
cd "$KERNEL_ROOT/common"
source "$BERNKASTEL/scripts/lib/kconfig.sh"

# Core KSU + SUSFS + HZ=1000 + WQ power-efficient
kconfig_set CONFIG_KALLSYMS_ALL y
kconfig_set CONFIG_TMPFS_XATTR y
kconfig_set CONFIG_TMPFS_POSIX_ACL y
kconfig_set CONFIG_KSU y
kconfig_set CONFIG_HZ_1000 y
kconfig_set CONFIG_WQ_POWER_EFFICIENT_DEFAULT y
for cfg in \
  KSU_SUSFS KSU_SUSFS_SUS_PATH KSU_SUSFS_SUS_MOUNT KSU_SUSFS_SUS_KSTAT \
  KSU_SUSFS_SPOOF_UNAME KSU_SUSFS_ENABLE_LOG \
  KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG \
  KSU_SUSFS_OPEN_REDIRECT KSU_SUSFS_SUS_MAP; do
  kconfig_set "CONFIG_$cfg" y
done

# BORE 7.0.4 (must run bore_kabi relocation to preserve GKI KMI!)
apply_patch_once "$BERNKASTEL/patches/bore-7.0.4-gki-6.12.patch" \
  init/Kconfig '^config SCHED_BORE$' "BORE 7.0.4"
python3 "$BERNKASTEL/scripts/bore_kabi/bore12_state.py" include/linux/sched.h
FILES=$(grep -rl -- '->bore\.\|= &.*->bore;' include/linux/sched/bore.h kernel include 2>/dev/null || true)
python3 "$BERNKASTEL/scripts/bore_kabi/bore12_flat.py" \
  include/linux/sched/bore.h kernel/sched/bore.c kernel/sched/fair.c \
  kernel/futex/waitwake.c kernel/fork.c $FILES
grep -q '^#include <linux/slab.h>' kernel/sched/bore.c || \
  sed -i '0,/#include <linux\/cpuset.h>/s//#include <linux\/cpuset.h>\n#include <linux\/slab.h>/' kernel/sched/bore.c
kconfig_set CONFIG_SCHED_BORE y

# ADIOS + WBT auto-disable + BFQ/mq-deadline fallback
apply_patch_once "$BERNKASTEL/patches/adios-4.0.0-rc1-6.12.patch" \
  block/Kconfig.iosched '^config MQ_IOSCHED_ADIOS' "ADIOS"
apply_patch_once "$BERNKASTEL/patches/adios-disable-wbt-6.12.patch" \
  block/adios.c 'ELEVATOR_FLAG_DISABLE_WBT' "ADIOS WBT"
apply_patch_once "$BERNKASTEL/patches/io-sched-defaults-6.12.patch" \
  block/elevator.c 'elevator_find_get\("bfq"\)' "I/O defaults"
for cfg in MQ_IOSCHED_ADIOS MQ_IOSCHED_DEFAULT_ADIOS IOSCHED_BFQ MQ_IOSCHED_DEADLINE MQ_IOSCHED_KYBER; do
  kconfig_set "CONFIG_$cfg" y
done

# CPUIdle NAP v0.6.7-fp (default) + TEO fallback + Reflex v0.4.0 CPUFreq
apply_patch_once "$BERNKASTEL/patches/cpuidle-teo-default-6.12.patch" \
  drivers/cpuidle/governors/teo.c '^[[:space:]]*\.rating =[[:space:]]*21,' "TEO"
apply_patch_once "$BERNKASTEL/patches/cpuidle-nap-arm64-6.12.patch" \
  drivers/cpuidle/governors/nap/nap.c 'NAP_VERSION' "NAP v0.6.7-fp"
apply_patch_once "$BERNKASTEL/patches/cpufreq-reflex-0.4.0-6.12.patch" \
  drivers/cpufreq/cpufreq_reflex.c 'CPUFREQ_REFLEX_VERSION' "Reflex v0.4.0"
for cfg in CPU_IDLE_GOV_TEO CPU_IDLE_GOV_NAP CPU_FREQ_GOV_SCHEDUTIL CPU_FREQ_GOV_REFLEX; do
  kconfig_set "CONFIG_$cfg" y
done

# MT6789 ARMv8.2-A + inline LSE (skip on ARMv8.0-only SoCs) + 64 KB mTHP + USB HID poll
apply_patch_once "$BERNKASTEL/patches/cpu-opt-mt6789-6.12.patch" \
  arch/arm64/Makefile '-march=armv8\.2-a\+lse\+crc\+rcpc' "MT6789 opt + LSE"
apply_patch_once "$BERNKASTEL/patches/mthp-64k-default-6.12.patch" \
  mm/huge_memory.c 'huge_anon_orders_always = BIT\(16 - PAGE_SHIFT\);' "64 KB mTHP"
apply_patch_once "$BERNKASTEL/patches/usb-hid-min-poll-6.12.patch" \
  drivers/usb/core/config.c 'ifp->desc\.bInterfaceClass == USB_CLASS_HID' "USB HID poll"

# BBRv3 + fq + TCP/VM/low-latency/CRC32 PMULL/zstd
apply_patch_once "$BERNKASTEL/patches/bbrv3-gki-6.12.patch" \
  net/ipv4/tcp_bbr3.c 'bbr_register' "BBRv3"
apply_patch_once "$BERNKASTEL/patches/tcp-low-latency-6.12.patch" \
  net/ipv4/tcp_ipv4.c 'sysctl_tcp_slow_start_after_idle = 0;' "TCP low-latency"
apply_patch_once "$BERNKASTEL/patches/lifo-accept-6.12.patch" \
  include/linux/wait.h 'prepare_to_wait_exclusive_lifo' "LIFO accept"
apply_patch_once "$BERNKASTEL/patches/thp-shmem-advise-6.12.patch" \
  mm/shmem.c 'shmem_huge __read_mostly = SHMEM_HUGE_ADVISE' "shmem THP"
apply_patch_once "$BERNKASTEL/patches/low-latency-tweaks-6.12.patch" \
  mm/swap.c 'page_cluster = 0;' "Low-latency tweaks"
apply_patch_once "$BERNKASTEL/patches/vm-sched-low-latency-6.12.patch" \
  fs/dcache.c 'sysctl_vfs_cache_pressure __read_mostly = 50;' "VM/sched tweaks"
apply_patch_once "$BERNKASTEL/patches/le9uo-gki-6.12.patch" \
  mm/vmscan.c 'sysctl_workingset_protection __read_mostly = false;' "le9uo working set protection"
# Optional/experimental kcompressd async swap compression (disabled by default):
# kconfig_set CONFIG_SWAP y
# apply_patch_once "$BERNKASTEL/patches/kcompressd-gki-6.12.patch" \
#   mm/page_io.c 'static bool kcompressd_store\(struct folio \*folio\)' "kcompressd async swap"
apply_patch_once "$BERNKASTEL/patches/arm64-crc32-pmull-6.12.patch" \
  arch/arm64/lib/crc32-glue.c 'crc32_pmull' "CRC32 PMULL"
apply_patch_once "$BERNKASTEL/patches/zstd-1.5.6-6.12.patch" \
  include/linux/zstd_lib.h 'ZSTD_VERSION_RELEASE  6' "zstd 1.5.6"
for cfg in TCP_CONG_ADVANCED TCP_CONG_BBR3 TCP_CONG_BBR DEFAULT_BBR3 NET_SCH_DEFAULT DEFAULT_FQ ZRAM_DEF_COMP_LZ4; do
  kconfig_set "CONFIG_$cfg" y
done
kconfig_set CONFIG_DEFAULT_TCP_CONG '"bbr3"'
kconfig_set CONFIG_DEFAULT_NET_SCH '"fq"'
kconfig_unset CONFIG_ZRAM_DEF_COMP_LZORLE
kconfig_unset CONFIG_PID_IN_CONTEXTIDR
kconfig_unset CONFIG_WQ_WATCHDOG
```

*(For optional Droidspaces, BBG, NoMount, extra drivers, or hardening-bypass toggles, see the exact steps in [`.github/workflows/build.yml`](../.github/workflows/build.yml). Keep `CONFIG_SOFTLOCKUP_DETECTOR=y` and `CONFIG_CGROUP_PIDS=n` to preserve GKI KMI.)*

### 3.4 Prepare Kleaf & Generate Config Fragment

```bash
cd "$KERNEL_ROOT"
source "$BERNKASTEL/scripts/lib/kconfig.sh"

python3 "$BERNKASTEL/scripts/kleaf_fixes/disable_check_defconfig.py" \
  ./common/BUILD.bazel \
  ./build/kernel/kleaf/common_kernels.bzl \
  ./build/kernel/kleaf/impl/common_kernels.bzl
python3 "$BERNKASTEL/scripts/kleaf_fixes/strip_kmi_strict_mode.py" ./common/BUILD.bazel
sed -i '/^[[:space:]]*"protected_exports_list"[[:space:]]*:[[:space:]]*"android\/abi_gki_protected_exports_aarch64",$/d' ./common/BUILD.bazel
sed -i '/^[[:space:]]*protected_module_names_list[[:space:]]*=[[:space:]]*":gki_[a-z0-9_]*_protected_module_names",$/d' ./common/BUILD.bazel
rm -rf ./common/android/abi_gki_protected_exports_*
sed -i "/stable_scmversion_cmd/s/-maybe-dirty//g" ./build/kernel/kleaf/impl/stamp.bzl

SHA7=$(git -C "$BERNKASTEL" rev-parse --short=7 HEAD)
kconfig_set CONFIG_LOCALVERSION "\"-Bernkastel-g${SHA7}\""

# Extract delta into Kleaf defconfig fragment and restore gki_defconfig
FRAG="common/arch/arm64/configs/ksu.fragment"
diff "$DEFCONFIG.orig" "$DEFCONFIG" | grep '^>' | sed 's/^> //; s/^[[:space:]]*//' > "$FRAG" || true
cp "$DEFCONFIG.orig" "$DEFCONFIG"
```

---

## 4. Compile with Bazel / Kleaf

```bash
cd "$KERNEL_ROOT"
tools/bazel build \
  --disk_cache="$HOME/.cache/bazel" \
  --config=fast \
  --lto=none \
  --defconfig_fragment=//common:arch/arm64/configs/ksu.fragment \
  //common:kernel_aarch64_dist
```

On an `8 GB` RAM machine/VPS, cap Bazel concurrency if memory gets tight:

```bash
tools/bazel build \
  --disk_cache="$HOME/.cache/bazel" \
  --config=fast \
  --lto=none \
  --jobs=4 \
  --local_ram_resources=6144 \
  --defconfig_fragment=//common:arch/arm64/configs/ksu.fragment \
  //common:kernel_aarch64_dist
```

Verify the built `Image` banner and final `.config`:

```bash
strings ./bazel-bin/common/kernel_aarch64/Image | awk '/^Linux version / && !seen { print; seen=1 }'
grep -E '^CONFIG_(HZ|LTO_NONE|RUST|CFI_CLANG|SCHED_BORE|CPU_IDLE_GOV_NAP|CPU_FREQ_GOV_REFLEX|MQ_IOSCHED_DEFAULT_ADIOS|DEFAULT_BBR3|WQ_POWER_EFFICIENT_DEFAULT|KPM)=' \
  ./bazel-bin/common/kernel_aarch64/kernel_aarch64_dot_config
```

---

## 5. Package AnyKernel3 Zip (& Optional KPM Companion)

```bash
cp -f "$KERNEL_ROOT/bazel-bin/common/kernel_aarch64/Image" "$ANYKERNEL3/Image"
(cd "$ANYKERNEL3" && zip -r "$WORK/Bernkastel-local-6.12.38-AnyKernel3.zip" ./*)
sha256sum "$WORK/Bernkastel-local-6.12.38-AnyKernel3.zip"

# Optional: download and verify the matching KPM runtime LKM
bash "$BERNKASTEL/scripts/fetch_kpm_module.sh" "$WORK/kpm-artifacts"
```

---

## 6. Fast Incremental Rebuilds & Resetting Cleanly

Once the first build completes and warms `$HOME/.cache/bazel`:

- **Editing a kernel `.c` file or tweaking a patch** only recompiles the touched translation unit and relinks `vmlinux`/`Image` (typically **2-3 minutes** on a modern x86_64 PC). Just re-run the `tools/bazel build ...` command and re-zip `AnyKernel3`.
- **Resetting `common/` back to pristine ACK `6.12.38`** before testing a different patch stack:

```bash
git -C "$KERNEL_ROOT/common" reset --hard HEAD
git -C "$KERNEL_ROOT/common" clean -fdx
```
