# Bernkastel

Personal GitHub Actions workflow for building a KMI-preserving **Android 16 GKI `6.12.38`** (`android16-6.12-2025-09`, `arm64`) kernel with SukiSU-Nova, SUSFS, BORE, Reflex, NAP, ADIOS, BBRv3, and low-latency tuning.

| Base | Value |
| :--- | :--- |
| **Kernel** | Google ACK `common-android16-6.12-2025-09` (`6.12.38`, `arm64`) |
| **Build** | Bazel/Kleaf, `--lto=none`, `-O2`, `HZ=1000`, `NO_HZ_IDLE`, localversion `-Bernkastel-g<sha7>` |
| **Target CPU tuning** | ARMv8.2-A (`-march=armv8.2-a+lse+crc+rcpc -mtune=cortex-a76` + unconditional inline LSE atomics for Cortex-A76/A55 SoCs such as MT6789; disable `use_mt6789_cpu_opt` on ARMv8.0-only SoCs) |
| **Root & hiding** | SukiSU-Nova HEAD (`builtin` with SUSFS, `main` without), SUSFS (`gki-android16-6.12-dev`), Baseband Guard (BBG), NoMount |
| **Packaging** | AnyKernel3 zip (repacks the device's existing `boot` image) |

> [!CAUTION]
> **Use at your own risk.** Flashing a custom kernel can bootloop, corrupt data, or brick a device. Always back up the stock `boot` image before flashing. No responsibility is accepted for any device damage or data loss.

> [!WARNING]
> **Reduced kernel security by default.** To prioritize low latency, three default workflow toggles disable stock Android kernel mitigations and runtime hardening:
> - `disable_cpu_mitigations`: defaults `mitigations=off` and `kpti=off` (disables Spectre v2, Spectre v4/SSBD, Spectre-BHB, and KPTI).
> - `disable_mem_hardening`: disables kernel UBSAN (`CONFIG_UBSAN=n`) and automatic stack zeroing (`CONFIG_INIT_STACK_NONE=y`), bypasses SLUB freelist hardening/randomization (`mm/slub.c`), `hardened_usercopy`, and `KASAN_HW_TAGS`, disables KFENCE sampling (`CONFIG_KFENCE_SAMPLE_INTERVAL=0`), and enables slab merging (`CONFIG_SLAB_MERGE_DEFAULT=y`).
> - `disable_init_on_alloc`: disables `CONFIG_INIT_ON_ALLOC_DEFAULT_ON` (newly allocated heap pages/objects are not zeroed by default).
>
> All bypasses keep GKI 6.12 KMI structs and exported symbols intact, and each toggle can be turned off individually before triggering a build.

---

## Feature Stack

### Scheduling, CPUFreq & Idle
- **BORE `7.0.4`:** burst-oriented EEVDF/fair scheduler tuning, with per-task state relocated to KABI slot 8 (`scripts/bore_kabi/`) so `task_struct` and `module_layout` CRCs stay KMI-compatible with stock vendor modules.
- **Reflex `v0.4.0` CPUFreq governor (built-in):** `schedutil` plus a measured fast path for rising load. Measures real demand from `kcpustat` idle time and scales to the Energy Model optimal speed within one tick (`1 ms` at `HZ=1000`) after idle instead of waiting for PELT ramp-up. Built alongside `schedutil` and vendor governors (such as MediaTek `sugov_ext`) so it can be switched live without interfering with vendor boot init.
- **NAP `v0.6.7-fp` CPU idle governor (default, `rating = 25`):** clean-room pure-integer fixed-point (Q4.12 / Q16, UBSAN-clean) ARM64 implementation of the survival-distribution Neural Adaptive Predictor architecture. Uses 11 features (7 time features with 16-knot piecewise-linear octave embeddings + 4 dense system features), a compact ~4.3 KB/CPU MLP (`16` ReLU hidden units, `16` survival bins) initialized with pretrained mobile prior weights, `O(bins + states)` exact `E + lambda * L` cost minimization, a per-CPU `budget_ppm` latency controller, and masked cross-entropy online SGD deferred to `select()`. Calibrated for MediaTek `mtk_lpm`: handles driver-rejected idles (`< 0`) via fast step-down and per-state exponential backoff (`2 ms..512 ms`, cleared immediately once a deeper state succeeds so deep sleep recovers right away on screen-off), evaluates `avoid_ns`, overshoots, and `state_entries` against the actual entered state in `reflect()`, separates tied DT deep-idle residencies (`max(res_ns, 3 * exit_latency_ns)`), and skips suspend-only `s2idle` sentinel states (`>= 1 h`). Runs safely inside ARM64 `do_idle()` with IRQs disabled (zero FPU/NEON), while keeping `teo` (`rating = 21`) and `menu` (`rating = 20`) built in for live switching.
- **Low-latency & idle-efficiency defaults:** `HZ=1000`, `CONFIG_WQ_POWER_EFFICIENT_DEFAULT=y` (unbound power-efficient workqueues to keep big cores asleep alongside NAP), `sysctl_sched_migration_cost=300us`, `CONFIG_PID_IN_CONTEXTIDR=n`, and `CONFIG_WQ_WATCHDOG=n`.

### Memory, Storage & I/O
- **ADIOS `4.0.0-rc1` (testing):** multi-queue I/O scheduler with automatic `blk-wbt` disable on attach/detach (`adios-disable-wbt-6.12.patch`, matching BFQ); `adios_mode=adios` sets it as the default MQ scheduler, `adios_mode=fallback` falls back to BFQ (SQ) / `mq-deadline` (MQ), and `adios_mode=off` skips it.
- **64 KB anonymous mTHP + THP defaults:** enables 64 KB anonymous mTHP (`always`) via ARM64 contiguous PTEs (`ARM64_CONTPTE`, 16x TLB reach), sets THP defrag to `defer+madvise`, and defaults shmem/tmpfs THP to `ADVISE`.
- **VM & ZRAM tuning:** ZRAM `lz4` default with `page_cluster=0`, MGLRU `lru_gen_min_ttl=1000ms`, `dirty_background_ratio=5`, `dirty_ratio=10`, `dirty_writeback_interval=10s`, `vfs_cache_pressure=50`, `compaction_proactiveness=0`, `watermark_boost_factor=0`, `watermark_scale_factor=50`, `dm-crypt` workqueue bypass, and `lib/zstd` `1.5.6`.
- **le9uo working set protection (built-in, runtime opt-in):** `le9uo` `1.14a` adapted to ACK 6.12.38 with the `1.15` MGLRU `get_type_to_scan()` integration. Adds `vm.workingset_protection` (default `0`, enable with `sysctl -w vm.workingset_protection=1`) and configurable `vm.anon_min_ratio` (`1`), `vm.clean_low_ratio` (`15`), and `vm.clean_min_ratio` (`4`) thresholds.
- **kcompressd async swap compression (experimental, opt-in toggle):** KMI-safe refactor of `kcompressd-unofficial` `0.5` with private per-node state in `mm/page_io.c` (no `struct pglist_data` changes) that offloads `kswapd` swap compression to a per-node worker. Controlled at runtime by `vm.kcompressd` (`24` default, `0` disables, max `256`); disabled in the workflow by default (`use_kcompressd: false`).

### Networking
- **BBRv3 (`bbr3`) + `fq` defaults:** KMI-preserving Google BBRv3 port (`GFP_ATOMIC` init, OOM guards, deduplicated BTF kfuncs) compiled alongside stock BBR v1, paired with `fq` as the default qdisc plus `fq_codel`, `cake`, `pie`, and `fq_pie`.
- **TCP & socket latency tuning:** LIFO `accept()` wakeup order, `tcp_slow_start_after_idle=0`, `tcp_fastopen=3`, `tcp_notsent_lowat=16384`, `netdev_max_backlog=4096`, IPv6 NAT, WireGuard, and CIFS.

### CPU, Crypto, Input & Drivers
- **ARM64 codegen & crypto:** MT6789 `-march=armv8.2-a+lse+crc+rcpc -mtune=cortex-a76` plus unconditional inline ARMv8.1 LSE atomics (`arch/arm64/include/asm/lse.h`, trimming dual LL/SC + runtime `ALTERNATIVE` branches across kernel atomic sites for smaller `.text` and better L1I density), Linux 6.13 4-way interleaved PMULL CRC-32/CRC-32C backport, ARMv8 CE AES-CCM (`CRYPTO_AES_ARM64_CE_CCM`), and NEON bit-sliced AES / NHPoly1305 (`CRYPTO_AES_ARM64_BS`, `CRYPTO_AES_ARM64_NEON_BLK`, `CRYPTO_NHPOLY1305_NEON`).
- **Low-latency input:** async RCU `evdev` client reclaim and minimum USB HID interrupt endpoint polling (`bInterval = 1`: `1 ms` / 1000 Hz on Low/Full-Speed USB, `125 us` / 8000 Hz on High/SuperSpeed USB).
- **Extra built-in drivers:** native `NTFS3` (LZX/XPRESS + POSIX ACL) and Xbox/Nintendo/Logitech/HID gamepad force-feedback & controller support.

### Root, Containers & Security Fixes
- **SukiSU-Nova + KPM + SUSFS + BBG + NoMount:** includes SUSFS KMI/context normalizers, compile-time `scripts/kallsyms.c` filter sanitization (`scripts/susfs_fixes/apply.sh`), built-in `CONFIG_KPM=y` (`sukisu_kpm_bridge`), and the verified `kpm-android16-6.12.ko` companion runtime module (no binary `Image` patching required).
- **Containers:** Droidspaces (`SYSVIPC`, `IPC_NS`, `PID_NS`, `USER_NS`, `MACVLAN`, `DEVTMPFS`, netfilter/IPSet; `CONFIG_CGROUP_PIDS` stays off to preserve GKI 6.12 kABI) and `NTSync`.
- **Security & stability backports:** CVE-2026-43499 / CVE-2026-53163 rtmutex fix chain plus 9 curated `6.12.39+` KMI-safe upstream fixes (`patches/stable-fixes-6.12.patch`) covering Binder `TF_UPDATE_TXN` fd-leak/cleanup bugs, Futex requeue-PI UAFs, `get_robust_list` exec races, `sys_futex_requeue` flag mismatch UAF, robust-futex exit wakeup races, and an F2FS compressed-cluster truncate/writeback `BUG_ON` race.

Patch sources, design notes, and SHA256 checksums are documented in [patches/README.md](patches/README.md).

---

## Building

Builds run from [`.github/workflows/build.yml`](.github/workflows/build.yml) via **Actions** -> **Build Bernkastel 6.12.38** -> **Run workflow**. Every build automatically stamps `-Bernkastel-g<sha7>` and the current UTC timestamp.

For faster incremental iteration on an `x86_64` Linux PC or VPS (~2-3 minute rebuilds with a warm Bazel disk cache), see [docs/LOCAL_BUILD.md](docs/LOCAL_BUILD.md).

### Workflow Toggles (25 inputs)

| Category | Input | Default | Purpose |
| :--- | :--- | :---: | :--- |
| **Release** | `publish_release` | `false` | Publish AnyKernel3 zip, SukiSU manager APK, NoMount zip, and `kpm-android16-6.12.ko` to [Releases](https://github.com/Arushingu/Bernkastel/releases) |
| **Root & hiding** | `enable_susfs` | `true` | SUSFS root hiding (`gki-android16-6.12-dev`) |
| | `use_bbg` | `true` | Baseband Guard integration |
| | `use_nomount` | `true` | NoMount metamodule integration |
| **Sched / CPUFreq / Idle** | `use_bore` | `true` | BORE `7.0.4` CPU scheduler (KABI-safe) |
| | `use_reflex` | `true` | Reflex `v0.4.0` built-in CPUFreq governor |
| | `cpuidle_governor` | `nap` | Default CPU idle governor: `nap` (`v0.6.7-fp` ARM64 fixed-point NN, `rating=25`), `teo` (`rating=21`), or `stock` (`menu`) |
| **I/O & Memory** | `adios_mode` | `adios` | ADIOS `4.0.0-rc1` I/O scheduler: `adios` (default MQ), `fallback` (BFQ/`mq-deadline` default), or `off` |
| | `use_mthp_64k` | `true` | Enable 64 KB anonymous mTHP by default (`ARM64_CONTPTE`) |
| | `use_thp_advise` | `true` | Default shmem/tmpfs THP policy to `ADVISE` |
| | `use_le9uo` | `true` | `le9uo` `1.14a` working set protection (runtime opt-in; `vm.workingset_protection=0` default) |
| | `use_kcompressd` | `false` | Experimental `kcompressd` `0.5` async swap compression (`vm.kcompressd=0` disables) |
| | `use_zstd_update` | `true` | Update kernel `lib/zstd` to `1.5.6` |
| **Tuning & Network** | `use_perf_tuning` | `true` | BFQ/Kyber/deadline, `schedutil`, `WQ_POWER_EFFICIENT_DEFAULT`, ZRAM LZ4, ARM64 NEON AES-BS/NHPoly1305 |
| | `use_low_latency_tweaks` | `true` | No CONTEXTIDR/`wq_watchdog`, CRC32 PMULL, VM/VFS/sched defaults, `evdev` RCU, `dm-crypt` |
| | `use_net_enhance` | `true` | BBRv3 (`bbr3`) + `fq` defaults, TCP low-latency, CAKE/PIE, IPv6 NAT, WireGuard, CIFS |
| | `use_lifo_accept` | `true` | LIFO `accept()` wakeup order |
| | `use_mt6789_cpu_opt` | `true` | `-march=armv8.2-a+lse+crc+rcpc -mtune=cortex-a76` + inline LSE atomics (ARMv8.2+ only) |
| **Input & Drivers** | `use_usb_hid_poll` | `true` | Minimum USB HID polling interval (`1 ms` FS / `125 us` HS) |
| | `use_extra_drivers` | `true` | Built-in `NTFS3` + Xbox/Nintendo/Logitech/HID gamepad FF drivers |
| **Containers & Fixes** | `droidspaces_mode` | `ntsync` | Droidspaces container support: `ntsync` (with NTSync), `base` (Droidspaces only), or `off` |
| | `cve_2026_43499_patch` | `true` | CVE-2026-43499 / CVE-2026-53163 rtmutex fix chain + 9 curated `6.12.39+` binder/futex/f2fs fixes |
| **Hardening Bypasses** | `disable_init_on_alloc` | `true` | Disable `CONFIG_INIT_ON_ALLOC_DEFAULT_ON` *(reduces security)* |
| | `disable_cpu_mitigations` | `true` | Default `mitigations=off` + `kpti=off` *(reduces security)* |
| | `disable_mem_hardening` | `true` | Disable UBSAN + bypass SLUB freelist/stack-zero/usercopy/KFENCE/KASAN *(reduces security)* |

---

## Flashing & Runtime Notes

1. Confirm the device runs **Android 16 GKI `6.12.38`** (`2025-09` SPL) and back up the stock `boot` image.
2. Flash `Bernkastel-SukiSU-<ver>-6.12.38-AnyKernel3.zip` in a custom recovery or kernel flasher, then reboot.
3. Install the matching SukiSU-Nova manager APK.

### NAP `v0.6.7-fp` Benchmarks & On-Device Telemetry

Held-out 10,000-idle C simulation comparing the fixed-point ARM64 NAP governor against Linux 6.12 `teo` across an 8-state mobile idle table (lower is better for all three metrics):

| Workload | `teo` (Overshoot / Avg Lat / Energy) | `nap` (Overshoot / Avg Lat / Energy) |
| :--- | :---: | :---: |
| 90fps Gaming | `2.9%` / `2.3 us` / `944.9` | `1.7%` / `2.0 us` / `338.9` |
| UI Scroll & Touch | `8.4%` / `41.3 us` / `1009.4` | `3.5%` / `16.8 us` / `151.1` |
| Busy-Correlated Bimodal | `12.0%` / `104.8 us` / `844.6` | `4.8%` / `16.3 us` / `171.1` |
| Audio / HID IRQ Stream | `0.6%` / `0.9 us` / `491.7` | `0.3%` / `0.5 us` / `490.8` |
| Deep Background Sleep | `17.6%` / `429.0 us` / `41.7` | `15.3%` / `210.5 us` / `34.5` |
| Regime Shifts | `5.2%` / `91.5 us` / `92.2` | `4.9%` / `51.4 us` / `50.8` |

Under an adversarial Poisson arrival stream, NAP cuts overshoot from `28.7%` to `4.2%` and average avoidable wakeup latency by `7.3x` (`24.0 us` -> `3.3 us`). On a live **MT6789** (`mtk_lpm` 8-state `WFI`..`s2idle` table), NAP recorded `0.9%` overshoot (`9 permil`), `5.8 us` average avoidable latency, and `25%` short-circuit rate across `9.6M` idle selections.

### Post-Flash Verification Cheatsheet

Run after booting to verify that the compiled kernel stack and runtime governors are active:

```sh
# Kernel banner, CPUIdle, CPUFreq, WQ power-efficient, TCP + qdisc, 64 KB mTHP
su -c 'uname -a; \
  echo "cpuidle: $(cat /sys/devices/system/cpu/cpuidle/current_governor)"; \
  echo "cpufreq: $(cat /sys/devices/system/cpu/cpufreq/policy0/scaling_governor) [$(cat /sys/devices/system/cpu/cpufreq/policy0/scaling_available_governors)]"; \
  echo "wq_pe:   $(cat /sys/module/workqueue/parameters/power_efficient)"; \
  echo "net:     $(sysctl -n net.ipv4.tcp_congestion_control) / $(sysctl -n net.core.default_qdisc)"; \
  echo "mthp64k: $(cat /sys/kernel/mm/transparent_hugepage/hugepages-64kB/enabled)"'

# Active block I/O schedulers (ADIOS default) and ARM64 NEON crypto drivers
su -c 'for q in /sys/block/sd*/queue/scheduler /sys/block/mmcblk*/queue/scheduler; do [ -r "$q" ] && echo "$q: $(cat "$q")"; done; \
  grep -E "^driver[[:space:]]*:[[:space:]]*.*(neonbs|nhpoly1305-neon)" /proc/crypto'

# Confirm SUSFS hides ksu_/susfs_ symbols without breaking core kernel symbols
su -c 'grep -cE " (ksu_|susfs_)" /proc/kallsyms; grep -E " (get_task_mm|generic_handle_irq)$" /proc/kallsyms'
```

### Inspecting & Tuning the NAP CPUIdle Governor
When `cpuidle_governor` is set to `nap` (default), `nap` activates automatically at boot while keeping `teo` and `menu` available for live comparison:

```sh
# Confirm active governor and live neural/controller counters
su -c 'cat /sys/devices/system/cpu/cpuidle/current_governor /sys/devices/system/cpu/nap/version /sys/devices/system/cpu/nap/backend'
su -c 'cat /sys/devices/system/cpu/nap/stats'

# Optional: tighten latency budget (default 4000 ppm; lower = faster wakeup, higher = deeper sleep)
su -c 'echo 2500 > /sys/devices/system/cpu/nap/budget_ppm'

# Switch live between nap and teo at any time
su -c 'echo teo > /sys/devices/system/cpu/cpuidle/current_governor'
su -c 'echo nap > /sys/devices/system/cpu/cpuidle/current_governor'
```

### Switching to the Reflex CPUFreq Governor
On MediaTek devices, vendor init normally selects `sugov_ext` at boot. Because `reflex` is compiled in alongside `sugov_ext`, it can be tested live and reverted at any time:

```sh
# Check available governors
su -c 'cat /sys/devices/system/cpu/cpufreq/policy0/scaling_available_governors'

# Switch all cpufreq policies to reflex
su -c 'for p in /sys/devices/system/cpu/cpufreq/policy*; do echo reflex > "$p/scaling_governor"; done'

# Inspect Reflex tunables (default latency_weight = 1000; lower saves more energy)
su -c 'head -n 1 /sys/devices/system/cpu/cpufreq/reflex/*'
```

> [!NOTE]
> Switching away from vendor `sugov_ext` keeps standard Android `uclamp` hints, thermal frequency caps, and the ARM Energy Model working, while bypassing vendor-private `sugov_ext` hooks (such as direct MediaTek FPSGO governor callbacks). To return to stock behavior immediately, write `sugov_ext` back to `scaling_governor`.

### Recovery & Rollback

If a build fails to boot or causes instability, restore the stock `boot` image immediately:

1. Boot into **fastboot** (or custom recovery) and verify the active slot on A/B devices (`fastboot getvar current-slot`).
2. Flash the previously backed-up stock `boot` image to the active slot (`fastboot flash boot_a stock_boot.img` or `fastboot flash boot_b stock_boot.img`, or `fastboot flash boot stock_boot.img` on A-only devices).
3. Reboot (`fastboot reboot`). Because AnyKernel3 only repacks the `boot` image and leaves `vendor_boot`, `init_boot`, and system partitions untouched, restoring stock `boot` reverts the device completely.

### KMI Preservation Notes
Several stock options intentionally remain unchanged to avoid breaking MODVERSIONS CRCs with stock vendor modules:
- `--lto=none` (on `android16-6.12-2025-09`, `config RUST` depends on `!DEBUG_INFO_BTF || (PAHOLE_HAS_LANG_EXCLUDE && !LTO)`; enabling ThinLTO disables `CONFIG_RUST`, swaps ashmem/binder drivers, and breaks stock vendor module ABI/CFI compatibility).
- `CONFIG_SOFTLOCKUP_DETECTOR=y` (unsetting it disables `CONFIG_GENERIC_IRQ_STAT_SNAPSHOT`, shrinking `struct irqstat` inside `struct irq_desc` and breaking IRQ flow-handler symbol CRCs).
- `CONFIG_CGROUP_PIDS=n` (enabling it alters `struct css_set` / cgroup kABI).
- Memory-hardening bypasses keep `CONFIG_HARDENED_USERCOPY=y`, `CONFIG_KASAN_HW_TAGS=y`, `CONFIG_KFENCE=y`, `CONFIG_SLAB_FREELIST_HARDENED=y`, and `CONFIG_SLAB_FREELIST_RANDOM=y` enabled in Kconfig while bypassing their runtime/private paths.

---

## Credits

- [SukiSU-Nova](https://git.nya.shirkneko.top:20003/shirkneko/SukiSU)
- [SUSFS](https://gitlab.com/simonpunk/susfs4ksu)
- [BORE Scheduler](https://github.com/firelzrd/bore-scheduler), [Reflex CPUFreq](https://github.com/firelzrd/reflex), [NAP CPUIdle](https://github.com/firelzrd/nap) & [ADIOS](https://github.com/firelzrd/adios)
- [WildKernels / AnyKernel3](https://github.com/WildKernels/AnyKernel3) & [LingLuo17/AnyKernel3](https://github.com/LingLuo17/AnyKernel3)
- [CachyOS](https://github.com/CachyOS), [RitzDaCat/experimental-patches](https://github.com/RitzDaCat/experimental-patches), [Droidspaces-OSS](https://github.com/ravindu644/Droidspaces-OSS), [NoMount](https://github.com/maxsteeel/nomount), [Baseband Guard](https://github.com/vc-teahouse/Baseband-guard)

## License

GPL-3.0. See [LICENSE](LICENSE).
