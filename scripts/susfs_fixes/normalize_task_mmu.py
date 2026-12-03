#!/usr/bin/env python3
"""Adapt SUSFS fs/proc/task_mmu.c patch hunks to Android 16 GKI 6.12.38.

Upstream SUSFS tracks newer 6.12 sublevels that renamed vma_pages() to
vma_data_pages() and refactored show_smaps_rollup(). When targeting 6.12.38,
this script rewrites those hunks in-place so the patch applies cleanly.
"""

import re
import sys

HUNK_HDR = re.compile(r'^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@(.*)$')


def find_block_line(src_lines, block):
    n = len(block)
    for idx in range(len(src_lines) - n + 1):
        if src_lines[idx:idx + n] == block:
            return idx + 1  # 1-based
    return None


def make_hunk(old_start, new_start, body, func_label):
    old_count = sum(1 for l in body if l[:1] in (' ', '-'))
    new_count = sum(1 for l in body if l[:1] in (' ', '+'))
    hdr = '@@ -%d,%d +%d,%d @@ %s' % (old_start, old_count, new_start, new_count, func_label)
    return [hdr] + body


def build_rollup_hunks(src_lines, delta):
    block_a = [
        '',
        '\tvma_start = vma->vm_start;',
        '\tdo {',
        '\t\tsmap_gather_stats(vma, &mss, 0);',
        '\t\tlast_vma_end = vma->vm_end;',
        '',
        '\t\t/*',
    ]
    block_b = [
        '\t\t\t/* Case 1 and 2 above */',
        '\t\t\tif (vma->vm_start >= last_vma_end) {',
        '\t\t\t\tsmap_gather_stats(vma, &mss, 0);',
        '\t\t\t\tlast_vma_end = vma->vm_end;',
        '\t\t\t\tcontinue;',
        '\t\t\t}',
        '',
        '\t\t\t/* Case 4 above */',
        '\t\t\tif (vma->vm_end > last_vma_end) {',
        '\t\t\t\tsmap_gather_stats(vma, &mss, last_vma_end);',
        '\t\t\t\tlast_vma_end = vma->vm_end;',
        '\t\t\t}',
    ]
    line_a = find_block_line(src_lines, block_a)
    line_b = find_block_line(src_lines, block_b)
    if line_a is None or line_b is None:
        return None

    body_a = [
        ' ',
        ' \tvma_start = vma->vm_start;',
        ' \tdo {',
        '+#ifdef CONFIG_KSU_SUSFS_SUS_MAP',
        '+\t\tif (!(vma->vm_file && SUSFS_IS_INODE_SUS_MAP(file_inode(vma->vm_file)))) {',
        '+\t\t\tsmap_gather_stats(vma, &mss, 0);',
        '+\t\t}',
        '+#else',
        ' \t\tsmap_gather_stats(vma, &mss, 0);',
        '+#endif // #ifdef CONFIG_KSU_SUSFS_SUS_MAP',
        ' \t\tlast_vma_end = vma->vm_end;',
        ' ',
        ' \t\t/*',
    ]
    hunk_a = make_hunk(
        line_a,
        line_a + delta,
        body_a,
        'static int show_smaps_rollup(struct seq_file *m, void *v)',
    )
    delta_a = sum(1 for l in body_a if l[:1] == '+') - sum(1 for l in body_a if l[:1] == '-')
    body_b = [
        ' \t\t\t/* Case 1 and 2 above */',
        ' \t\t\tif (vma->vm_start >= last_vma_end) {',
        '+#ifdef CONFIG_KSU_SUSFS_SUS_MAP',
        '+\t\t\t\tif (!(vma->vm_file && SUSFS_IS_INODE_SUS_MAP(file_inode(vma->vm_file)))) {',
        '+\t\t\t\t\tsmap_gather_stats(vma, &mss, 0);',
        '+\t\t\t\t}',
        '+#else',
        ' \t\t\t\tsmap_gather_stats(vma, &mss, 0);',
        '+#endif // #ifdef CONFIG_KSU_SUSFS_SUS_MAP',
        ' \t\t\t\tlast_vma_end = vma->vm_end;',
        ' \t\t\t\tcontinue;',
        ' \t\t\t}',
        ' ',
        ' \t\t\t/* Case 4 above */',
        ' \t\t\tif (vma->vm_end > last_vma_end) {',
        '+#ifdef CONFIG_KSU_SUSFS_SUS_MAP',
        '+\t\t\t\tif (!(vma->vm_file && SUSFS_IS_INODE_SUS_MAP(file_inode(vma->vm_file)))) {',
        '+\t\t\t\t\tsmap_gather_stats(vma, &mss, last_vma_end);',
        '+\t\t\t\t}',
        '+#else',
        ' \t\t\t\tsmap_gather_stats(vma, &mss, last_vma_end);',
        '+#endif // #ifdef CONFIG_KSU_SUSFS_SUS_MAP',
        ' \t\t\t\tlast_vma_end = vma->vm_end;',
        ' \t\t\t}',
    ]
    hunk_b = make_hunk(
        line_b,
        line_b + delta + delta_a,
        body_b,
        'static int show_smaps_rollup(struct seq_file *m, void *v)',
    )
    return hunk_a + hunk_b


