#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Build a reproducible wordwatch.koplugin ZIP and its SHA-256 file."""
import hashlib
import sys
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

ROOT = Path(__file__).resolve().parent.parent
PLUGIN = "wordwatch.koplugin"
ALLOWED = {".lua"}


def files():
    # Only the plugin's Lua sources: no settings, databases or test helpers.
    for path in sorted((ROOT / PLUGIN).rglob("*")):
        if path.is_file():
            if path.suffix not in ALLOWED:
                raise SystemExit(f"unexpected file in plugin: {path.relative_to(ROOT)}")
            yield path


def build(out_dir):
    out_dir.mkdir(parents=True, exist_ok=True)
    target = out_dir / f"{PLUGIN}.zip"
    with ZipFile(target, "w") as archive:
        for path in files():
            name = path.relative_to(ROOT).as_posix()
            info = ZipInfo(name, (1980, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            archive.writestr(info, path.read_bytes(), compress_type=ZIP_DEFLATED, compresslevel=9)
    digest = hashlib.sha256(target.read_bytes()).hexdigest()
    (out_dir / f"{PLUGIN}.zip.sha256").write_text(f"{digest}  {target.name}\n")
    return target, digest


if __name__ == "__main__":
    target, digest = build(Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "dist")
    print(f"{digest}  {target}")
