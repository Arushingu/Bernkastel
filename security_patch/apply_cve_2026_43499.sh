#!/usr/bin/env bash

set -euo pipefail

kernel_sublevel="${1:-38}"
patch_dir="${2:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
rtmutex_file="kernel/locking/rtmutex.c"

if [[ ! "$kernel_sublevel" =~ ^[0-9]+$ ]]; then
  echo "Usage: $0 [sublevel] [patch-dir]" >&2
  exit 2
fi

if [ ! -f "$rtmutex_file" ]; then
  echo "ERROR: $rtmutex_file not found. Run this from kernel_platform/common." >&2
  exit 1
fi

if (( kernel_sublevel >= 95 )); then
  echo "CVE-2026-43499/CVE-2026-53163 is upstream in 6.12.$kernel_sublevel; skipping."
  exit 0
fi

try_apply_patch() {
  local patch_file="$1"
  local log_file

  log_file="$(mktemp "${TMPDIR:-/tmp}/cve-2026-43499.XXXXXX")"

  if patch --batch --forward --dry-run -p1 < "$patch_file" >"$log_file" 2>&1; then
    patch --batch --forward -p1 < "$patch_file"
    rm -f "$log_file"
    return 0
  fi

  cat "$log_file" >&2
  rm -f "$log_file"
  return 1
}

replace_proxy_cleanup_condition() {
  local target=""
  local candidate
  local tmp_file

  for candidate in kernel/locking/rtmutex_api.c kernel/locking/rtmutex.c; do
    if [ -f "$candidate" ] &&
       grep -q 'ret = __rt_mutex_start_proxy_lock' "$candidate"; then
      target="$candidate"
      break
    fi
  done

  if [ -z "$target" ]; then
    echo "CVE-2026-53163 proxy cleanup path is absent; no change required."
    return 0
  fi

  if grep -q 'if (unlikely(ret < 0))' "$target"; then
    echo "CVE-2026-53163 proxy cleanup fix already present."
    return 0
  fi

  tmp_file="$(mktemp)"
  if ! awk '
    /ret = __rt_mutex_start_proxy_lock/ { in_proxy_start = 1 }
    in_proxy_start && /if \(unlikely\(ret\)\)/ {
      sub(/if \(unlikely\(ret\)\)/, "if (unlikely(ret < 0))")
      replaced++
      in_proxy_start = 0
    }
    { print }
    END { if (replaced != 1) exit 42 }
  ' "$target" > "$tmp_file"; then
    rm -f "$tmp_file"
    echo "ERROR: failed to locate the proxy cleanup condition in $target." >&2
    return 1
  fi

  mv "$tmp_file" "$target"
  echo "Applied CVE-2026-53163 proxy cleanup fix to $target."
}