def normalize(patch_path, target_path='fs/proc/task_mmu.c'):
    try:
        with open(target_path, encoding='utf-8', errors='surrogateescape') as f:
            src = f.read()
    except OSError:
        print('%s not found; skipping task_mmu normalization' % target_path)
        return 0

    src_lines = src.splitlines()
    need_vma_pages = ('if (!vma_pages(vma))' in src) and ('vma_data_pages' not in src)
    need_old_rollup = 'smap_gather_stats(priv, vma, &mss)' not in src
    smap_line = find_block_line(
        src_lines,
        [
            '\tstruct vm_area_struct *vma = v;',
            '\tstruct mem_size_stats mss = {};',
            '',
            '\tif (!vma_pages(vma))',
        ],
    ) if need_vma_pages else None
    has_rollup_anchors = build_rollup_hunks(src_lines, 0) is not None if need_old_rollup else False

    if not need_vma_pages and not has_rollup_anchors:
        print('fs/proc/task_mmu.c patch context needs no normalization')
        return 0

    with open(patch_path, encoding='utf-8', errors='surrogateescape') as f:
        lines = f.read().splitlines()

    out = []
    cur_file = None
    delta = 0
    fixed_smap = False
    fixed_rollup = False
    emitted_rollup = False
    i = 0

    while i < len(lines):
        line = lines[i]
        if line.startswith('+++ b/'):
            cur_file = line[6:].split('\t')[0].strip()
            delta = 0
            out.append(line)
            i += 1
            continue

        m = HUNK_HDR.match(line)
        if not m or cur_file != 'fs/proc/task_mmu.c':
            out.append(line)
            i += 1
            continue

        j = i + 1
        body = []
        while j < len(lines) and not lines[j].startswith(('@@', 'diff --git')):
            body.append(lines[j])
            j += 1

        ctx_tail = m.group(5)
        if need_vma_pages and 'show_smap(' in ctx_tail and any(l == ' \tif (!vma_data_pages(vma))' for l in body):
            body = [' \tif (!vma_pages(vma))' if l == ' \tif (!vma_data_pages(vma))' else l for l in body]
            if smap_line is not None:
                old_count = sum(1 for l in body if l[:1] in (' ', '-'))
                new_count = sum(1 for l in body if l[:1] in (' ', '+'))
                line = '@@ -%d,%d +%d,%d @@%s' % (smap_line, old_count, smap_line + delta, new_count, ctx_tail)
            fixed_smap = True
            delta += sum(1 for l in body if l[:1] == '+') - sum(1 for l in body if l[:1] == '-')
            out.append(line)
            out.extend(body)
            i = j
            continue

        if has_rollup_anchors and 'show_smaps_rollup(' in ctx_tail and any(
            'SUSFS_IS_INODE_SUS_MAP' in l or 'bypass_orig_flow' in l for l in body
        ):
            if not emitted_rollup:
                rollup_hunks = build_rollup_hunks(src_lines, delta)
                out.extend(rollup_hunks)
                delta += (
                    sum(1 for l in rollup_hunks if l[:1] == '+' and not l.startswith('+++'))
                    - sum(1 for l in rollup_hunks if l[:1] == '-' and not l.startswith('---'))
                )
                emitted_rollup = True
            fixed_rollup = True
            i = j
            continue

        delta += sum(1 for l in body if l[:1] == '+') - sum(1 for l in body if l[:1] == '-')
        out.append(line)
        out.extend(body)
        i = j

    if fixed_smap or fixed_rollup:
        with open(patch_path, 'w', encoding='utf-8', errors='surrogateescape', newline='\n') as f:
            f.write('\n'.join(out) + '\n')
        parts = []
        if fixed_smap:
            parts.append('show_smap (vma_pages)')
        if fixed_rollup:
            parts.append('show_smaps_rollup (6.12.38 loop)')
        print('Normalized fs/proc/task_mmu.c SUSFS hunks: %s' % ', '.join(parts))
    else:
        print('fs/proc/task_mmu.c patch context needs no normalization')

    return 0


if __name__ == '__main__':
    if len(sys.argv) not in (2, 3):
        print('usage: normalize_task_mmu.py <patch> [task_mmu.c]', file=sys.stderr)
        sys.exit(2)
    sys.exit(normalize(*sys.argv[1:]))
