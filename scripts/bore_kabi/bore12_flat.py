#!/usr/bin/env python3
"""Rewrite BORE task_struct->bore value accessors for out-of-line pointer storage.

Pairs with bore12_state.py: converts ->bore. to ->bore->, adds NULL guards for
early/OOM tasks, and injects kzalloc/kfree lifecycle hooks in kernel/fork.c and
kernel/sched/bore.c.
"""

import re
import sys

HOPS = re.compile(r"->bore\.")
CTX_LOCAL = re.compile(r"= &([A-Za-z_][A-Za-z0-9_]*->bore);")


def rewrite_generic(src: str, path: str) -> str:
    src, _ = HOPS.subn("->bore->", src)
    src = CTX_LOCAL.sub(r"= \1;", src)
    return src


def rewrite_bore_h(src: str, path: str) -> str:
    src = rewrite_generic(src, path)
    old = "{ return p->bore->penalty >> 8; }"
    new = ("{ return unlikely(!p->bore) ? 0 "
           ": (p->bore->penalty >> 8); }")
    if old in src:
        src = src.replace(old, new, 1)
    elif "unlikely(!p->bore) ? 0" not in src:
        print(f"bore12-flat: {path}: bore_score anchor missing", file=sys.stderr)
        sys.exit(1)
    return src


def rewrite_bore_c(src: str, path: str) -> str:
    src = rewrite_generic(src, path)

    old = ("\tstruct bore_ctx *ctx = p->bore;\n"
           "\tif (ctx->stop_update) return;\n")
    new = ("\tstruct bore_ctx *ctx = p->bore;\n"
           "\tif (unlikely(!ctx)) return;\n"
           "\tif (ctx->stop_update) return;\n")
    if old in src:
        src = src.replace(old, new, 1)
    elif "if (unlikely(!ctx)) return;" not in src:
        print(f"bore12-flat: {path}: update_curr_bore anchor missing",
              file=sys.stderr)
        sys.exit(1)

    old = ("\tstruct bore_ctx *ctx = p->bore;\n"
           "\tu32 new_penalty = binary_smooth(ctx->curr_penalty, "
           "ctx->prev_penalty);\n")
    new = ("\tstruct bore_ctx *ctx = p->bore;\n"
           "\tu32 new_penalty;\n"
           "\tif (unlikely(!ctx)) return;\n"
           "\tnew_penalty = binary_smooth(ctx->curr_penalty, "
           "ctx->prev_penalty);\n")
    if old in src:
        src = src.replace(old, new, 1)
    elif "u32 new_penalty;\n" in src:
        pass
    else:
        print(f"bore12-flat: {path}: restart_burst_bore anchor missing",
              file=sys.stderr)
        sys.exit(1)

    old = ("void bore_note_sleep(struct task_struct *p, u64 now)\n"
           "{\n"
           "\tp->bore->credit_sleep = now;\n"
           "}\n")
    new = ("void bore_note_sleep(struct task_struct *p, u64 now)\n"
           "{\n"
           "\tif (unlikely(!p->bore)) return;\n"
           "\tp->bore->credit_sleep = now;\n"
           "}\n")
    if old in src:
        src = src.replace(old, new, 1)
    elif "void bore_note_sleep(struct task_struct *p, u64 now)" not in src:
        print(f"bore12-flat: {path}: bore_note_sleep anchor missing",
              file=sys.stderr)
        sys.exit(1)

    old = "\tu64 slept = 0, credit = 0;\n"
    new = ("\tu64 slept = 0, credit = 0;\n"
           "\n"
           "\tif (unlikely(!p->bore)) return 0;\n")
    if "if (unlikely(!p->bore)) return 0;" in src:
        pass
    elif old in src:
        src = src.replace(old, new, 1)
    else:
        print(f"bore12-flat: {path}: bore_credit_ns anchor missing",
              file=sys.stderr)
        sys.exit(1)

    old = "{ memset(&p->bore, 0, sizeof(struct bore_ctx)); }"
    new = ("{ if (unlikely(!p->bore)) return; "
           "memset(p->bore, 0, sizeof(struct bore_ctx)); }")
    if old in src:
        src = src.replace(old, new, 1)
    elif "memset(p->bore, 0, sizeof(struct bore_ctx))" not in src:
        print(f"bore12-flat: {path}: reset_task_bore anchor missing",
              file=sys.stderr)
        sys.exit(1)

    old = "\treset_task_bore(&init_task);\n"
    new = ("\tinit_task.bore = kzalloc(sizeof(struct bore_ctx), GFP_KERNEL);\n"
           "\tif (!init_task.bore)\n"
           "\t\tprintk(KERN_ERR \"BORE: init_task bore_ctx alloc failed\\n\");\n"
           "\treset_task_bore(&init_task);\n")
    if "init_task.bore = kzalloc" in src:
        pass
    elif old in src:
        src = src.replace(old, new, 1)
    else:
        print(f"bore12-flat: {path}: sched_init_bore anchor missing",
              file=sys.stderr)
        sys.exit(1)

    old = ("\tif (!static_branch_likely(&sched_bore_key) || "
           "!task_is_bore_eligible(p)) return;\n")
    new = (old +
           "\tif (unlikely(!p->bore || !parent->bore)) return;\n")
    if "if (unlikely(!p->bore || !parent->bore)) return;" in src:
        pass
    elif old in src:
        src = src.replace(old, new, 1)
    else:
        print(f"bore12-flat: {path}: task_fork_bore anchor missing",
              file=sys.stderr)
        sys.exit(1)

    return src


