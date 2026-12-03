#!/usr/bin/env python3
"""Disable Kleaf check_defconfig assertions in Starlark build definitions.

Custom defconfig fragments diverge from stock gki_defconfig; this script sets
check_defconfig to "disabled" (and check_defconfig_minimized to False) across
BUILD.bazel and common_kernels.bzl so Kleaf accepts the fragment.
"""

import os
import re
import sys


PATTERNS = (
    (
        re.compile(
            r'^([ \t]*)check_defconfig[ \t]*=[ \t]*select\(\{[^}]*\}\)(,?)[ \t]*(?:#[^\n]*)?$',
            re.M | re.S,
        ),
        r'\1check_defconfig = "disabled"\2',
    ),
    (
        re.compile(
            r'^([ \t]*)check_defconfig[ \t]*=[ \t]*["\'](?:match|minimized)["\'](,?)[ \t]*(?:#[^\n]*)?$',
            re.M,
        ),
        r'\1check_defconfig = "disabled"\2',
    ),
    (
        re.compile(
            r'^([ \t]*)check_defconfig[ \t]*=[ \t]*["\'](?:match|minimized)["\'][ \t]+if[ \t]+(?:[^\n#]*?[^,\s#])(,?)[ \t]*(?:#[^\n]*)?$',
            re.M,
        ),
        r'\1check_defconfig = "disabled"\2',
    ),
    (
        re.compile(
            r'^([ \t]*)"check_defconfig"[ \t]*:[ \t]*(?:["\'](?:match|minimized)["\']|select\(\{[^}]*\}\))(,?)[ \t]*(?:#[^\n]*)?$',
            re.M | re.S,
        ),
        r'\1"check_defconfig": "disabled"\2',
    ),
    (
        re.compile(
            r'^([ \t]*)check_defconfig_minimized[ \t]*=[ \t]*(?:True|select\(\{[^}]*\}\))(,?)[ \t]*(?:#[^\n]*)?$',
            re.M | re.S,
        ),
        r'\1check_defconfig_minimized = False\2',
    ),
    (
        re.compile(
            r'^([ \t]*)"check_defconfig_minimized"[ \t]*:[ \t]*(?:True|select\(\{[^}]*\}\))(,?)[ \t]*(?:#[^\n]*)?$',
            re.M | re.S,
        ),
        r'\1"check_defconfig_minimized": False\2',
    ),
)

ALREADY_DISABLED_RE = re.compile(
    r'^[ \t]*(?:check_defconfig[ \t]*=[ \t]*["\']disabled["\']'
    r'|"check_defconfig"[ \t]*:[ \t]*["\']disabled["\']'
    r'|check_defconfig_minimized[ \t]*=[ \t]*False'
    r'|"check_defconfig_minimized"[ \t]*:[ \t]*False)[ \t]*,?[ \t]*(?:#[^\n]*)?$',
    re.M,
)


def patch_file(path: str) -> tuple[int, bool]:
    with open(path, encoding="utf-8", errors="surrogateescape") as f:
        src = f.read()

    updated = src
    replaced = 0
    for pattern, replacement in PATTERNS:
        updated, count = pattern.subn(replacement, updated)
        replaced += count

    if replaced:
        with open(path, "w", encoding="utf-8", errors="surrogateescape") as f:
            f.write(updated)
        print("%s: disabled %d check_defconfig occurrence(s)" % (path, replaced))

    already_disabled = bool(ALREADY_DISABLED_RE.search(updated))
    return replaced, already_disabled


def main() -> int:
    if len(sys.argv) < 2:
        print("usage: %s <starlark-file>..." % sys.argv[0], file=sys.stderr)
        return 2

    existing = [p for p in sys.argv[1:] if os.path.isfile(p)]
    if not existing:
        print("error: none of the target Kleaf files exist", file=sys.stderr)
        return 1

    total_replaced = 0
    any_disabled = False
    for path in existing:
        replaced, already_disabled = patch_file(path)
        total_replaced += replaced
        any_disabled = any_disabled or already_disabled

    if total_replaced == 0:
        if any_disabled:
            print("check_defconfig already disabled")
            return 0
        print(
            "error: no check_defconfig setting found to disable in: %s"
            % ", ".join(existing),
            file=sys.stderr,
        )
        return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())
