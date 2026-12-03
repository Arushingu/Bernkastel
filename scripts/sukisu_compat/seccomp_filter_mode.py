#!/usr/bin/env python3
"""Switch SukiSU-Nova's setresuid seccomp bypass to filter-cache allowlisting.

Replaces disable_seccomp() calls in kernel/hook/lsm_hook.c with targeted
ksu_seccomp_allow_cache(..., __NR_reboot) calls on Linux >= 5.10 and wires
infra/seccomp_cache.c into the kernel aggregate translation unit.
"""

import re
import sys
from pathlib import Path

CACHE_BLOCK = (
    "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 10, 0)\n"
    "        if (current->seccomp.mode == SECCOMP_MODE_FILTER && current->seccomp.filter) {\n"
    "            spin_lock_irq(&current->sighand->siglock);\n"
    "            ksu_seccomp_allow_cache(current->seccomp.filter, __NR_reboot);\n"
    "            spin_unlock_irq(&current->sighand->siglock);\n"
    "        }\n"
    "#else\n"
    "        disable_seccomp();\n"
    "#endif"
)

LSM_RULES = [
    (re.compile(
        r'(if \(likely\(ksu_is_manager_appid_valid\(\)\) && unlikely\(is_uid_manager\(ruid\)\)\) \{\n)'
        r'        disable_seccomp\(\);'),
     2, "SUSFS manager branch"),
    (re.compile(
        r'(if \(ksu_is_allow_uid_for_current\(ruid\)\) \{\n)'
        r'        disable_seccomp\(\);'),
     2, "SUSFS granted-app branch"),
    (re.compile(
        r'(if \(unlikely\(is_uid_manager\(new_uid\)\)\) \{\n)'
        r'        disable_seccomp\(\);'),
     1, "non-SUSFS manager branch"),
    (re.compile(
        r'(if \(ksu_is_allow_uid_for_current\(new_uid\)\) \{\n)'
        r'        disable_seccomp\(\);'),
     1, "non-SUSFS granted-app branch"),
]

KSU_ANCHOR = re.compile(r'(#include "infra/event_queue\.c"\n)')


def patch_lsm(path: Path) -> None:
    text = path.read_text(encoding="utf-8")
    total = 0
    for pattern, expected, name in LSM_RULES:
        text, n = pattern.subn(lambda m: m.group(1) + CACHE_BLOCK, text)
        if n != expected:
            sys.exit(f"::error::lsm_hook.c {name}: {n} matches (expected {expected}); "
                     f"SukiSU-Nova builtin changed")
        total += n
    if '#include "infra/seccomp_cache.h"' not in text:
        text = '#include "infra/seccomp_cache.h"\n\n' + text
    path.write_text(text, encoding="utf-8")
    print(f"lsm_hook.c: rewrote {total} disable_seccomp() call sites")


def patch_ksu(path: Path) -> None:
    text = path.read_text(encoding="utf-8")
    if '#include "infra/seccomp_cache.c"' in text:
        print(f"{path.name}: seccomp_cache.c is already included; skipping")
        return
    text, n = KSU_ANCHOR.subn(
        lambda m: m.group(1) + '#include "infra/seccomp_cache.c"\n', text)
    if n != 1:
        sys.exit(f"::error::{path.name}: infra/event_queue.c anchor not found; "
                 "SukiSU-Nova builtin changed")
    path.write_text(text, encoding="utf-8")
    print(f"{path.name}: included infra/seccomp_cache.c")


def find_aggregate(kdir: Path) -> Path | None:
    for name in ("ksu.c", "ksu_main.c"):
        p = kdir / "kernel" / name
        if p.is_file():
            return p
    return None


def main() -> None:
    if len(sys.argv) != 2:
        sys.exit(f"usage: {sys.argv[0]} <KernelSU directory>")
    kdir = Path(sys.argv[1])
    lsm = kdir / "kernel" / "hook" / "lsm_hook.c"
    ksu = find_aggregate(kdir)
    if not lsm.is_file() or ksu is None:
        sys.exit(f"::error::missing {lsm} or kernel/{{ksu,ksu_main}}.c; "
                 "SukiSU-Nova builtin layout changed")
    patch_lsm(lsm)
    patch_ksu(ksu)


if __name__ == "__main__":
    main()
