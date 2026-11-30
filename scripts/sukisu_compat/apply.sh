#!/usr/bin/env bash

set -eo pipefail

KSU_DIR="${1:-KernelSU}"

fail() {
  echo "::error::$1"
  exit 1
}

[ -d "$KSU_DIR" ] || fail "KernelSU directory not found: $KSU_DIR"

COMPAT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

LSM_FILE="$KSU_DIR/kernel/hook/lsm_hook.c"
if [ -f "$LSM_FILE" ] && grep -q 'security_add_hooks(ksu_hooks, ARRAY_SIZE(ksu_hooks), "ksu");' "$LSM_FILE"; then
  if grep -q 'ksu_lsm_id' "$LSM_FILE"; then
    echo "lsm_hook.c already uses struct lsm_id; skipping"
  else
    echo "Applying the lsm_id compatibility patch..."
    patch -p1 --forward -d "$KSU_DIR" < "$COMPAT_DIR/sukisu-lsm-id-6.8.patch" \
      || fail "Failed to apply the lsm_id compatibility patch (SukiSU-Nova layout changed)"
    grep -q 'struct lsm_id ksu_lsm_id' "$LSM_FILE" \
      || fail "lsm_id compatibility patch verification failed"
    echo "lsm_hook.c: registered with struct lsm_id"
  fi
else
  echo "lsm_hook.c is missing or already compatible; skipping lsm_id patch"
fi

if [ -f "$LSM_FILE" ] && grep -q 'handle_zygote_setresuid' "$LSM_FILE"; then
  if grep -q 'ksu_seccomp_allow_cache' "$LSM_FILE"; then
    echo "lsm_hook.c already uses the seccomp filter mode; skipping"
  else
    echo "Applying the seccomp filter-mode patch..."
    [ -d "$KSU_DIR/kernel/infra" ] || fail "$KSU_DIR/kernel/infra is missing; SukiSU-Nova builtin layout changed"
    cp "$COMPAT_DIR/seccomp_cache.h" "$KSU_DIR/kernel/infra/seccomp_cache.h" \
      || fail "Failed to install seccomp_cache.h"
    cp "$COMPAT_DIR/seccomp_cache.c" "$KSU_DIR/kernel/infra/seccomp_cache.c" \
      || fail "Failed to install seccomp_cache.c"
    python3 "$COMPAT_DIR/seccomp_filter_mode.py" "$KSU_DIR" \
      || fail "Failed to apply the seccomp filter-mode patch (SukiSU-Nova layout changed)"
    grep -q 'ksu_seccomp_allow_cache' "$LSM_FILE" \
      || fail "seccomp filter-mode verification failed (lsm_hook.c)"
    KSU_AGG=""
    for cand in kernel/ksu.c kernel/ksu_main.c; do
      if [ -f "$KSU_DIR/$cand" ]; then
        KSU_AGG="$KSU_DIR/$cand"
        break
      fi
    done
    if [ -z "$KSU_AGG" ] || ! grep -q '#include "infra/seccomp_cache.c"' "$KSU_AGG"; then
      fail "seccomp filter-mode verification failed (ksu.c/ksu_main.c)"
    fi
    grep -q '#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 10, 0)' "$KSU_DIR/kernel/infra/seccomp_cache.c" \
      || fail "seccomp_cache.c version guard verification failed"
    echo "Seccomp filter mode enabled"
  fi
else
  echo "lsm_hook.c has no builtin setresuid path; skipping seccomp filter mode"
fi

if grep -rqF '/* fall through */' "$KSU_DIR/kernel" 2>/dev/null; then
  echo "Replacing comment-style fall-through annotations..."
  python3 - "$KSU_DIR" <<'PYEOF'
import pathlib
import sys

root = pathlib.Path(sys.argv[1]) / "kernel"
for path in sorted(root.rglob("*.c")):
    text = path.read_text(encoding="utf-8", errors="surrogateescape")
    if "/* fall through */" not in text:
        continue
    path.write_text(
        text.replace("/* fall through */", "fallthrough;"),
        encoding="utf-8",
        errors="surrogateescape",
    )
    print(f"  {path}")
PYEOF
  if grep -rqF '/* fall through */' "$KSU_DIR/kernel" 2>/dev/null; then
    fail "Comment-style fall-through annotations remain"
  fi
  echo "Fall-through annotations fixed"
else
  echo "No comment-style fall-through annotations found; skipping"
fi

LSM_ROOT="${KERNEL_ROOT:-.}"
LSM_COUNT_FILE="$LSM_ROOT/common/include/linux/lsm_count.h"
LSM_PANIC_GUARD="$LSM_ROOT/common/security/security.c"
if [ -f "$LSM_COUNT_FILE" ] && [ -f "$LSM_PANIC_GUARD" ] \
  && grep -qs 'Too many LSMs registered' "$LSM_PANIC_GUARD" \
  && grep -qs 'security_add_hooks(ksu_hooks' "$KSU_DIR/kernel/hook/lsm_hook.c"; then
  if grep -q 'KSU_ENABLED' "$LSM_COUNT_FILE" && grep -q 'BBG_ENABLED' "$LSM_COUNT_FILE"; then
    echo "lsm_count.h already reserves external LSM slots; verifying"
  else
    echo "Reserving LSM static-call slots for KSU and Baseband Guard..."
    python3 "$COMPAT_DIR/reserve_lsm_slot.py" "$LSM_COUNT_FILE" \
      || fail "Failed to reserve the KSU slot in lsm_count.h"
  fi
  python3 "$COMPAT_DIR/reserve_lsm_slot.py" --verify "$LSM_COUNT_FILE" \
    || fail "The KSU slot is not included in MAX_LSM_COUNT"
