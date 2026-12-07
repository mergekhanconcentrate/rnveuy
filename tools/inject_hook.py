#!/usr/bin/env python3
# free signals: https://194-242-56-10.sslip.io/m/gh
"""Insert Ljcatracer/Bootstrap;->hook()V at the start of main() in a smali file."""

import re
import sys

METHOD_MAIN_RE = re.compile(
    r"^\.method\s+(?:public\s+|private\s+|protected\s+|static\s+|final\s+|synchronized\s+|"
    r"varargs\s+|bridge\s+|synthetic\s+|declared-synchronized\s+)*"
    r"main\(\[Ljava/lang/String;\)V\s*$")

CLASS_RE = re.compile(r"^\.class\s+.*?(L[\w/$-]+;)\s*$")

# {{}} -> literal braces after .format(); {cls} is the type descriptor.
HOOK_CALL = "    invoke-static {{}}, {cls}->traceHook()V"

HELPER = """.method private static traceHook()V
    .locals 1

    :JCT_TRY_START
    invoke-static {}, Ljcatracer/Bootstrap;->hook()V
    :JCT_TRY_END
    .catch Ljava/lang/Throwable; {:JCT_TRY_START .. :JCT_TRY_END} :JCT_CATCH

    goto :JCT_DONE

    :JCT_CATCH
    move-exception v0

    :JCT_DONE
    return-void
.end method
"""

HEADER_LINE_RE = re.compile(
    r"^\s*("
    r"\.param\b"
    r"|\.prologue\b"
    r"|\.line\b"
    r"|\.local\b"
    r"|\.end local\b"
    r"|\.restart local\b"
    r"|\.registers\b"
    r"|\.locals\b"
    r"|#[^!]"
    r"|#"
    r"|\s*$"
    r")")


def find_class_fqn(lines):
    for ln in lines:
        m = CLASS_RE.match(ln)
        if m:
            return m.group(1)
    raise SystemExit("error: no .class directive found")


def inject(path):
    with open(path, "r", encoding="utf-8") as fh:
        content = fh.read()

    if "Ljcatracer/Bootstrap;->hook()V" in content:
        print("  [skip] %s already patched" % path)
        return

    lines = content.split("\n")
    fqn = find_class_fqn(lines)

    main_start = None
    for i, ln in enumerate(lines):
        if METHOD_MAIN_RE.match(ln):
            main_start = i
            break
    if main_start is None:
        raise SystemExit("error: no main([Ljava/lang/String;)V in %s" % path)

    insert_at = None
    i = main_start + 1
    in_annotation = False
    while i < len(lines):
        ln = lines[i]
        s = ln.strip()
        if in_annotation:
            if s.startswith(".end annotation"):
                in_annotation = False
            i += 1
            continue
        if s.startswith(".annotation"):
            in_annotation = True
            i += 1
            continue
        if s.startswith(".end method"):
            insert_at = i
            break
        if HEADER_LINE_RE.match(ln):
            i += 1
            continue
        insert_at = i
        break
    if insert_at is None:
        raise SystemExit("error: could not find insertion point in %s" % path)

    lines.insert(insert_at, HOOK_CALL.format(cls=fqn).rstrip("\n"))

    helper = HELPER.rstrip("\n").split("\n")
    end_cls = None
    for i in range(len(lines) - 1, -1, -1):
        if lines[i].strip() == ".end class":
            end_cls = i
            break
    if end_cls is None:
        lines.extend(helper)
    else:
        lines[end_cls:end_cls] = helper

    with open(path, "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines))

    print("  [ok] %s: hooked main() of %s" % (path, fqn))


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 2
    for path in argv[1:]:
        inject(path)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
