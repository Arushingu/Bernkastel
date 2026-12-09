#!/usr/bin/env bash

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUSFS_PATCH="50_add_susfs_in_gki-android16-6.12.patch"

list_upstream_rej() {
  git ls-files -- '*.rej' 2>/dev/null | while IFS= read -r f; do
    git diff --quiet -- "$f" 2>/dev/null && echo "$f"
  done
}
list_untracked_rej() {
  comm -23 \
    <(find . -type f -name '*.rej' | sed 's|^\./||' | sort) \
    <(list_upstream_rej | sort)
}

echo "Applying SUSFS patch..."

cp "$SUSFS4KSU/kernel_patches/$SUSFS_PATCH" ./common/
cp "$SUSFS4KSU"/kernel_patches/fs/* ./common/fs/
cp "$SUSFS4KSU"/kernel_patches/include/linux/* ./common/include/linux/

cd "$KERNEL_ROOT/common"

normalize_priority_uid_filter_guard() {
  local f
  [[ -f "$SUSFS_PATCH" ]] \
    && sed -i -E '/^[+ ]*#[[:space:]]*(ifdef|ifndef|endif).*CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER/ s/CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER/CONFIG_KSU_SUSFS/' "$SUSFS_PATCH"
  for f in fs/susfs.c include/linux/susfs.h; do
    [[ -f "$f" ]] || continue
    sed -i -E '/^#[[:space:]]*(ifdef|ifndef|endif).*CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER/ s/CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER/CONFIG_KSU_SUSFS/' "$f"
  done
}

normalize_priority_uid_filter_guard
echo "Normalized the priority UID filter guard to CONFIG_KSU_SUSFS"

if grep -qF 'VMA_PAD_START(vma)' "$SUSFS_PATCH" \
  && ! grep -Rqs 'VMA_PAD_START' ./include/linux; then
  echo "VMA_PAD_START is unavailable; using vma->vm_end"
  sed -i 's/VMA_PAD_START(vma)/vma->vm_end/g' "$SUSFS_PATCH"
fi

normalize_exec_include_hunk() {
  python3 - "$SUSFS_PATCH" <<'PYEOF'
import re
import sys

path = sys.argv[1]
src = open("fs/exec.c", encoding="utf-8", errors="surrogateescape").read()
if "#include <linux/ksm.h>\n#include <linux/dma-buf.h>" in src:
    print("fs/exec.c already has the dma-buf.h anchor; skipping normalization")
    raise SystemExit(0)

with open(path, encoding="utf-8", errors="surrogateescape") as f:
    lines = f.read().splitlines()

hdr = re.compile(r'^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@')
out, i, dropped = [], 0, 0

while i < len(lines):
    line = lines[i]
    m = hdr.match(line)
    if not m:
        out.append(line)
        i += 1
        continue

    j = i + 1
    body = []
    while j < len(lines) and not lines[j].startswith(("@@", "diff --git")):
        body.append(lines[j])
        j += 1

    if any(l.strip() == "#include <linux/dma-buf.h>" for l in body) \
            and any("susfs_def.h" in l for l in body):
        kept = [l for l in body if l.strip() != "#include <linux/dma-buf.h>"]
        dropped += len(body) - len(kept)
        old = sum(1 for l in kept if l[:1] in (" ", "-"))
        new = sum(1 for l in kept if l[:1] in (" ", "+"))
        line = "@@ -%s,%d +%s,%d @@" % (m.group(1), old, m.group(3), new)
        body = kept

    out.append(line)
    out.extend(body)
    i = j

if dropped:
    with open(path, "w", encoding="utf-8", errors="surrogateescape") as f:
        f.write("\n".join(out) + "\n")
    print("Normalized fs/exec.c patch context (removed %d stale dma-buf line(s))" % dropped)
else:
    print("fs/exec.c patch context needs no normalization")
PYEOF
}

echo "Normalizing the fs/exec.c include context"
normalize_exec_include_hunk

echo "Normalizing SUSFS header context"
python3 "$SCRIPT_DIR/normalize_trace_ctx.py" "$SUSFS_PATCH"

echo "Normalizing SUSFS fs/proc/task_mmu.c context"
python3 "$SCRIPT_DIR/normalize_task_mmu.py" "$SUSFS_PATCH"

patch -p1 < "$SUSFS_PATCH" || true

# Upstream susfs4ksu 0680cde7b6d9 (gki-android16-6.12-dev) has two bugs in
# scripts/kallsyms.c:
# 1. is_ignored_symbol() uses an undeclared `p` because Linux 6.12 removed
#    that local variable.
# 2. ksu_susfs_prefixes[] contains single-char "g" and core kernel symbols
#    matched via bare strncmp(), stripping every g* symbol from kallsyms.
if [ -f scripts/kallsyms.c ] && grep -qF 'ksu_susfs_prefixes' scripts/kallsyms.c; then
  python3 - <<'PYEOF'
import re
import sys

p = "scripts/kallsyms.c"
src = open(p, encoding="utf-8", errors="surrogateescape").read()
m = re.search(r"static bool is_ignored_symbol\([^)]*\)\n\{", src)
if not m:
    raise SystemExit("scripts/kallsyms.c: is_ignored_symbol() not found")
end = src.find("\n}\n", m.start())
if end < 0:
    raise SystemExit("scripts/kallsyms.c: incomplete is_ignored_symbol()")
body = src[m.start():end]
orig_body = body

# 1. Strip dangerously short entries (e.g. "g") and core kernel symbols.
denylist = {
    "__kcfi_typeid_delayed_work_timer_fn",
    "__kcfi_typeid_noop_llseek",
    "anon_inode_mnt",
    "get_user_arg_ptr",
}
arr_re = re.compile(
    r"(static\s+const\s+char\s*\*\s*const\s+ksu_susfs_prefixes\[\]\s*=\s*\{)(.*?)(\n\t\};)",
    re.S,
)
am = arr_re.search(body)
removed = []
if am:
    kept_lines = []
    for line in am.group(2).splitlines(keepends=True):
        sm = re.match(r'^\s*"([^"]+)"\s*,\s*$', line)
        if sm and (len(sm.group(1)) < 4 or sm.group(1) in denylist):
            removed.append(sm.group(1))
            continue
        kept_lines.append(line)
    body = body[:am.start(2)] + "".join(kept_lines) + body[am.end(2):]

# 2. Replace upstream's ksu_susfs_prefixes loop (bare strncmp or strcmp)
#    with unambiguous namespace prefix matching plus exact-or-dot matching
#    for ksu_susfs_prefixes[] (handling both declared and undeclared `p`).
loop_re = re.compile(
    r"\tif \(ksu_susfs_symbol_hide\)\s*\n"
    r"\t\tfor \((?:const char \* const \*)?p = ksu_susfs_prefixes; \*p; p\+\+\)\s*\n"
    r"\t\t\tif \(!(?:strncmp\(name, \*p, strlen\(\*p\)\)|strcmp\(name, \*p\))\)\s*\n"
    r"\t\t\t\treturn true;",
)
has_p = bool(re.search(r"\bconst\s+char\s*\*\s*(?:const\s*)?\*\s*p\s*;", body))
decl = "" if has_p else "\t\tconst char * const *p;\n\n"
safe_block = (
    "\tif (ksu_susfs_symbol_hide) {\n"
    "\t\tstatic const char * const ksu_susfs_ns_prefixes[] = {\n"
    "\t\t\t\"ksu_\",\n"
    "\t\t\t\"__ksu_\",\n"
    "\t\t\t\"susfs_\",\n"
    "\t\t\t\"kernelsu\",\n"
    "\t\t\t\"__initcall__kmod_kernelsu\",\n"
    "\t\t\t\"__kcfi_typeid_ksu_\",\n"
    "\t\t\t\"__kcfi_typeid_susfs_\",\n"
    "\t\t\tNULL\n"
    "\t\t};\n"
    + decl
    + "\t\tfor (p = ksu_susfs_ns_prefixes; *p; p++)\n"
    "\t\t\tif (!strncmp(name, *p, strlen(*p)))\n"
    "\t\t\t\treturn true;\n"
    "\t\tfor (p = ksu_susfs_prefixes; *p; p++) {\n"
    "\t\t\tsize_t len = strlen(*p);\n"
    "\n"
    "\t\t\tif (!strncmp(name, *p, len) &&\n"
    "\t\t\t    (name[len] == '\\0' || name[len] == '.'))\n"
    "\t\t\t\treturn true;\n"
    "\t\t}\n"
    "\t}"
)

loop_replaced = False
if "ksu_susfs_ns_prefixes" not in body:
    new_body, count = loop_re.subn(lambda _m: safe_block, body, count=1)
    if count != 1:
        raise SystemExit("scripts/kallsyms.c: unexpected ksu_susfs_prefixes loop")
    body = new_body
    loop_replaced = True

if body != orig_body:
    open(p, "w", encoding="utf-8", errors="surrogateescape").write(src[:m.start()] + body + src[end:])
    print(
        "scripts/kallsyms.c: fixed SUSFS symbol filter (removed %d unsafe entries: %s; loop_replaced=%s)"
        % (len(removed), ", ".join(removed) if removed else "none", loop_replaced)
    )
else:
    print("scripts/kallsyms.c: SUSFS symbol filter already sanitized")

# Sanity check: fail fast if unsafe matching or any <4-char entry remains.
final_src = open(p, encoding="utf-8", errors="surrogateescape").read()
fm = re.search(r"static bool is_ignored_symbol\([^)]*\)\n\{", final_src)
fend = final_src.find("\n}\n", fm.start()) if fm else -1
final_body = final_src[fm.start():fend] if fm and fend > 0 else ""
if re.search(r'^\s*"[^"]{1,3}"\s*,\s*$', final_body, re.M) or loop_re.search(final_body):
    print("::error::scripts/kallsyms.c still has unsafe SUSFS prefix matching", file=sys.stderr)
    sys.exit(1)
PYEOF
fi

for f in security/selinux/ss/services.c security/selinux/hooks.c; do
  [ -f "$f" ] || continue
  if grep -q 'void susfs_security_compute_av_user' "$f" \
    && ! grep -q 'avd->seqno = 1;' "$f"; then
    python3 - "$f" <<'PYEOF'
import re
import sys

path = sys.argv[1]
with open(path, encoding="utf-8", errors="surrogateescape") as f:
    text = f.read()

match = re.search(r"void susfs_security_compute_av_user\(", text)
if not match:
    raise SystemExit("SUSFS AV helper not found")
end = text.find("\n}\n", match.start())
if end < 0:
    raise SystemExit("SUSFS AV helper is incomplete")
body = text[match.start():end]
needle = "\tavd_init(policy, avd);"
if body.count(needle) != 1:
    raise SystemExit("unexpected SUSFS AV initialization")
body = body.replace(needle, needle + "\n\tavd->seqno = 1;", 1)
text = text[:match.start()] + body + text[end:]
with open(path, "w", encoding="utf-8", errors="surrogateescape") as f:
    f.write(text)
PYEOF
    echo "$f: SUSFS access results now report SELinux sequence 1"
  fi
done

for f in security/selinux/hooks.c security/selinux/selinuxfs.c; do
  [ -f "$f" ] || continue
  if grep -q 'current_uid()\.val < 90000' "$f"; then
    echo "$f: sandbox UIDs already excluded; skipping"
    continue
  fi
  n=$(grep -c 'current_uid()\.val >= 10000' "$f" 2>/dev/null || true)
  if [ "${n:-0}" -gt 0 ]; then
    sed -i 's/current_uid()\.val >= 10000/current_uid().val >= 10000 \&\& current_uid().val < 90000/g' "$f"
    echo "$f: excluded sandbox UIDs ($n site(s))"
  fi
done

for f in security/selinux/hooks.c security/selinux/selinuxfs.c; do
  [ -f "$f" ] || continue
  if grep -q 'ksu_selinux_hide_running' "$f" \
    && ! grep -q 'current_uid()\.val < 90000' "$f"; then
    echo "::error::$f has a SELinux hide gate without the < 90000 sandbox exclusion"
    exit 1
  fi
done

if [ -f fs/susfs.c ] && grep -qF 'void susfs_add_sus_path(void __user **user_info)' fs/susfs.c \
  && ! grep -qF 'SUSFS_SUS_PATH_LOOP_FALLBACK' fs/susfs.c; then
  python3 - <<'PYEOF'
p = "fs/susfs.c"
s = open(p, encoding="utf-8", errors="surrogateescape").read()
old1 = "void susfs_add_sus_path(void __user **user_info) {"
new1 = "void susfs_add_sus_path_loop(void __user **user_info);\n" + old1
if s.count(old1) != 1:
    print("::warning::fs/susfs.c: unexpected susfs_add_sus_path signature; skipping")
else:
    s = s.replace(old1, new1, 1)
    old2 = ("\tif (copy_from_user(&info, (struct st_susfs_sus_path __user*)*user_info, sizeof(info))) {\n"
            "\t\tinfo.err = -EFAULT;\n"
            "\t\tgoto out_copy_to_user;\n"
            "\t}\n\n"
            "\tinfo.err = kern_path(info.target_pathname, LOOKUP_FOLLOW, &path);\n"
            "\tif (info.err) {\n"
            "\t\tSUSFS_LOGE(\"failed opening file '%s'\\n\", info.target_pathname);\n"
            "\t\tgoto out_copy_to_user;\n"
            "\t}\n")
    new2 = ("\tif (copy_from_user(&info, (struct st_susfs_sus_path __user*)*user_info, sizeof(info))) {\n"
            "\t\tinfo.err = -EFAULT;\n"
            "\t\tgoto out_copy_to_user;\n"
            "\t}\n\n"
            "\tinfo.err = kern_path(info.target_pathname, LOOKUP_FOLLOW, &path);\n"
            "\tif (info.err) {\n"
            "\t\tSUSFS_LOGE(\"failed opening '%s' in current ns, fallback to sus_path_loop\\n\", info.target_pathname);\n"
            "\t\t/* SUSFS_SUS_PATH_LOOP_FALLBACK */\n"
            "\t\tsusfs_add_sus_path_loop(user_info);\n"
            "\t\treturn;\n"
            "\t}\n")
    if s.count(old2) != 1:
        print("::warning::fs/susfs.c: unexpected susfs_add_sus_path body; skipping fallback")
    else:
        open(p, "w", encoding="utf-8", errors="surrogateescape").write(s.replace(old2, new2, 1))
        print("fs/susfs.c: added the SUSFS path-hiding LOOP fallback")