def rewrite_fork_c(src: str, path: str) -> str:
    src = rewrite_generic(src, path)

    old = ("\tp = dup_task_struct(current, node);\n"
           "\tif (!p)\n"
           "\t\tgoto fork_out;\n")
    new = (old +
           "#ifdef CONFIG_SCHED_BORE\n"
           "\tp->bore = NULL;\n"
           "#endif /* CONFIG_SCHED_BORE */\n")
    if "#ifdef CONFIG_SCHED_BORE\n\tp->bore = NULL;\n#endif /* CONFIG_SCHED_BORE */\n" in src:
        pass
    elif old in src:
        src = src.replace(old, new, 1)
    else:
        print(f"bore12-flat: {path}: dup_task_struct anchor missing",
              file=sys.stderr)
        sys.exit(1)

    old = ("#ifdef CONFIG_SCHED_BORE\n"
           "\tif (likely(p->pid))\n"
           "\t\ttask_fork_bore(p, current, clone_flags, p->start_time);\n"
           "#endif /* CONFIG_SCHED_BORE */\n")
    new = ("#ifdef CONFIG_SCHED_BORE\n"
           "\tif (likely(p->pid)) {\n"
           "\t\tp->bore = kzalloc(sizeof(struct bore_ctx), GFP_KERNEL);\n"
           "\t\tif (unlikely(!p->bore))\n"
           "\t\t\tgoto bad_fork_cleanup_bore;\n"
           "\t\ttask_fork_bore(p, current, clone_flags, p->start_time);\n"
           "\t}\n"
           "#endif /* CONFIG_SCHED_BORE */\n")
    if old in src:
        src = src.replace(old, new, 1)
    elif "goto bad_fork_cleanup_bore;" in src:
        pass
    else:
        print(f"bore12-flat: {path}: task_fork_bore call-site anchor missing",
              file=sys.stderr)
        sys.exit(1)

    lbl_anchor = "bad_fork_cancel_cgroup:\n"
    lbl = ("bad_fork_cleanup_bore:\n"
           "#ifdef CONFIG_SCHED_BORE\n"
           "\tkfree(p->bore);\n"
           "\tp->bore = NULL;\n"
           "#endif /* CONFIG_SCHED_BORE */\n"
           + lbl_anchor)
    if lbl_anchor in src and "bad_fork_cleanup_bore:\n" not in src:
        src = src.replace(lbl_anchor, lbl, 1)
    elif "bad_fork_cleanup_bore:\n" in src:
        pass
    else:
        print(f"bore12-flat: {path}: bad_fork_cancel_cgroup label missing",
              file=sys.stderr)
        sys.exit(1)

    anchor = "void free_task(struct task_struct *tsk)\n{\n"
    hook = (anchor +
            "#ifdef CONFIG_SCHED_BORE\n"
            "\tkfree(tsk->bore);\n"
            "\ttsk->bore = NULL;\n"
            "#endif /* CONFIG_SCHED_BORE */\n")
    if anchor in src and "kfree(tsk->bore);" not in src:
        src = src.replace(anchor, hook, 1)
    elif "kfree(tsk->bore);" in src:
        pass
    else:
        print(f"bore12-flat: {path}: free_task anchor missing",
              file=sys.stderr)
        sys.exit(1)

    return src


def main() -> int:
    if len(sys.argv) < 2:
        print("usage: bore12_flat.py <file> [file...]", file=sys.stderr)
        return 2
    for path in sys.argv[1:]:
        with open(path, encoding="utf-8", errors="surrogateescape") as fh:
            src = fh.read()
        orig = src
        if path.endswith("bore.h"):
            src = rewrite_bore_h(src, path)
        elif path.endswith("bore.c"):
            src = rewrite_bore_c(src, path)
        elif path.endswith("fork.c"):
            src = rewrite_fork_c(src, path)
        else:
            src = rewrite_generic(src, path)
        if src != orig:
            with open(path, "w", encoding="utf-8",
                      errors="surrogateescape") as fh:
                fh.write(src)
        hops = len(HOPS.findall(orig))
        print(f"bore12-flat: {path}: {hops} arrow hops rewritten")
    return 0


if __name__ == "__main__":
    sys.exit(main())
