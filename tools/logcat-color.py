#!/usr/bin/env python3
# free signals: https://194-242-56-10.sslip.io/m/gh
"""logcat viewer that colors key material by kind (JcaCryptoTracer).

Usage:
  python3 tools/logcat-color.py                 # spawns: adb logcat -v threadtime
  python3 tools/logcat-color.py -v time         # extra adb logcat args pass through
  python3 tools/logcat-color.py --only          # drop non-FAKESC/JCATrace lines
  python3 tools/logcat-color.py --color         # force ANSI even when piping (e.g. tee)
  adb logcat | python3 tools/logcat-color.py    # stdin mode (e.g. after grep)

The device logger also wraps key bytes in these same colors, so a plain
`adb logcat | grep FAKESC` shows them without this script. This script
strips those codes and repaints, which keeps a single consistent palette
if you also pass `adb logcat -v color`.

  white on red     private keys / EC scalars (the passkey signing key)
  white on magenta ECDH shared secrets
  black on yellow  AES / generated raw keys / keystore passwords
  white on blue    HMAC keys
  black on cyan    public keys
  dim              other FAKESC / JCATrace lines
"""

import os
import re
import subprocess
import sys

RESET = "\033[0m"
PRIVATE = "\033[1;97;41m"
SECRET = "\033[1;97;45m"
SYMMETRIC = "\033[1;30;43m"
HMAC = "\033[1;97;44m"
PUBLIC = "\033[1;30;46m"
DIM = "\033[2m"

ANSI_RE = re.compile(r"\033\[[0-9;]*m")
PRIVATE_RE = re.compile(r"(?i)(privatekey|private key|private scalar)")
SECRET_RE = re.compile(r"(?i)shared secret")
SYM_RE = re.compile(r"(?i)(engineinit key:|raw key|password)")
HMAC_RE = re.compile(r"(?i)hmac:init key:")
PUB_RE = re.compile(r"(?i)(publickey|public key|public exponent|public point)")
ONLY_RE = re.compile(r"FAKESC|JCATrace")


def colorize(line, use_color):
    plain = ANSI_RE.sub("", line)
    if not use_color:
        return plain
    if PRIVATE_RE.search(plain):
        return PRIVATE + plain + RESET
    if SECRET_RE.search(plain):
        return SECRET + plain + RESET
    if SYM_RE.search(plain):
        return SYMMETRIC + plain + RESET
    if HMAC_RE.search(plain):
        return HMAC + plain + RESET
    if PUB_RE.search(plain):
        return PUBLIC + plain + RESET
    if ONLY_RE.search(plain):
        return DIM + plain + RESET
    return plain


def main(argv):
    only = "--only" in argv
    force_color = "--color" in argv
    args = [a for a in argv[1:] if a not in ("--only", "--color")]
    use_color = force_color or os.isatty(sys.stdout.fileno()) \
        or os.environ.get("CLICOLOR_FORCE", "0") != "0"

    if args or not sys.stdin.isatty():
        for line in sys.stdin:
            line = line.rstrip("\n")
            if only and not ONLY_RE.search(ANSI_RE.sub("", line)):
                continue
            print(colorize(line, use_color))
        return 0

    if any(a == "-v" or a.startswith("--format") for a in args):
        cmd = ["adb", "logcat"] + args
    else:
        cmd = ["adb", "logcat", "-v", "threadtime"] + args
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, text=True, errors="replace")
    try:
        for line in proc.stdout:
            line = line.rstrip("\n")
            if only and not ONLY_RE.search(ANSI_RE.sub("", line)):
                continue
            print(colorize(line, use_color))
    except KeyboardInterrupt:
        pass
    finally:
        proc.terminate()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