ensure_remove_waiter_null_guard() {
  local tmp_file

  if grep -q 'if (!waiter_task) /\* never enqueued \*/' "$rtmutex_file"; then
    echo "CVE-2026-53163 remove_waiter() NULL guard already present."
    return 0
  fi

  tmp_file="$(mktemp)"
  if ! awk '
    /^static .*remove_waiter\(/ { in_remove_waiter = 1 }
    {
      print
      if (in_remove_waiter && /lockdep_assert_held\(&lock->wait_lock\);/) {
        match($0, /^[[:space:]]*/)
        indent = substr($0, RSTART, RLENGTH)
        print ""
        print indent "if (!waiter_task) /* never enqueued */"
        print indent "\treturn;"
        inserted++
        in_remove_waiter = 0
      }
    }
    END { if (inserted != 1) exit 42 }
  ' "$rtmutex_file" > "$tmp_file"; then
    rm -f "$tmp_file"
    echo "ERROR: failed to locate remove_waiter() in $rtmutex_file." >&2
    return 1
  fi

  mv "$tmp_file" "$rtmutex_file"
  echo "Applied CVE-2026-53163 remove_waiter() NULL guard."
}

ensure_followup_fixes() {
  ensure_remove_waiter_null_guard
  replace_proxy_cleanup_condition
}

append_file() {
  local target="$1"
  local insert_file="$2"
  local tmp_file

  tmp_file="$(mktemp)"
  awk -v insert_file="$insert_file" '
    { print }
    END {
      while ((getline line < insert_file) > 0)
        print line
      close(insert_file)
    }
  ' "$target" > "$tmp_file"
  mv "$tmp_file" "$target"
}

insert_file_before_last_endif() {
  local target="$1"
  local insert_file="$2"
  local tmp_file

  tmp_file="$(mktemp)"
  awk -v insert_file="$insert_file" '
    { lines[NR] = $0; if ($0 ~ /^#endif/) last_endif = NR }
    function emit() {
      while ((getline line < insert_file) > 0)
        print line
      close(insert_file)
    }
    END {
      for (i = 1; i <= NR; i++) {
        if (i == last_endif)
          emit()
        print lines[i]
      }
      if (!last_endif)
        emit()
    }
  ' "$target" > "$tmp_file"
  mv "$tmp_file" "$target"
}

install_scoped_guard_support() {
  local tmp_file

  if [ ! -f "$patch_dir/scoped_guard_cleanup.h" ]; then
    echo "ERROR: scoped_guard cleanup header not found." >&2
    return 1
  fi

  if [ ! -f include/linux/cleanup.h ] ||
     ! grep -q 'scoped_guard' include/linux/cleanup.h; then
    cp "$patch_dir/scoped_guard_cleanup.h" include/linux/cleanup.h
  fi

  if [ -f include/linux/compiler_attributes.h ]; then
    if ! grep -q '^#define __cleanup(func)' include/linux/compiler_attributes.h; then
      insert_file_before_last_endif include/linux/compiler_attributes.h "$patch_dir/scoped_guard_compiler_cleanup.txt"
    fi
  elif [ -f include/linux/compiler.h ]; then
    if ! grep -q '^#define __cleanup(func)' include/linux/compiler.h; then
      append_file include/linux/compiler.h "$patch_dir/scoped_guard_compiler_cleanup.txt"
    fi
  else
    echo "ERROR: neither compiler_attributes.h nor compiler.h found." >&2
    return 1
  fi

  if [ -f include/linux/compiler-clang.h ] &&
     ! grep -q 'Clang prior to 17' include/linux/compiler-clang.h; then
    append_file include/linux/compiler-clang.h "$patch_dir/scoped_guard_compiler_clang.txt"
  fi

  if ! grep -q '#include <linux/cleanup.h>' include/linux/spinlock.h; then
    tmp_file="$(mktemp)"
    awk '
      { print }
      !done && /^#include <linux\/lockdep.h>/ {
        print "#include <linux/cleanup.h>"
        done = 1
      }
      !done && /^#include <linux\/bottom_half.h>/ {
        print "#include <linux/cleanup.h>"
        done = 1
      }
      END {
        if (!done)
          print "#include <linux/cleanup.h>"
      }
    ' include/linux/spinlock.h > "$tmp_file"
    mv "$tmp_file" include/linux/spinlock.h
  fi

  if ! grep -q 'DEFINE_LOCK_GUARD_1(raw_spinlock' include/linux/spinlock.h; then
    tmp_file="$(mktemp)"
    awk -v insert_file="$patch_dir/scoped_guard_spinlock_guards.txt" '
      function emit() {
        while ((getline line < insert_file) > 0)
          print line
        close(insert_file)
      }
      !done && /^#undef __LINUX_INSIDE_SPINLOCK_H/ {
        emit()
        done = 1
      }
      !done && /^#endif .*__LINUX_SPINLOCK_H/ {
        emit()
        done = 1
      }
      { print }
      END {
        if (!done)
          emit()
      }
    ' include/linux/spinlock.h > "$tmp_file"
    mv "$tmp_file" include/linux/spinlock.h
  fi
}

ensure_scoped_guard_support() {
  if grep -qs 'DEFINE_LOCK_GUARD_1(raw_spinlock' include/linux/spinlock.h &&
     grep -qs 'scoped_guard' include/linux/cleanup.h; then
    return 0
  fi

  local guard_patch="$patch_dir/cve-2026-43499-guards.patch"
  if [ ! -f "$guard_patch" ]; then
    echo "ERROR: scoped_guard helper patch not found: $guard_patch" >&2
    return 1
  fi

  echo "Applying scoped_guard/raw_spinlock helper backport..."
  if try_apply_patch "$guard_patch"; then
    return 0
  fi

  echo "Patch helper did not match; installing scoped_guard support directly..."
  install_scoped_guard_support
}

primary_patch="$patch_dir/cve-2026-43499-rtmutex-6.12.patch"
if [ ! -f "$primary_patch" ]; then
  echo "ERROR: patch file not found: $primary_patch" >&2
  exit 1
fi

echo "Applying the CVE-2026-43499 rtmutex fix chain to 6.12.$kernel_sublevel..."

if grep -q 'struct task_struct \*waiter_task = waiter->task;' "$rtmutex_file"; then
  echo "CVE-2026-43499 rtmutex fix already present."
  if grep -q 'scoped_guard(raw_spinlock' "$rtmutex_file"; then
    ensure_scoped_guard_support
  fi
  ensure_followup_fixes
  echo "CVE-2026-43499/CVE-2026-53163 fix chain is complete."
  exit 0
fi

ensure_scoped_guard_support

if try_apply_patch "$primary_patch"; then
  echo "CVE-2026-43499 rtmutex fix applied."
  ensure_followup_fixes
  echo "CVE-2026-43499/CVE-2026-53163 fix chain is complete."
  exit 0
fi

echo "ERROR: failed to apply CVE-2026-43499 rtmutex fix." >&2
exit 1