else
  echo "No lsm_count.h or no security_add_hooks() call; skipping LSM slot reservation"
fi

UTIL_FILE="$KSU_DIR/kernel/include/util.h"
if [ -f "$UTIL_FILE" ] && grep -qF '#define ksu_avc_has_perm_compat(...) avc_has_perm(&selinux_state, __VA_ARGS__)' "$UTIL_FILE"; then
  python3 - "$UTIL_FILE" <<'PYEOF'
import re
import sys

path = sys.argv[1]
with open(path, encoding="utf-8", errors="surrogateescape") as f:
    text = f.read()

pattern = re.compile(
    r'^(#(?:if[ \t]+defined\(KSU_COMPAT_HAS_SELINUX_STATE\)|ifdef[ \t]+KSU_COMPAT_HAS_SELINUX_STATE))[ \t]*(\r?\n)'
    r'(#define[ \t]+ksu_avc_has_perm_compat\(\.\.\.\)[ \t]+avc_has_perm\(&selinux_state,[ \t]*__VA_ARGS__\))',
    re.M,
)

updated, count = pattern.subn(
    r'#if defined(KSU_COMPAT_HAS_SELINUX_STATE) && LINUX_VERSION_CODE < KERNEL_VERSION(6, 4, 0)\2\3',
    text,
)

if count:
    with open(path, "w", encoding="utf-8", errors="surrogateescape") as f:
        f.write(updated)
    print(f"util.h: guarded ksu_avc_has_perm_compat for Linux < 6.4 ({count} site(s))")
elif "LINUX_VERSION_CODE < KERNEL_VERSION(6, 4, 0)" in text:
    print("util.h: ksu_avc_has_perm_compat already version-guarded; skipping")
else:
    print("util.h: ksu_avc_has_perm_compat uses an updated guard; skipping")
PYEOF
  if awk '
    /^#(if[ \t]+defined\(KSU_COMPAT_HAS_SELINUX_STATE\)|ifdef[ \t]+KSU_COMPAT_HAS_SELINUX_STATE)[ \t]*\r?$/ { prev = 1; next }
    prev && /#define[ \t]+ksu_avc_has_perm_compat\(\.\.\.\)[ \t]+avc_has_perm\(&selinux_state,/ { found = 1 }
    { prev = 0 }
    END { exit(found ? 0 : 1) }
  ' "$UTIL_FILE"; then
    fail "util.h still guards ksu_avc_has_perm_compat with KSU_COMPAT_HAS_SELINUX_STATE alone"
  fi
else
  echo "util.h is missing or has no selinux_state ksu_avc_has_perm_compat macro; skipping"
fi

CFLAGS_MK="$KSU_DIR/kernel/kbuild-config/cflags.mk"
if [ -f "$CFLAGS_MK" ] && grep -qE '(^|[[:space:]])-g0([[:space:]]|$)' "$CFLAGS_MK"; then
  python3 - "$CFLAGS_MK" <<'PYEOF'
import re
import sys

path = sys.argv[1]
with open(path, encoding="utf-8", errors="surrogateescape") as f:
    text = f.read()

if "CONFIG_GENDWARFKSYMS" in text:
    print("cflags.mk: -g0 already guarded for CONFIG_GENDWARFKSYMS; skipping")
    raise SystemExit(0)

pattern = re.compile(
    r'^([ \t]*CFLAGS_(?:core/)?init\.o[ \t]*\+=[ \t]*)(.*?)(\r?\n|$)',
    re.M,
)

changed = 0

def repl(match):
    global changed
    prefix, flags, nl = match.group(1), match.group(2), match.group(3)
    tokens = flags.split()
    if "-g0" not in tokens:
        return match.group(0)
    changed += 1
    eol = nl or "\n"
    rest = [tok for tok in tokens if tok != "-g0"]
    guard = (
        f"ifneq ($(CONFIG_GENDWARFKSYMS),y){eol}"
        f"{prefix}-g0{eol}"
        f"endif{eol}"
    )
    if rest:
        return guard + f"{prefix}{' '.join(rest)}{nl}"
    return guard

updated = pattern.sub(repl, text)
if changed:
    with open(path, "w", encoding="utf-8", errors="surrogateescape") as f:
        f.write(updated)
    print(f"cflags.mk: guarded -g0 behind !CONFIG_GENDWARFKSYMS ({changed} site(s))")
else:
    print("cflags.mk: no -g0 flag found on CFLAGS_core/init.o; skipping")
PYEOF
  if ! grep -q 'CONFIG_GENDWARFKSYMS' "$CFLAGS_MK"; then
    fail "cflags.mk still passes -g0 without a CONFIG_GENDWARFKSYMS guard"
  fi
else
  echo "cflags.mk is missing or does not pass -g0; skipping"
fi

echo "SukiSU-Nova compatibility fixes complete"
