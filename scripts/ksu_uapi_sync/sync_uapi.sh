#!/usr/bin/env bash

set -eo pipefail

KSU_DIR="${1:-KernelSU}"

fail() {
  echo "::error::$1"
  exit 1
}

[ -d "$KSU_DIR" ] || fail "KernelSU directory not found: $KSU_DIR"

COMPAT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

UAPI_FILE=""
for f in "$KSU_DIR/kernel/include/uapi/supercall.h" "$KSU_DIR/uapi/supercall.h"; do
  if [ -f "$f" ]; then
    UAPI_FILE="$f"
    break
  fi
done
[ -n "$UAPI_FILE" ] || fail "supercall.h not found; SukiSU-Nova layout changed"

read_uapi() {
  grep -ohE 'KERNEL_SU_UAPI_VERSION[^0-9]*[0-9]+' "$1" | grep -oE '[0-9]+' | tail -n 1
}

MAIN_URLS=(
  "https://git.zako.shirkneko.top:20004/shirkneko/SukiSU/raw/branch/main/uapi/supercall.h"
  "https://codeberg.org/ShirkNeko/SukiSU/raw/branch/main/uapi/supercall.h"
)
MAIN_FILE=$(mktemp)
trap 'rm -f "$MAIN_FILE"' EXIT
for MAIN_URL in "${MAIN_URLS[@]}"; do
  for ATTEMPT in 1 2 3; do
    if curl -fsSL --http1.1 --connect-timeout 20 --speed-limit 512 --speed-time 20 --max-time 60 -o "$MAIN_FILE" "$MAIN_URL" && [ -s "$MAIN_FILE" ]; then
      break 2
    fi
    echo "Failed to fetch main uapi/supercall.h from $MAIN_URL; retrying ($ATTEMPT/3)..."
    rm -f "$MAIN_FILE"
    [ "$ATTEMPT" -lt 3 ] && sleep 5
  done
done
[ -s "$MAIN_FILE" ] || fail "Unable to fetch main uapi/supercall.h from any mirror"

MAIN_UAPI=$(read_uapi "$MAIN_FILE")
CUR_UAPI=$(read_uapi "$UAPI_FILE")
echo "Main UAPI: ${MAIN_UAPI:-unknown}; checkout UAPI: ${CUR_UAPI:-unknown}"
[ -n "$MAIN_UAPI" ] || fail "KERNEL_SU_UAPI_VERSION not found in main supercall.h"

if [ "${CUR_UAPI:-0}" -ge "$MAIN_UAPI" ]; then
  echo "Checkout UAPI >= main ($CUR_UAPI >= $MAIN_UAPI); nothing to synchronize"
  exit 0
fi

python3 - "$UAPI_FILE" "$MAIN_FILE" <<'PYEOF'
import sys, re

uapi_path, main_path = sys.argv[1], sys.argv[2]
uapi = open(uapi_path, encoding="utf-8", errors="surrogateescape").read()
main = open(main_path, encoding="utf-8", errors="surrogateescape").read()

def read_num(text, name):
    m = re.search(re.escape(name) + r"[^0-9]*(\d+)", text)
    return int(m.group(1)) if m else None

main_ver = read_num(main, "KERNEL_SU_UAPI_VERSION")
cur_ver = read_num(uapi, "KERNEL_SU_UAPI_VERSION")
if not main_ver:
    print("::error::main supercall.h has no KERNEL_SU_UAPI_VERSION")
    sys.exit(1)

changed = []

def parse_decls(text):
    decls = {}
    for m in re.finditer(r"^static const (\w[\w\s\*]*?)\b(\w+)\s*=\s*([^;\n]+);", text, re.M):
        decls.setdefault(m.group(2), (m.group(1), m.group(3)))
    return decls

main_decls = parse_decls(main)
has_declare = "#define DECLARE" in uapi

struct_re = re.compile(r"^struct (\w+) \{(?:[^{}])*?\};", re.M | re.S)
main_structs = []
for m in struct_re.finditer(main):
    main_structs.append((m.group(1), m.group(0)))

missing_structs = [(n, t) for n, t in main_structs if not re.search(r"struct\s+" + re.escape(n) + r"\s*\{", uapi)]
missing_decls = {n: v for n, v in main_decls.items() if not re.search(r"\b" + re.escape(n) + r"\b", uapi)}

anchor = re.search(r"(DECLARE\(__u32, KSU_GET_INFO_FLAG_PR_BUILD[^\n]*\n|static const __u32 KSU_GET_INFO_FLAG_PR_BUILD[^\n]*\n)", uapi)
if not anchor:
    anchor = re.search(r"(DECLARE\(__u32, KERNEL_SU_UAPI_VERSION[^\n]*\n|static const __u32 KERNEL_SU_UAPI_VERSION[^\n]*\n)", uapi)
if not anchor:
    print("::error::supercall.h has no UAPI/FLAG insertion anchor")
    sys.exit(1)
