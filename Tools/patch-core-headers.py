#!/usr/bin/env python3
"""Apply the header fixes the in-repo cores need to compile with current Clang.

The cores are pinned submodules, so their headers cannot be fixed here directly. These edits are
idempotent and only applied when the exact original text is present.

1. Mandarine's bridge.h includes <chd.h> inside an `extern "C" { }` block. With modules and C++
   interop enabled, Clang rejects a C++ module imported from C language linkage:

       error: import of C++ module 'libchdr' appears within extern "C" language linkage specification

   The include moves above the `extern "C"` block, which is what the rest of the file expects: the
   declarations after it are C++ (namespace chd_reader) and were never meant to be wrapped.

2. libchdr's own chd.h opens `extern "C" {` and then includes coretypes.h, which includes <stdint.h>.
   With modules on, that include is a C++ module import inside C language linkage:

       chd.h:49:1: error: import of C++ module 'libchdr' appears within extern "C"
       coretypes.h:4:1: error: import of C++ module 'std_stdint_h' appears within extern "C"

   Every header that follows that shape has its includes hoisted above the `extern "C"` opener.
   libchdr lives in the sibling package ../SharedDependencies, which CI clones next to the checkout.

Run: python3 Tools/patch-core-headers.py [--check]
"""

from __future__ import annotations

import argparse
import pathlib
import re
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


SIBLING_DEPENDENCIES = REPO.parent / "SharedDependencies"
LIBCHDR = SIBLING_DEPENDENCIES / "Sources" / "libchdr" / "include"

OPEN_C = re.compile(r'^extern "C" \{$')


def hoist_includes(path: pathlib.Path, check: bool) -> str:
    """Move the includes that follow an `extern "C" {` opener above it."""
    lines = path.read_text().splitlines(keepends=True)
    for index, line in enumerate(lines):
        if not line.startswith("#ifdef __cplusplus"):
            continue
        opening = index + 1
        while opening < len(lines) and not lines[opening].strip():
            opening += 1
        if opening >= len(lines) or not OPEN_C.match(lines[opening].rstrip()):
            continue
        ending = opening + 1
        while ending < len(lines) and not lines[ending].strip():
            ending += 1
        if ending >= len(lines) or not lines[ending].startswith("#endif"):
            continue

        cursor = ending + 1
        includes: list[str] = []
        while cursor < len(lines) and (not lines[cursor].strip() or lines[cursor].startswith("#include")):
            if lines[cursor].startswith("#include"):
                includes.append(lines[cursor])
            cursor += 1
        if not includes:
            continue

        if check:
            return f"{path.name} would hoist {len(includes)} include(s) above extern \"C\""
        block = "".join(lines[index:ending + 1])
        rest = "".join(lines[cursor:])
        head = "".join(lines[:index])
        path.write_text(head + "".join(includes) + "\n" + block + ("\n" if rest and not rest.startswith("\n") else "") + rest)
        return f"{path.name}: hoisted {len(includes)} include(s) above the extern \"C\" opener"
    return ""


def patch_libchdr(check: bool) -> list[str]:
    if not LIBCHDR.is_dir():
        return ["libchdr headers are not cloned next to the checkout, skipped"]
    results = []
    for header in sorted(LIBCHDR.glob("*.h")):
        message = hoist_includes(header, check)
        if message:
            results.append(message)
    return results or [f"libchdr: {len(list(LIBCHDR.glob('*.h')))} header(s) already compile"]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    arguments = parser.parse_args()

    results = [patch_mandarine(arguments.check)] + patch_libchdr(arguments.check)
    for line in results:
        print(f"  {line}")

    return 0 if all("left alone" not in line for line in results) else 1


if __name__ == "__main__":
    sys.exit(main())
