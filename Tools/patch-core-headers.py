#!/usr/bin/env python3
"""Apply the header fixes the in-repo cores need to compile with current Clang.

The cores are pinned submodules, so their headers cannot be fixed here directly. These edits are
idempotent and only applied when the exact original text is present.

1. Mandarine's bridge.h includes <chd.h> inside an `extern "C" { }` block. With modules and C++
   interop enabled, Clang rejects a C++ module imported from C language linkage:

       error: import of C++ module 'libchdr' appears within extern "C" language linkage specification

   The include moves above the `extern "C"` block, which is what the rest of the file expects: the
   declarations after it are C++ (namespace chd_reader) and were never meant to be wrapped.

Run: python3 Tools/patch-core-headers.py [--check]
"""

from __future__ import annotations

import argparse
import pathlib
import sys

REPO = pathlib.Path(__file__).resolve().parent.parent

MANDARINE = REPO / "Mandarine" / "System" / "include" / "avocado" / "bridge.h"

BEFORE = """#ifdef __cplusplus
extern "C" {
#endif

#include <chd.h>
"""

AFTER = """#include <chd.h>

#ifdef __cplusplus
extern "C" {
#endif
"""


def patch_mandarine(check: bool) -> str:
    if not MANDARINE.exists():
        return "Mandarine is not checked out, skipped"
    text = MANDARINE.read_text()
    if AFTER in text and BEFORE not in text:
        return "Mandarine bridge.h already has chd.h outside extern \"C\""
    if BEFORE not in text:
        return "Mandarine bridge.h does not match the expected text, left alone"
    if check:
        return "Mandarine bridge.h would move chd.h outside extern \"C\""
    MANDARINE.write_text(text.replace(BEFORE, AFTER, 1))
    return "Mandarine bridge.h: moved <chd.h> out of the extern \"C\" block"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    arguments = parser.parse_args()

    results = [patch_mandarine(arguments.check)]
    for line in results:
        print(f"  {line}")

    return 0 if all("left alone" not in line for line in results) else 1


if __name__ == "__main__":
    sys.exit(main())
