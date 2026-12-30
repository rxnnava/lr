#!/usr/bin/env python3
"""Packs the project into source.zip at the repository root.

The "Build unsigned iOS IPA" GitHub Actions workflow builds from that archive
(the workflow file itself is kept as uploaded), so run this after changing the
project:

    python scripts/pack_source_zip.py

The archive holds the whole project (ios/, lib/, scripts/, pubspec, ...) with
forward-slash paths and without .git, .github, build output, or the archive
itself.
"""
import os
import stat
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "source.zip")
EXCLUDE_DIRS = {
    ".git", ".github", ".dart_tool", ".idea", "build", "Pods", ".symlinks",
    "ephemeral", "__pycache__", "DerivedData",
}
EXCLUDE_FILES = {"source.zip", ".DS_Store"}
EXCLUDE_SUFFIXES = (".iml",)


def main():
    count = 0
    with zipfile.ZipFile(OUT, "w", zipfile.ZIP_DEFLATED) as zf:
        for base, dirs, files in os.walk(ROOT):
            dirs[:] = sorted(d for d in dirs if d not in EXCLUDE_DIRS)
            for name in sorted(files):
                if name in EXCLUDE_FILES or name.endswith(EXCLUDE_SUFFIXES):
                    continue
                full = os.path.join(base, name)
                rel = os.path.relpath(full, ROOT).replace(os.sep, "/")
                info = zipfile.ZipInfo.from_file(full, rel)
                info.compress_type = zipfile.ZIP_DEFLATED
                mode = 0o755 if rel.endswith(".sh") else 0o644
                info.external_attr = (stat.S_IFREG | mode) << 16
                with open(full, "rb") as fh:
                    zf.writestr(info, fh.read())
                count += 1
    size = os.path.getsize(OUT)
    print(f"Wrote {OUT} ({count} files, {size} bytes)")


if __name__ == "__main__":
    main()
