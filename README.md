# Bernkastel

Personal GitHub Actions workflow for building an Android 16 GKI `6.12.38` (`android16-6.12-2025-09`) kernel with SukiSU-Nova.

> [!CAUTION]
> **Use at your own risk.** This repo exists for personal use. Flashing a custom kernel can bootloop, corrupt data, or brick your device. Always back up your stock `boot` image before flashing. I am **not responsible** if this kernel bricks, damages, or breaks your Android device in any way.

## What's in it

- **Base:** Google ACK `common-android16-6.12-2025-09` (`6.12.38`, `arm64`, `HZ=1000`, `--lto=none`, `-O3`, `init_on_alloc` off by default)
- **Root & hiding:** SukiSU-Nova HEAD (`builtin` branch when SUSFS is on, `main` when off), SUSFS (`gki-android16-6.12-dev` HEAD), Baseband Guard (BBG), NoMount
- **Schedulers & patches (testing):**
  - BORE `7.0.1r2` CPU scheduler (state relocated to KABI slot 8 to keep GKI kABI intact)
  - ADIOS `4.0.0-rc1` I/O scheduler (default MQ scheduler; BFQ/mq-deadline fallback when `use_adios_default` is off)
  - LIFO `accept()` wakeup order, shmem/tmpfs THP `ADVISE` default, ZRAM `lz4` default
  - KMI-safe CachyOS low-latency tweaks (`page_cluster=0`, `compaction_proactiveness=0`, `watermark_boost_factor=0`, async RCU `evdev` reclaim, `dm-crypt` workqueue bypass) and `lib/zstd` `1.5.6`
  - CVE-2026-43499 / CVE-2026-53163 rtmutex fix chain
- **Containers & networking:** Droidspaces (`SYSVIPC`, `IPC_NS`, `PID_NS`, `USER_NS`, `MACVLAN`, `DEVTMPFS`, netfilter/IPSet; `CONFIG_CGROUP_PIDS` stays off to avoid breaking GKI 6.12 kABI), NTSync, BBR + `fq` default qdisc, `fq_codel`/`cake`/`pie`/`fq_pie`, IPv6 NAT, WireGuard, CIFS

Details and checksums for the vendored patches live in [patches/README.md](patches/README.md).

## Building

Everything runs from [`.github/workflows/build.yml`](.github/workflows/build.yml) via manual trigger:

1. Go to **Actions** -> **Build Bernkastel 6.12.38** -> **Run workflow**.
2. Adjust toggles if needed (defaults enable the full patch stack):
   - `version`: local version suffix (default `-Bernkastel`; empty generates a standard GKI suffix).
   - `build_time`: optional UTC timestamp (e.g. `Tue Dec 1 08:10:00 UTC 2026`).
   - `artifact_upload_mode`: `AnyKernel3 only` (default) or `All artifacts` (adds AVB-signed `boot.img`, `boot-gz.img`, `boot-lz4.img`).
   - `publish_release`: set `true` to also publish the zip, manager APK, NoMount zip, and boot images to [Releases](https://github.com/Arushingu/Bernkastel/releases) (default `false`).
   - Feature toggles: `enable_susfs`, `use_bbg`, `use_net_enhance`, `use_perf_tuning`, `use_bore`, `use_adios`, `use_adios_default`, `use_lifo_accept`, `use_thp_advise`, `use_low_latency_tweaks`, `use_zstd_update`, `use_o3`, `disable_init_on_alloc`, `use_droidspaces`, `use_ntsync`, `use_nomount`, `cve_2026_43499_patch`.

## Flashing

Make sure your device actually runs GKI `6.12.38` (`2025-09` SPL) and that you have a stock `boot` backup ready.

- **AnyKernel3 zip:** Flash `Bernkastel-SukiSU-<ver>-6.12.38-AnyKernel3.zip` in a custom recovery or kernel flasher, reboot, then install the matching SukiSU-Nova manager APK.
- **Boot image (`All artifacts` mode):** Flash the image matching your device's kernel compression format:
  ```sh
  fastboot flash boot Bernkastel-android16-6.12.38-2025-09-boot.img
  fastboot reboot
  ```

## Credits

- [SukiSU-Nova](https://git.zako.shirkneko.top:20004/shirkneko/SukiSU)
- [SUSFS](https://gitlab.com/simonpunk/susfs4ksu)
- [BORE Scheduler](https://github.com/firelzrd/bore-scheduler) & [ADIOS](https://github.com/firelzrd/adios)
- [WildKernels / AnyKernel3](https://github.com/WildKernels/AnyKernel3) & [LingLuo17/AnyKernel3](https://github.com/LingLuo17/AnyKernel3)
- [CachyOS](https://github.com/CachyOS), [Droidspaces-OSS](https://github.com/ravindu644/Droidspaces-OSS), [NoMount](https://github.com/maxsteeel/nomount), [Baseband Guard](https://github.com/vc-teahouse/Baseband-guard)

## License

GPL-3.0. See [LICENSE](LICENSE).