pos = anchor.end()

block = "\n"
for sname, text in missing_structs:
    block += text + "\n"
    changed.append("struct " + sname)
for name, (ctype, value) in missing_decls.items():
    if has_declare:
        block += "DECLARE(%s, %s, %s);\n" % (ctype, name, value)
    else:
        block += "static const %s %s = %s;\n" % (ctype, name, value)
    changed.append(name)
if missing_decls:
    block += "\n"

uapi = uapi[:pos] + block + uapi[pos:]

if cur_ver is not None and cur_ver < main_ver:
    uapi = re.sub(
        r"((?:DECLARE\(__u32, KERNEL_SU_UAPI_VERSION|static const __u32 KERNEL_SU_UAPI_VERSION)[^\n]*?)\b%d\b" % cur_ver,
        r"\g<1>%d" % main_ver,
        uapi, count=1)
    changed.append("KERNEL_SU_UAPI_VERSION %d -> %d" % (cur_ver, main_ver))

if not changed:
    print("supercall.h: nothing to copy")
else:
    open(uapi_path, "w", encoding="utf-8", errors="surrogateescape").write(uapi)
    for c in changed:
        print("supercall.h: copied %s" % c)
PYEOF

if grep -q 'KSU_IOCTL_LOOKUP_SYMBOLS' "$UAPI_FILE" 2>/dev/null; then
  RESOLVER_C="$KSU_DIR/kernel/infra/symbol_resolver.c"
  RESOLVER_H="$KSU_DIR/kernel/infra/symbol_resolver.h"
  if [ ! -f "$RESOLVER_C" ] || ! grep -q 'ksu_lookup_kernel_symbols' "$RESOLVER_C" 2>/dev/null; then
    echo "Installing infra/symbol_resolver..."
    cp "$COMPAT_DIR/symbol_resolver.h" "$RESOLVER_H" || fail "Failed to install symbol_resolver.h"
    cp "$COMPAT_DIR/symbol_resolver.c" "$RESOLVER_C" || fail "Failed to install symbol_resolver.c"
    grep -q 'ksu_lookup_kernel_symbols' "$RESOLVER_C" || fail "symbol_resolver.c verification failed"
  else
    echo "infra/symbol_resolver already present; skipping"
  fi

  KINC="$KSU_DIR/kernel/kernel_includes.h"
  if [ -f "$KINC" ] && [ -f "$RESOLVER_C" ]; then
    for HDR in bsearch sort kallsyms; do
      if grep -q "ksu_lookup_kernel_symbols" "$RESOLVER_C" && ! grep -q "include <linux/$HDR.h>" "$KINC"; then
        sed -i "s|^#include <linux/kernel.h>|#include <linux/kernel.h>\n#include <linux/$HDR.h>|" "$KINC" \
          || fail "Failed to add <linux/$HDR.h> to kernel_includes.h"
        grep -q "include <linux/$HDR.h>" "$KINC" || fail "kernel_includes.h <linux/$HDR.h> verification failed"
        echo "kernel_includes.h: added <linux/$HDR.h>"
      fi
    done
  fi

  DISPATCH="$KSU_DIR/kernel/supercall/dispatch.c"
  if [ -f "$DISPATCH" ] && [ -f "$RESOLVER_C" ]; then
    if ! grep -q 'do_lookup_symbols' "$DISPATCH"; then
      echo "Wiring do_lookup_symbols into supercall/dispatch.c..."
      python3 - "$DISPATCH" "$UAPI_FILE" <<'PYEOF2'
import sys, re

path = sys.argv[1]
s = open(path, encoding="utf-8", errors="surrogateescape").read()

if '#include "infra/symbol_resolver.h"' not in s and '#include "infra/symbol_resolver.c"' not in s:
    s = ("extern int ksu_lookup_kernel_symbols(const char *const *names, unsigned long *addrs, u32 count);\n\n" + s)

