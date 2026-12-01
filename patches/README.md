# Optional kernel patches (Android 16 / GKI 6.12.38)

These patches are **enabled by default** and can be turned off with the
matching workflow inputs. They are only applied to
`android16-6.12-2025-09` (6.12.38), the only combination verified with
`patch --dry-run`.

| Patch | Source | SHA256 |
| --- | --- | --- |
| `bore-7.0.1r2-gki-6.12.patch` | BORE 7.0.1r2 (testing) by Masahito S ([firelzrd/bore-scheduler](https://github.com/firelzrd/bore-scheduler), commit `8e1b3d4081e4667513bed5888534295f79d89add`), rebased onto the GKI 6.12.38 KMI-preserving patch | `71b50df778809c00dcfb519f8180c55232ad189ebf1c5add52348a2701305f31` |
| `adios-4.0.0-rc1-6.12.patch` | ADIOS 4.0.0-rc1 (testing) by Masahito S ([firelzrd/adios](https://github.com/firelzrd/adios), commit `8e7feddde8a3bc5206f6592eaa16908be59bed68`) | `c72116060d45c17fcf187c312f6f65611821a72726835a7afe4daf30f0d6e134` |
| `io-sched-defaults-6.12.patch` | Adapted from CachyOS commit `9797ab73854b6019085cd43706cf985ad7cd8b36` (`CACHY: Use BFQ for SQ devices and mq-deadline for MQ devices`) | `a557cbf4172014f396f7a660aa2547a052700ddf2c1417a93e9c2a945b340f2b` |
| `lifo-accept-6.12.patch` | Arjan van de Ven's `do accept() in LIFO order for cache efficiency` patch from [clearlinux-pkgs/linux-current](https://github.com/clearlinux-pkgs/linux-current) | `214e27301bd9e9ab24ae4da5bebe405fa25ca5f77c764e0d1dce92571c53cd5e` |
| `thp-shmem-advise-6.12.patch` | Local one-line default change plus tmpfs inheritance, based on the 6.12 `mm/shmem.c` policy | `ad5d876edd34d598e9159e340e0fb40cd2091881b7e6fe3da7a5e1b25deedbb8` |
| `low-latency-tweaks-6.12.patch` | KMI-safe low-latency hunks from [CachyOS/kernel-patches](https://github.com/CachyOS/kernel-patches) `6.12/0003-cachy.patch` (commit `026ccdcaf2af0f047da915693438a7a95ccda4ee`): ZRAM `page_cluster=0`, `compaction_proactiveness=0`, `watermark_boost_factor=0`, async RCU `evdev` client reclaim, and `dm-crypt` workqueue bypass | `2f0cdd8cb560a405eb652787b4fb8cc16d3367e6aac48e607e4cddef034b5a23` |
| `cc-optimize-o3-6.12.patch` | `-O3` / `-Copt-level=3` Kconfig and Makefile option adapted from [CachyOS/kernel-patches](https://github.com/CachyOS/kernel-patches) `6.12/0003-cachy.patch` (commit `026ccdcaf2af0f047da915693438a7a95ccda4ee`), without GCC-only flags | `b95ac6a22443242e01fdbb3899f8cadd5e8a62139fa5e9551e8f96e69f3e8244` |
| `zstd-1.5.6-6.12.patch` | Kernel `lib/zstd` 1.5.6 update from [CachyOS/kernel-patches](https://github.com/CachyOS/kernel-patches) `6.12/0007-zstd.patch` (commit `026ccdcaf2af0f047da915693438a7a95ccda4ee`) | `d1659eb3e4370a9eef0f79ced5761163d625f4946d47f4294a3be67823416793` |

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
  `use_adios_default` is on (`CONFIG_MQ_IOSCHED_DEFAULT_ADIOS=y`). When
  `use_adios_default` is off, `io-sched-defaults-6.12.patch` falls back to
  BFQ for single-queue devices and mq-deadline for multi-queue devices.
- `low-latency-tweaks-6.12.patch` modifies only internal/private symbols
  and sysctl defaults (`page_cluster`, `compaction_proactiveness`,
  `watermark_boost_factor`, private `struct evdev_client`, and `dm-crypt`
  workqueue flags) without altering GKI KMI-exported structs.
- `zstd-1.5.6-6.12.patch` updates `lib/zstd` from 1.5.2 to 1.5.6 while
  leaving all KMI-exported `zstd_*` wrappers and opaque context pointer
  signatures intact.
- LIFO accept() changes the wait queue order for TCP/TCP-like listeners.
- THP ADVISE only becomes effective for shmem/tmpfs mappings that explicitly
  call `madvise(MADV_HUGEPAGE)`; the global GKI THP mode is already MADVISE.
