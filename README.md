# Bernkastel

Single-target GitHub Actions build system for an Android 16 GKI 6.12.38 kernel with SukiSU-Nova, packaged as a flashable AnyKernel3 zip.

## Overview

Bernkastel compiles an Android 16 Generic Kernel Image (GKI) from Google's `common-android16-6.12-2025-09` manifest using Kleaf (`--lto=none`, `CONFIG_HZ=1000`, KMI strict mode disabled) and packages the resulting kernel `Image` into a flashable AnyKernel3 archive.

The workflow is contained in a single file (`.github/workflows/build.yml`) triggered via `workflow_dispatch`, with all optional kernel features enabled by default.

## Target

- Android branch: `common-android16-6.12-2025-09`
- Kernel version: `6.12.38`
- OS security patch level: `2025-09`
- Root solution: SukiSU-Nova at HEAD (`builtin` branch when SUSFS is enabled; `main` branch when SUSFS is disabled), paired with the rolling `manager-ci` manager APK

## How to Run the Workflow

1. Open the repository on GitHub and navigate to the **Actions** tab.
2. Select **Build Bernkastel 6.12.38**.
3. Click **Run workflow**.
4. Keep the default inputs for a full build or toggle individual options as needed.
5. Click **Run workflow** and wait for both jobs (`Get manager` and `6.12.38-2025-09`) to complete.
6. Download the generated artifacts from the workflow run summary page.

## Inputs

| Input | Type | Default | Description |
| :--- | :--- | :--- | :--- |
| `version` | string | `-Bernkastel` | Kernel local version suffix; leave empty to use a generated GKI suffix |
| `build_time` | string | `""` | Custom UTC build timestamp (e.g. `Tue Dec 1 08:10:00 UTC 2026`); empty uses the current UTC time |
| `artifact_upload_mode` | choice | `AnyKernel3 only` | `AnyKernel3 only` or `All artifacts` (includes flashable zip and AVB-signed boot images) |
| `enable_susfs` | boolean | `true` | Enable SUSFS using the SukiSU-Nova `builtin` branch and the verified pin in `config/config` |
| `use_bbg` | boolean | `true` | Enable Baseband Guard (BBG) |
| `use_net_enhance` | boolean | `true` | Enable IPSet (max 65534), BBR default TCP congestion control, fq/fq_codel/cake/pie/fq_pie qdiscs, IPv6 NAT, TTL/HL, WireGuard, and CIFS |
| `use_perf_tuning` | boolean | `true` | Enable BFQ, Kyber, mq-deadline, schedutil, fq_codel, cake, and BBR |
| `use_bore` | boolean | `true` | Enable BORE 7.0.0 CPU scheduler with KMI-preserving out-of-line state in KABI slot 8 |
| `use_adios` | boolean | `true` | Enable ADIOS 3.2.0 I/O scheduler with BFQ/mq-deadline defaults (ADIOS is built in, not default) |
| `use_lifo_accept` | boolean | `true` | Enable LIFO wakeup order for `accept()` |
| `use_thp_advise` | boolean | `true` | Set shmem/tmpfs transparent hugepage default to `ADVISE` |
| `use_droidspaces` | boolean | `true` | Enable Droidspaces container support (SYSVIPC, IPC/PID/user namespaces, macvlan, netfilter options) |
| `use_ntsync` | boolean | `true` | Enable NTSync for Droidspaces (requires `use_droidspaces`) |
| `use_nomount` | boolean | `true` | Integrate NoMount kernel support and fetch the latest NoMount metamodule |
| `cve_2026_43499_patch` | boolean | `true` | Apply the CVE-2026-43499 / CVE-2026-53163 rtmutex fix chain |

## Outputs and Artifacts

All workflow artifacts are prefixed with `Bernkastel-`:

- `Bernkastel-SukiSU-<version>-6.12.38-AnyKernel3`:
  - In `AnyKernel3 only` mode, GitHub Actions packages the AnyKernel3 payload directory directly into a flashable zip archive.
  - In `All artifacts` mode, contains `Bernkastel-SukiSU-<version>-6.12.38-AnyKernel3.zip` along with AVB-signed boot images (`Bernkastel-android16-6.12.38-2025-09-boot.img`, `Bernkastel-android16-6.12.38-2025-09-boot-gz.img`, and `Bernkastel-android16-6.12.38-2025-09-boot-lz4.img`).
