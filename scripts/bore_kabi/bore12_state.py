#!/usr/bin/env python3
"""Relocate BORE's inline struct bore_ctx out of task_struct for GKI 6.12 KMI.

Replacing the KABI reserve union with an out-of-line pointer in KABI slot 8 via
ANDROID_KABI_USE() prevents gendwarfksyms/genksyms from changing module_layout
CRCs when vendor modules expect stock task_struct layout.
"""

import sys

MARK = "/* bore-kabi: bore_ctx lives out-of-line; task_struct slot 8 = pointer */"

OLD = (
    "#ifdef CONFIG_SCHED_BORE\n"
    "\tunion {\n"
    "\t\tstruct bore_ctx bore;\n"
    "\t\tstruct {\n"
    "\t\t\tANDROID_KABI_RESERVE(3);\n"
    "\t\t\tANDROID_KABI_RESERVE(4);\n"
    "\t\t\tANDROID_KABI_RESERVE(5);\n"
    "\t\t\tANDROID_KABI_RESERVE(6);\n"
    "\t\t\tANDROID_KABI_RESERVE(7);\n"
    "\t\t};\n"
    "\t};\n"
    "#else\n"
    "\tANDROID_KABI_RESERVE(3);\n"
    "\tANDROID_KABI_RESERVE(4);\n"
    "\tANDROID_KABI_RESERVE(5);\n"
    "\tANDROID_KABI_RESERVE(6);\n"
    "\tANDROID_KABI_RESERVE(7);\n"
    "#endif\n"
    "\tANDROID_KABI_RESERVE(8);\n"
)

NEW = (
    "\tANDROID_KABI_RESERVE(3);\n"
    "\tANDROID_KABI_RESERVE(4);\n"
    "\tANDROID_KABI_RESERVE(5);\n"
    "\tANDROID_KABI_RESERVE(6);\n"
    "\tANDROID_KABI_RESERVE(7);\n"
    "#ifdef CONFIG_SCHED_BORE\n"
    "\t" + MARK + "\n"
    "\tANDROID_KABI_USE(8, struct bore_ctx *bore);\n"
    "#else\n"
    "\tANDROID_KABI_RESERVE(8);\n"
    "#endif\n"
)


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: bore12_state.py <sched.h>", file=sys.stderr)
        return 2
    path = sys.argv[1]
    with open(path) as f:
        src = f.read()

    if MARK in src:
        print("bore12-state: already relocated; nothing to do")
        return 0

    if "struct bore_ctx {" not in src:
        print("bore12-state: struct bore_ctx missing (BORE patch not applied?)",
              file=sys.stderr)
        return 1

    if src.count(OLD) != 1:
        print(f"bore12-state: found {src.count(OLD)} union-in-reserves blocks "
              "(expected 1); BORE patch shape changed", file=sys.stderr)
        return 1

    with open(path, "w") as f:
        f.write(src.replace(OLD, NEW, 1))
    print("bore12-state: bore_ctx moved out-of-line, task_struct slot 8 = pointer")
    return 0


if __name__ == "__main__":
    sys.exit(main())
