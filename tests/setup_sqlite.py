#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Fetch the exact LJSQLite3 source shipped in KOReader v2025.08 for desktop tests."""

from hashlib import sha256
from pathlib import Path
from urllib.request import urlopen

BASE_REVISION = "e64da86542f4af5adc8baed05fde048f2bae149c"
URL = (
    f"https://raw.githubusercontent.com/koreader/koreader-base/{BASE_REVISION}/"
    "thirdparty/lua-ljsqlite3/init.lua"
)
SHA256 = "8cfdeecde02c21079c4ec825348831972491d59009ccc69fe9b8a444f994073d"
DESTINATION = Path(__file__).resolve().parents[1] / ".deps/lua-ljsqlite3/init.lua"


def main():
    if DESTINATION.is_file() and sha256(DESTINATION.read_bytes()).hexdigest() == SHA256:
        return
    with urlopen(URL, timeout=30) as response:
        source = response.read()
    if sha256(source).hexdigest() != SHA256:
        raise SystemExit("KOReader SQLite binding failed SHA-256 verification")
    DESTINATION.parent.mkdir(parents=True, exist_ok=True)
    DESTINATION.write_bytes(source)


if __name__ == "__main__":
    main()