PYEOF
  grep -n 'SUSFS_SUS_PATH_LOOP_FALLBACK' fs/susfs.c | head || true
elif [ -f fs/susfs.c ] && grep -qF 'SUSFS_SUS_PATH_LOOP_FALLBACK' fs/susfs.c; then
  echo "fs/susfs.c: SUSFS path-hiding LOOP fallback already present; skipping"
else
  echo "::warning::fs/susfs.c has no susfs_add_sus_path; skipping path-hiding fallback"
fi

if [[ -f fs/unicode/mkutf8data.c.rej ]] && ! grep -q 'ignore_init' fs/unicode/mkutf8data.c; then
  echo "Dropping the expected fs/unicode .rej (fix already present upstream)"
  rm -f fs/unicode/*.rej
fi

mapfile -t SUSFS_REJ_FILES < <(list_untracked_rej)
SUSFS_REJ_COUNT=${#SUSFS_REJ_FILES[@]}
if [ "$SUSFS_REJ_COUNT" -gt 0 ]; then
  echo "::warning title=SUSFS patch conflicts::The SUSFS patch left ${SUSFS_REJ_COUNT} .rej file(s); see the Rejects artifact"
  printf '%s\n' "${SUSFS_REJ_FILES[@]}"
fi

for SUSFS_SRC in fs/proc/task_mmu.c fs/namespace.c; do
  [[ -f "$SUSFS_SRC" ]] || continue
  if grep -qE 'SUSFS_IS_INODE_|CL_COPY_MNT_NS' "$SUSFS_SRC" \
    && ! grep -qF '#include <linux/susfs_def.h>' "$SUSFS_SRC"; then
    echo "::error::$SUSFS_SRC uses SUSFS macros but does not include linux/susfs_def.h"
    exit 1
  fi
done

if [[ -f fs/proc/task_mmu.c ]]; then
  python3 - <<'PYEOF'
import re
import sys

src = open("fs/proc/task_mmu.c", encoding="utf-8", errors="surrogateescape").read()
required = [
    ("show_map_vma", r"\nshow_map_vma\("),
    ("show_smap", r"\nstatic int show_smap\("),
    ("show_smaps_rollup", r"\nstatic int show_smaps_rollup\("),
    ("pagemap_read", r"\nstatic ssize_t pagemap_read\("),
]
missing = []
for name, pat in required:
    m = re.search(pat, src)
    if not m:
        missing.append(f"{name} (function not found)")
        continue
    end = src.find("\n}\n", m.start())
    if end < 0 or "SUSFS_IS_INODE_SUS_MAP" not in src[m.start():end]:
        missing.append(name)
if missing:
    print("::error::fs/proc/task_mmu.c is missing SUSFS_IS_INODE_SUS_MAP in: %s" % ", ".join(missing), file=sys.stderr)
    sys.exit(1)
print("fs/proc/task_mmu.c: verified SUSFS_IS_INODE_SUS_MAP in show_map_vma, show_smap, show_smaps_rollup, pagemap_read")
PYEOF
fi