- `Bernkastel-SukiSU-Nova-Manager-<version>`: Official SukiSU-Nova `manager-ci` APK matching the kernel version.
- `Bernkastel-NoMount-<tag>`: Latest NoMount metamodule (uploaded when `use_nomount` is enabled).
- `Bernkastel-6.12.38-Build-Logs`: Compile logs and runner diagnostics (uploaded only if compilation fails).
- `Bernkastel-6.12.38-Rejects`: Any `.rej` files produced while patching (uploaded only when rejects exist).

## Flashing Instructions

Back up your stock `boot` image and important data before flashing. Confirm that your device runs a GKI `6.12.38` kernel with the `2025-09` OS patch level.

### AnyKernel3 Zip (Recommended)

1. Download the `Bernkastel-SukiSU-<version>-6.12.38-AnyKernel3` artifact from the workflow run.
   - If you used `AnyKernel3 only` mode, the downloaded `.zip` file is directly flashable.
   - If you used `All artifacts` mode, extract the outer archive and use `Bernkastel-SukiSU-<version>-6.12.38-AnyKernel3.zip`.
2. Flash the zip in a custom recovery (such as TWRP or OrangeFox) or through a supported kernel flasher.
3. Reboot to system and install the matching APK from `Bernkastel-SukiSU-Nova-Manager-<version>`.

### Fastboot Boot Image (`All artifacts` mode)

1. Reboot your device into fastboot/bootloader mode.
2. Flash the image matching your device's stock kernel compression format (`boot.img`, `boot-gz.img`, or `boot-lz4.img`):
   ```sh
   fastboot flash boot Bernkastel-android16-6.12.38-2025-09-boot.img
   fastboot reboot
   ```
3. If the device fails to boot, restore your backed-up stock `boot.img` via fastboot.

## Custom Kernel Version Name

The `version` input controls the local version suffix appended to `6.12.38` and defaults to `-Bernkastel`.

- Leading kernel version numbers (such as `6.12.38`) are stripped automatically so the final uname does not duplicate the version prefix.
- Leaving `version` empty generates a standard `-android16-5-g<hash>-ab<id>` suffix instead.
- `scripts/ksu_post_setup.sh` also sets `KSU_BUILD_REF := Bernkastel` so detached CI checkouts report a consistent SukiSU-Nova build label.

## Droidspaces and NTSync Note

Droidspaces container support and NTSync are exposed as two separate boolean inputs in `.github/workflows/build.yml`, both enabled by default:

- `use_droidspaces: true` clones `Droidspaces-OSS`, applies the 6.12 SYSVIPC kABI patch, exports `init_ipc_ns` and `put_ipc_ns`, and enables the required namespace (`CONFIG_IPC_NS`, `CONFIG_PID_NS`, `CONFIG_USER_NS`), networking (`CONFIG_MACVLAN`, netfilter), and `CONFIG_DEVTMPFS` kernel options. `CONFIG_CGROUP_PIDS` is intentionally left disabled to preserve GKI 6.12 kABI compatibility with stock vendor modules.
- `use_ntsync: true` applies the NTSync patches for `android16-6.12` (with local Kconfig/Makefile wiring fallback) and enables `CONFIG_NTSYNC=y` whenever `use_droidspaces` is also `true`.

There is no numeric `678` selector in this repository; enabling both `use_droidspaces` and `use_ntsync` (the default configuration) provides the Droidspaces + NTSync build.

## Credits

- [LingLuo17/AnyKernel3](https://github.com/LingLuo17/AnyKernel3) (upstream repository)
- [SukiSU-Nova](https://git.zako.shirkneko.top:20004/shirkneko/SukiSU)
- [SUSFS](https://gitlab.com/simonpunk/susfs4ksu)
- [BORE Scheduler](https://github.com/firelzrd/bore-scheduler) and [ADIOS I/O Scheduler](https://github.com/firelzrd/adios)
- [CachyOS](https://github.com/CachyOS)
- [Droidspaces-OSS](https://github.com/ravindu644/Droidspaces-OSS)
- [NoMount](https://github.com/maxsteeel/nomount)
- [Baseband Guard](https://github.com/vc-teahouse/Baseband-guard)

## License

This repository is licensed under the GNU General Public License v3.0. See [LICENSE](LICENSE) for the full text.
