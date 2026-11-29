#!/usr/bin/env python3

import re
import sys


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: %s BUILD.bazel" % sys.argv[0], file=sys.stderr)
        return 2

    path = sys.argv[1]
    with open(path, encoding="utf-8", errors="surrogateescape") as f:
        src = f.read()

    total = src.count("kmi_symbol_list_strict_mode")

    src = re.sub(
        r"^[ \t]*kmi_symbol_list_strict_mode[ \t]*=[ \t]*(?:True|False),[ \t]*\n",
        "",
        src,
        flags=re.M,
    )
    src = re.sub(
        r'^[ \t]*"kmi_symbol_list_strict_mode"[ \t]*:[ \t]*(?:True|False),[ \t]*\n',
        "",
        src,
        flags=re.M,
    )
    src = re.sub(
        r"^[ \t]*kmi_symbol_list_strict_mode[ \t]*=[ \t]*select\(\{.*?\}\),[ \t]*\n",
        "",
        src,
        flags=re.M | re.S,
    )

    removed = total - src.count("kmi_symbol_list_strict_mode")
    with open(path, "w", encoding="utf-8", errors="surrogateescape") as f:
        f.write(src)
    print("BUILD.bazel: removed %d kmi_symbol_list_strict_mode occurrence(s)" % removed)
    return 0


if __name__ == "__main__":
    sys.exit(main())