handler = '''static int do_lookup_symbols(void __user *arg)
{
    struct ksu_lookup_symbols_cmd cmd;
    const u64 __user *unames;
    u64 __user *uaddrs;
    char **names;
    unsigned long *addrs;
    int ret = 0;
    u32 i;

    if (copy_from_user(&cmd, arg, sizeof(cmd)))
        return -EFAULT;

    if (cmd.flags) {
        pr_err("lookup_symbols: unsupported flags 0x%x\\n", cmd.flags);
        return -EINVAL;
    }
    if (!cmd.count || cmd.count > KSU_LOOKUP_SYMBOLS_MAX)
        return -EINVAL;

    names = kvcalloc(cmd.count, sizeof(*names), GFP_KERNEL);
    addrs = kvcalloc(cmd.count, sizeof(*addrs), GFP_KERNEL);
    if (!names || !addrs) {
        ret = -ENOMEM;
        goto out;
    }

    unames = (const u64 __user *)(uintptr_t)cmd.names;
    uaddrs = (u64 __user *)(uintptr_t)cmd.addrs;
    for (i = 0; i < cmd.count; i++) {
        u64 uname;
        char *name;

        if (get_user(uname, unames + i)) {
            ret = -EFAULT;
            goto out;
        }
        name = strndup_user((const char __user *)(uintptr_t)uname, KSYM_NAME_LEN);
        if (IS_ERR(name)) {
            if (PTR_ERR(name) == -EINVAL)
                continue;
            ret = PTR_ERR(name);
            goto out;
        }
        if (!*name) {
            kfree(name);
            continue;
        }
        names[i] = name;
    }

    ret = ksu_lookup_kernel_symbols((const char *const *)names, addrs, cmd.count);
    if (ret < 0)
        goto out;

    for (i = 0; i < cmd.count; i++) {
        if (put_user((u64)addrs[i], uaddrs + i)) {
            ret = -EFAULT;
            goto out;
        }
    }

out:
    if (names) {
        for (i = 0; i < cmd.count; i++)
            kfree(names[i]);
    }
    kvfree(names);
    kvfree(addrs);
    return ret;
}

'''
anchor = "static int do_disable_escape_to_root(void __user *arg)"
if anchor not in s:
    print("::error::dispatch.c has no do_disable_escape_to_root anchor")
    sys.exit(1)
s = s.replace(anchor, handler + anchor, 1)

entry = '''    {
        .cmd = KSU_IOCTL_LOOKUP_SYMBOLS,
        .name = "LOOKUP_SYMBOLS",
        .handler = do_lookup_symbols,
        .perm_check = only_root
    },
'''
anchor2 = re.search(r"\.cmd = KSU_IOCTL_DISABLE_ESCAPE_TO_ROOT,(?:.*\n)*?    \},\n", s)
if not anchor2:
    print("::error::dispatch.c handler table has no DISABLE_ESCAPE_TO_ROOT anchor")
    sys.exit(1)
s = s[:anchor2.end()] + entry + s[anchor2.end():]

open(path, "w", encoding="utf-8", errors="surrogateescape").write(s)
print("dispatch.c: do_lookup_symbols handler and LOOKUP_SYMBOLS entry wired")
PYEOF2
      grep -q 'do_lookup_symbols' "$DISPATCH" || fail "dispatch.c wiring verification failed"
    else
      echo "dispatch.c already contains do_lookup_symbols; skipping"
    fi

    KSU_C=""
    for cand in "$KSU_DIR/kernel/ksu.c" "$KSU_DIR/kernel/ksu_main.c"; do
      if [ -f "$cand" ]; then
        KSU_C="$cand"
        break
      fi
    done
    if [ -n "$KSU_C" ]; then
      if ! grep -q '#include "infra/symbol_resolver.c"' "$KSU_C"; then
        sed -i 's|^#include "infra/event_queue.c"|#include "infra/event_queue.c"\n#include "infra/symbol_resolver.c"|' "$KSU_C" \
          || fail "Failed to include symbol_resolver.c in $KSU_C"
        grep -q '#include "infra/symbol_resolver.c"' "$KSU_C" || fail "$KSU_C symbol_resolver.c verification failed"
        echo "$(basename "$KSU_C"): included infra/symbol_resolver.c"
      else
        echo "$(basename "$KSU_C") already includes symbol_resolver.c; skipping"
      fi

      if ! grep -q 'ksu_init_symbol_resolver' "$KSU_C"; then
        python3 - "$KSU_C" <<'PYEOF3'
import sys
path = sys.argv[1]
s = open(path, encoding="utf-8", errors="surrogateescape").read()
if "ksu_init_symbol_resolver();" not in s:
    anchor = "    ksu_supercalls_init();"
    if anchor in s:
        s = s.replace(anchor, anchor + "\n\n    ksu_init_symbol_resolver();", 1)
        open(path, "w", encoding="utf-8", errors="surrogateescape").write(s)
        print("ksu.c: ksu_init_symbol_resolver() wired into kernelsu_init")
    else:
        print("::warning::ksu.c has no ksu_supercalls_init anchor; resolver initialization not wired")
else:
    print("ksu.c already calls ksu_init_symbol_resolver(); skipping")
PYEOF3
      else
        echo "$(basename "$KSU_C") already calls ksu_init_symbol_resolver(); skipping"
      fi
    else
      echo "::warning::Neither kernel/ksu.c nor kernel/ksu_main.c found; skipping symbol_resolver wiring"
    fi
  fi
else
  echo "UAPI < 6 has no LOOKUP_SYMBOLS; skipping kernel-side injection"
fi

FINAL_UAPI=$(read_uapi "$UAPI_FILE")
[ "${FINAL_UAPI:-0}" -eq "$MAIN_UAPI" ] || fail "UAPI version verification failed (expected $MAIN_UAPI, got ${FINAL_UAPI:-unknown})"
echo "UAPI sync complete: $CUR_UAPI -> $FINAL_UAPI (main $MAIN_UAPI)"
