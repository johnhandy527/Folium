#!/bin/sh
# Compiles the netplay bridge additions on the host, against stand-ins that mirror the Cytrus
# signatures they call. The additions live in ../netplay.patch, so they are extracted from there
# instead of being duplicated here.
#
# This checks the logic and the API usage of the patch. It does not build the emulator: the real
# Cytrus headers pull in ENet, Boost, fmt and the rest of the core.
set -e

cd "$(dirname "$0")"

python3 - <<'PY'
import pathlib
import sys

lines = pathlib.Path("../netplay.patch").read_text().split("\n")
added = [line[1:] for line in lines if line.startswith("+") and not line.startswith("+++")]

try:
    start = added.index("// MARK: MULTIPLAYER BEGIN")
    end = added.index("// MARK: MULTIPLAYER END")
except ValueError:
    sys.exit("could not find the multiplayer block in netplay.patch")

pathlib.Path("netplay_body.inc").write_text("\n".join(added[start:end]))
print(f"extracted {end - start} lines from netplay.patch")
PY

"${CXX:-c++}" -std=c++20 -Wall -Wextra -Wno-unused-parameter -I. -o netplay_syntax main.cpp
./netplay_syntax
rm -f netplay_body.inc netplay_syntax
