# Optional kernel patches (Android 16 / GKI 6.12.38)

These patches are enabled by default where noted below and can be turned
off with the matching workflow inputs (`kcompressd-gki-6.12.patch` is
experimental and disabled by default). They are only applied to
`android16-6.12-2025-09` (6.12.38), the only combination verified with
`patch --dry-run`.

| Patch | Source | SHA256 |
| --- | --- | --- |
| `bore-7.0.4-gki-6.12.patch` | BORE 7.0.4 (stable) by Masahito S ([firelzrd/bore-scheduler](https://github.com/firelzrd/bore-scheduler), commit `19cfa07068e359e7c0b00fd12b1738f1416a0e5d`), rebased onto the GKI 6.12.38 KMI-preserving patch | `612a70bee94dc99081b1c831e32464d475a45c0d665730a60110a252249ca8eb` |
| `adios-4.0.0-rc1-6.12.patch` | ADIOS 4.0.0-rc1 (testing) by Masahito S ([firelzrd/adios](https://github.com/firelzrd/adios), commit `8e7feddde8a3bc5206f6592eaa16908be59bed68`) | `c72116060d45c17fcf187c312f6f65611821a72726835a7afe4daf30f0d6e134` |
| `adios-disable-wbt-6.12.patch` | Local companion patch for `block/adios.c`: sets `ELEVATOR_FLAG_DISABLE_WBT` and toggles `wbt_disable_default()`/`wbt_enable_default()` on attach/detach (matching BFQ) so GKI `blk-wbt` does not double-throttle writes under ADIOS | `d8f379df8ac70ffbdc3509067def1963e7db70b5fb6e5afb27674d37ba1f3b85` |
| `io-sched-defaults-6.12.patch` | Adapted from CachyOS commit `9797ab73854b6019085cd43706cf985ad7cd8b36` (`CACHY: Use BFQ for SQ devices and mq-deadline for MQ devices`) | `a557cbf4172014f396f7a660aa2547a052700ddf2c1417a93e9c2a945b340f2b` |
| `lifo-accept-6.12.patch` | Arjan van de Ven's `do accept() in LIFO order for cache efficiency` patch from [clearlinux-pkgs/linux-current](https://github.com/clearlinux-pkgs/linux-current) | `214e27301bd9e9ab24ae4da5bebe405fa25ca5f77c764e0d1dce92571c53cd5e` |
| `thp-shmem-advise-6.12.patch` | Local one-line default change plus tmpfs inheritance, based on the 6.12 `mm/shmem.c` policy | `ad5d876edd34d598e9159e340e0fb40cd2091881b7e6fe3da7a5e1b25deedbb8` |
| `low-latency-tweaks-6.12.patch` | KMI-safe low-latency hunks from [CachyOS/kernel-patches](https://github.com/CachyOS/kernel-patches) `6.12/0003-cachy.patch` (commit `026ccdcaf2af0f047da915693438a7a95ccda4ee`): ZRAM `page_cluster=0`, `compaction_proactiveness=0`, `watermark_boost_factor=0`, `watermark_scale_factor=50` (local default adjustment), async RCU `evdev` client reclaim, and `dm-crypt` workqueue bypass | `f4280d9438c255286213532c929368b38386adc4be000c9c30dc604e1987fd2f` |
| `zstd-1.5.6-6.12.patch` | Kernel `lib/zstd` 1.5.6 update from [CachyOS/kernel-patches](https://github.com/CachyOS/kernel-patches) `6.12/0007-zstd.patch` (commit `026ccdcaf2af0f047da915693438a7a95ccda4ee`) | `d1659eb3e4370a9eef0f79ced5761163d625f4946d47f4294a3be67823416793` |
| `cpu-mitigations-off-6.12.patch` | Local patch defaulting `cpu_mitigations` to `CPU_MITIGATIONS_OFF` and checking `cpu_mitigations_off()` before the KASLR KPTI fallback (`mitigations=off` + `kpti=off` default; **reduces CPU side-channel security**) | `52476112cdb3f5cd58f29b64b0039eae8bc5725bbc1f1f0d95c7572e64fe3aab` |
| `mem-hardening-bypass-6.12.patch` | Local KMI-safe bypass defaulting `hardened_usercopy` (`enable_checks=false`) and `KASAN_HW_TAGS` (`KASAN_ARG_OFF`) to off and bypassing `SLAB_FREELIST_HARDENED` and `SLAB_FREELIST_RANDOM` in `mm/slub.c` without changing `struct kmem_cache` or exported symbols (**reduces kernel memory security**) | `8186bdd17e5e2728fc487050036dc59f806283ff449cd0c7348e84c2a36ab667` |
| `cpu-opt-mt6789-6.12.patch` | Local `arch/arm64/Makefile` and `arch/arm64/include/asm/lse.h` tuning for MT6789 Cortex-A76/A55 (`-march=armv8.2-a+lse+crc+rcpc -mtune=cortex-a76` plus unconditional inline LSE atomics; requires ARMv8.2-A CPUs with LSE, CRC32, and LRCPC) | `2003a12ed740071c588e7371efc71dd3f4d3af166e1e2ceb820dca68647ae6f1` |
| `mthp-64k-default-6.12.patch` | Local `mm/huge_memory.c` default enabling 64 KB anonymous mTHP (`always`) on 4 KB-page ARM64 (`ARM64_CONTPTE`) while keeping 2 MB THP on `inherit` (`madvise`) | `165c09599b7e101cc7a35c59ac02a16f79b6b94e52d7e6d58dc92d442fea54a8` |
| `cpuidle-teo-default-6.12.patch` | Local `drivers/cpuidle/governors/teo.c` rating bump (`19` -> `21`) so TEO stays preferred over `menu` (`20`) as secondary fallback or when `cpuidle_governor=teo` | `67d4f2df3d3f3a0cc19a5e0ba111953f15962262994e41ae0e5087f7863d6b2c` |
| `cpuidle-nap-arm64-6.12.patch` | Local clean-room ARM64 pure-integer fixed-point (Q4.12 / Q16, UBSAN-clean) implementation of the survival-distribution NAP (`v0.6.7-fp`) cpuidle governor architecture (`drivers/cpuidle/governors/nap/`, `rating = 25`), with rejection-aware fast step-down + per-state backoff (`2 ms..512 ms`) for MediaTek `mtk_lpm`, tied DT residency separation, `s2idle` sentinel filtering, zero FPU/SIMD, zero KMI impact | `ebc89e06352c8ad34476c3c84c77395e6eaf0e0ebf1ef51af9a819612e3f45d6` |
| `cpufreq-reflex-0.4.0-6.12.patch` | Reflex `v0.4.0` built-in CPUFreq governor by Masahito S ([firelzrd/reflex](https://github.com/firelzrd/reflex), commit `f0a6678e5ffa0a03040071008ff03ad7eff3170c`), adapted as built-in (`bool`) without modular `EXPORT_SYMBOL_GPL` changes for GKI 6.12 KMI safety | `e7b410cb09b7ff8776091065fe24247a535591e8259e2ce74d185c89526481fb` |
| `usb-hid-min-poll-6.12.patch` | USB core minimum HID polling interval patch from [RitzDaCat/experimental-patches](https://github.com/RitzDaCat/experimental-patches) (commit `0e74373ee9c12d4931d8f8807093ad3afe61241b`, `0001-usb-core-service-HID-interrupt-endpoints-at-the-shor.patch`), rebased cleanly onto ACK 6.12.38 | `a0c78e601dd4538d23255a4f1d1410b2e7c596b18c2cc3d09e5c40d03ac4de6d` |
| `bbrv3-gki-6.12.patch` | KMI-preserving Google BBRv3 (`bbr3`) port adapted from [WildKernels/GKI_KernelSU_SUSFS](https://github.com/WildKernels/GKI_KernelSU_SUSFS) (`feat/bbrv3`, commit `dd16d6fdbb1f`) with `GFP_ATOMIC` init, OOM NULL guards, `resolve_btfids` kfunc deduplication, and `CONFIG_DEFAULT_BBR3` Kconfig support | `465fa05efaa7eb08b8cba80052e52edd2a9791b48538f7fde4dfa1b132e6f1f4` |
| `tcp-low-latency-6.12.patch` | Local `net/ipv4/tcp_ipv4.c` and `net/core/hotdata.c` defaults: `tcp_notsent_lowat=16384`, `tcp_slow_start_after_idle=0`, `tcp_fastopen=3`, and `netdev_max_backlog=4096` | `acaae2261b5b66262aac904e77afb9f86db465a837dd709c91dbb7faf6fec642` |
| `vm-sched-low-latency-6.12.patch` | Local KMI-safe VM, VFS, and scheduler defaults: THP `defrag=defer+madvise`, MGLRU `lru_gen_min_ttl=HZ` (1000 ms), `dirty_background_ratio=5`, `dirty_ratio=10`, `dirty_writeback_interval=10s`, `vfs_cache_pressure=50`, and `sysctl_sched_migration_cost=300us` | `e5b5aa7d949f5609a581d95e614572ced59eb338b42f751b6f9f48a21ab8ca06` |
| `le9uo-gki-6.12.patch` | `le9uo` (le9 Unofficial) `1.14a` by Masahito S (commit `fcf6d9347f74b497a564b9388b0166328b49ddee`, `linux6.12.3-le9uo-1.14a`), adapted to ACK 6.12.38 with the `1.15` MGLRU `get_type_to_scan(lruvec, sc, swappiness)` integration (`84bdf40af002d9be93f0451f213021a830d6b48e`); runtime opt-in working set protection (`vm.workingset_protection=0` default; ratio defaults `vm.anon_min_ratio=1`, `vm.clean_low_ratio=15`, `vm.clean_min_ratio=4`) | `b08d37c14853972534bf0ce7f66bf6746ec4a81d83ea5fa2b1c4556614318afc` |
| `kcompressd-gki-6.12.patch` | KMI-safe refactor of `kcompressd-unofficial` `0.5` by Masahito S (commit `e4d131aaa669b78184ef919136b27a618896299b`, `linux6.12.44-kcompressd-unofficial-0.5`, forked from MediaTek Kcompressd by Qun-Wei Lin), moving per-node state out of `struct pglist_data` into private `mm/page_io.c` state with fixed worker lifecycle and `vm.kcompressd` sysctl (`24` default, `0` disables, max `256`) | `f5b3e0228c200dfca5a9d4f3244610dc9758b2f980900309293e8c0fab48a32e` |
| `arm64-crc32-pmull-6.12.patch` | Backport of Linux 6.13's 4-way interleaved ARM64 PMULL CRC-32/CRC-32C implementation by Ard Biesheuvel (`arch/arm64/lib/crc32.S`, `crc32-glue.c`, `Makefile`) with 6.12 early-boot FPSIMD guards | `f4141c6b5de1a530b7bb3358070ed6845515a281513bef565a2e4b0fe5918be9` |
| `stable-fixes-6.12.patch` | Curated backport of 9 KMI-safe Linux `6.12.y` (post-`6.12.38`) `.c`-only fixes covering Binder `TF_UPDATE_TXN` cleanup/fd leaks (`60a9f7323ae7`, `7fd609fb0e9d`), Futex requeue-PI/robust/syscall UAF and race fixes (`a170b9c0dde8`, `3b4222494489`, `7475dfad10a0`, `027145ace09f`, `925628656b73`, `244f301759fd`), and F2FS compressed-cluster truncate/writeback race (`305021c93f44`) | `11cc931a2856dafc16d099877a649d3f4eb236ef8b36a86649246b0e513d7287` |

## Notes

- BORE modifies EEVDF/fair scheduling. It does **not** replace the vendor
  EAS/energy model or cpufreq governor. The workflow input can disable it if
  wakeup/preemption behaviour needs to stay stock.
- The vendored BORE patch keeps `task_struct`'s byte layout by reusing KABI
  reserves, but genksyms still sees the new `struct bore_ctx` type and
  changes the `module_layout` CRC, which bootloops stock-vendor devices.
  `scripts/bore_kabi/` relocates the state to a pointer in KABI slot 8 via
  `ANDROID_KABI_USE()` (invisible to genksyms) and adds alloc/free/NULL
  hooks. This follows the fix on WildKernels/GKI_KernelSU_SUSFS `bore`
  branch (commit `06488106d8ae16ba1c1303f746e6728a51d58be1`).
- ADIOS is compiled in and enabled as the default MQ I/O scheduler when
  `adios_mode=adios` (`CONFIG_MQ_IOSCHED_DEFAULT_ADIOS=y`). When
  `adios_mode=fallback`, `io-sched-defaults-6.12.patch` falls back to BFQ
  for single-queue devices and mq-deadline for multi-queue devices, and
  `adios_mode=off` skips ADIOS.
- `low-latency-tweaks-6.12.patch` modifies only internal/private symbols
  and sysctl defaults (`page_cluster`, `compaction_proactiveness`,
  `watermark_boost_factor`, `watermark_scale_factor`, private
  `struct evdev_client`, and `dm-crypt` workqueue flags) without altering
  GKI KMI-exported structs. Raising `watermark_scale_factor` from `10` to
  `50` widens the kswapd watermarks to start background reclaim earlier
  and reduce direct-reclaim latency; `watermark_boost_factor=0` disables
  burst reclaim boosts.
- `zstd-1.5.6-6.12.patch` updates `lib/zstd` from 1.5.2 to 1.5.6 while
  leaving all KMI-exported `zstd_*` wrappers and opaque context pointer
  signatures intact.
- LIFO accept() changes the wait queue order for TCP/TCP-like listeners.
- THP ADVISE only becomes effective for shmem/tmpfs mappings that explicitly
  call `madvise(MADV_HUGEPAGE)`; the global GKI THP mode is already MADVISE.
- `cpu-mitigations-off-6.12.patch` defaults Spectre v2, Spectre v4 (SSBD),
  Spectre-BHB, and KPTI to off while leaving all Kconfig options and KMI
  symbols intact. **Security trade-off:** this removes hardware side-channel
  isolation; disable `disable_cpu_mitigations` (or pass `mitigations=auto`
  on the command line) if side-channel protection is required.
- `mem-hardening-bypass-6.12.patch` bypasses `HARDENED_USERCOPY` and
  `KASAN_HW_TAGS` via their runtime boot defaults and skips
  `SLAB_FREELIST_HARDENED` pointer obfuscation, double-free `BUG_ON`,
  `cache_from_obj()` lookups, and `SLAB_FREELIST_RANDOM` freelist
  shuffling in private `mm/slub.c` helpers rather than changing Kconfig,
  keeping `struct kmem_cache` (including `random` and `random_seq`),
  `__check_object_size`, and `kasan_flag_enabled` KMI-compatible with
  vendor modules. When paired with `CONFIG_UBSAN=n`,
  `CONFIG_INIT_STACK_NONE=y`, `CONFIG_KFENCE_SAMPLE_INTERVAL=0`, and
  `CONFIG_SLAB_MERGE_DEFAULT=y` (`disable_mem_hardening`), **security
  trade-off:** kernel UBSAN checks are removed, SLUB freelist pointers are
  no longer obfuscated or randomized, uninitialized stack variables are no
  longer auto-zeroed, usercopy bounds checks and KFENCE sampling are
  bypassed, and compatible slab caches are merged.
- `cpu-opt-mt6789-6.12.patch` emits ARMv8.2-A instructions (`+lse+crc+rcpc`)
  tuned for Cortex-A76, matching the common ISA of MT6789 (Cortex-A76 +
  Cortex-A55), and overrides `__lse_ll_sc_body()` and
  `ARM64_LSE_ATOMIC_INSN()` in `arch/arm64/include/asm/lse.h` (keeping
  `!defined(BUILD_FIPS140_KO)` intact) to emit hardware LSE atomics
  unconditionally without dual LL/SC branches or runtime `ALTERNATIVE`
  patching. This shrinks kernel `.text` and improves L1I cache density
  without affecting GKI KMI symbols. Disable `use_mt6789_cpu_opt` when
  building for older ARMv8.0-only hardware.
- `mthp-64k-default-6.12.patch` enables 64 KB anonymous mTHP via ARM64
  contiguous PTEs (`CONFIG_ARM64_CONTPTE`) for 16x TLB reach without 2 MB
  THP bloat; it can be adjusted at runtime through
  `/sys/kernel/mm/transparent_hugepage/hugepages-64kB/enabled`.
- `cpuidle-teo-default-6.12.patch` bumps `teo` above `menu` (`21` vs `20`)
  so TEO serves as the default when `cpuidle_governor=teo` and as the
  secondary fallback beneath `nap` (`25`).
- `cpuidle-nap-arm64-6.12.patch` implements a pure-integer fixed-point
  (Q4.12 weights, Q16 probabilities, UBSAN-clean) survival-distribution NAP
  cpuidle governor (`v0.6.7-fp`, `rating = 25`) without any FPU or NEON
  usage, avoiding ARM64's `may_use_simd()` restriction under
  `irqs_disabled()` in `do_idle()`. It uses 11 features (7 time features
  with 16-knot piecewise-linear octave embeddings plus 4 dense signals),
  pretrained mobile prior weights (~4.3 KB/CPU), `O(bins + states)` exact
  `E + lambda * L` integration via recursive break-even entry energies,
  a per-CPU `budget_ppm` controller, and deferred masked cross-entropy
  SGD. For MediaTek `mtk_lpm` (where active-display deep states reject
  99-100% of entries and return `< 0`, skipping `reflect()`), `v0.6.7-fp`
  tracks per-CPU, per-state exponential rejection backoff (`2 ms..512 ms`)
  and takes an `O(states)` fast step-down without re-running the MLP,
  clearing cooldown for `1..entered` as soon as a deeper state succeeds.
  It also evaluates avoidable latency, overshoots, and `state_entries`
  against the actual entered state in `reflect()`, separates tied DT
  deep-idle residencies via `max(res_ns, 3 * exit_latency_ns)`, skips
  suspend-only `s2idle` sentinels (`>= 3600 s`), and reports overshoot
  and latency stats over completed idles (`selects - rejected`). Live
  telemetry and tunables live under `/sys/devices/system/cpu/nap/`.
- `cpufreq-reflex-0.4.0-6.12.patch` adds Masahito S's Reflex `v0.4.0`
  governor as a built-in (`bool`) option alongside `schedutil` and vendor
  governors (`sugov_ext`). Making it built-in removes the need for new
  `EXPORT_SYMBOL_GPL` entries across core kernel files (including
  `kernel/sched/cpufreq.c`, which already exports
  `cpufreq_this_cpu_can_update` on ACK 6.12) and leaves all kernel structs
  untouched. It reads the ARM Energy Model when registered and falls back
  to a cube-law model otherwise.
- `usb-hid-min-poll-6.12.patch` sets `endpoint->desc.bInterval = 1` on
  `USB_CLASS_HID` interrupt endpoints during descriptor parsing in
  `drivers/usb/core/config.c` (`1 ms` / 1000 Hz at Low/Full-Speed,
  `125 us` / 8000 Hz at High/SuperSpeed). Patch 2 of the upstream series is
  omitted so `include/linux/hid.h` and `usbhid.mousepoll`/`kbpoll`/`jspoll`
  parameters remain intact. Disable `use_usb_hid_poll` if a quirky
  low-speed USB HID device or crowded hub misbehaves at 1 ms polling.
- `bbrv3-gki-6.12.patch` registers Google BBRv3 as `"bbr3"` alongside
  in-tree BBR v1 (`"bbr"`) without touching any shared kernel header or
  struct (`ICSK_CA_PRIV_SIZE` stays 104 bytes; `struct bbr` is
  heap-allocated with `GFP_ATOMIC` and stored as a pointer in
  `inet_csk_ca(sk)`). Unlike the raw upstream `feat/bbrv3` 6.12 patch, it
  fixes softirq allocation (`GFP_ATOMIC`), removes the colliding BTF kfunc
  set that breaks `resolve_btfids` when built alongside `tcp_bbr.c`, adds
  OOM NULL guards in all callbacks, and exposes `CONFIG_DEFAULT_BBR3`.
- `tcp-low-latency-6.12.patch` and `vm-sched-low-latency-6.12.patch` only
  change internal sysctl/flag initializers (zero KMI impact); all values
  remain adjustable at runtime via `sysctl` or `/sys/kernel/mm/`.
  `dirty_ratio=10` throttles writers before large dirty page bursts can
  stall UFS, keeping a 5% gap above `dirty_background_ratio=5`.
- `le9uo-gki-6.12.patch` ports `le9uo` 1.14a's `scan_control`-local working
  set protection to ACK 6.12.38: it adds new Kconfig ratio defaults
  (`CONFIG_ANON_MIN_RATIO=1`, `CONFIG_CLEAN_LOW_RATIO=15`,
  `CONFIG_CLEAN_MIN_RATIO=4`), registers `vm.workingset_protection`,
  `vm.anon_min_ratio`, `vm.clean_low_ratio`, and `vm.clean_min_ratio`,
  applies the non-MGLRU `get_scan_count()`/`shrink_folio_list()` checks, and
  integrates the 1.15 MGLRU `get_type_to_scan(lruvec, sc, swappiness)` type
  selection while preserving forced `LRU_GEN_FILE` at `swappiness == 0`
  before protection overrides. `vm.workingset_protection` defaults to `0`
  (runtime opt-in, conservative ratios if enabled) so no Android OOM/freeze
  behavior changes until explicitly enabled. It touches only private
  `scan_control`, sysctl/Kconfig plumbing, and documentation (zero KMI or
  exported-symbol changes).
- `kcompressd-gki-6.12.patch` refactors `kcompressd-unofficial` 0.5 to avoid
  adding fields to `struct pglist_data` or including `linux/kfifo.h` from
  `mmzone.h`: per-node waitqueue/task/kfifo/spinlock state lives in a private
  `kcompressd_nodes[MAX_NUMNODES]` array in `mm/page_io.c` (fifo capacity
  `KCOMPRESS_FIFO_SIZE=256` entries). Only `current_is_kswapd()` can queue
  anonymous swapcache folios when zswap is enabled or the swap device has
  `SWP_SYNCHRONOUS_IO`; a full fifo swaps out the head synchronously, the
  worker drains before exiting, `kcompressd_stop()` clears the task under the
  node lock before `kthread_stop()` and frees the fifo only after the thread
  stops, and `vm.kcompressd` (`24` default, `0` disables, `0..256` range)
  controls the queue limit. The patch is experimental and disabled in the
  workflow by default (`use_kcompressd: false`); it changes no exported
  structs or symbol CRCs.
- `adios-disable-wbt-6.12.patch` mirrors `block/bfq-iosched.c` so default
  writeback throttling (`wbt_lat_usec`) turns off automatically while ADIOS
  is attached and re-enables if a block device switches back to `none` or
  `mq-deadline`.
- `arm64-crc32-pmull-6.12.patch` keeps the exact exported `crc32_le`,
  `__crc32c_le`, and `crc32_be` symbols in `lib/crc32.c` untouched and
  dispatches to the 4-way PMULL path only when `len >= 1024`,
  `system_capabilities_finalized()`, `system_supports_fpsimd()`,
  `cpu_have_named_feature(PMULL)`, and `crypto_simd_usable()` all hold.
- `stable-fixes-6.12.patch` backports 9 upstream `linux-6.12.y` fixes
  missing from ACK `android16-6.12-2025-09` (`6.12.38`), gated under
  `cve_2026_43499_patch`. Every hunk modifies internal `.c` paths only
  (zero header or struct-layout changes, preserving GKI 6.12 KMI).
  Fixes already merged into ACK `2025-09` (such as
  `binder_thread_release()` UAF, `binder_free_transaction()` UAF /
  CVE-2026-64468, and the requeue-PI early-wakeup lockup) and fixes that
  alter public structs (such as `mm_types.h`) are intentionally excluded.
