#!/usr/bin/env python3
"""Turn an AlkuGram crash report (copied from the admin panel) into function names.

Usage: tools/alkugram_symbolicate.py report.txt [build]
The build number is read from the report ("build N") when not given. Needs
build-output/dSYMs/AlkuGram-<build>.dSYMs.zip (Make.py keeps the last five builds).
"""
import os
import re
import subprocess
import sys
import tempfile
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FRAME_RE = re.compile(r"^(\d+)\s+(\S+)\s+(0x[0-9a-fA-F]+)\s+(.*)$")


def main() -> None:
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(1)
    text = open(sys.argv[1], encoding="utf-8").read()
    build = sys.argv[2] if len(sys.argv) > 2 else (re.search(r"build[ =](\d+)", text) or [None, None])[1]
    if not build:
        sys.exit("Build number not found; pass it as the second argument")
    images = dict(re.findall(r"(\S+)@(0x[0-9a-fA-F]+)", (re.search(r"images=(.*)", text) or [None, ""])[1] if re.search(r"images=(.*)", text) else ""))
    archive = os.path.join(ROOT, "build-output", "dSYMs", f"AlkuGram-{build}.dSYMs.zip")
    if not os.path.exists(archive):
        sys.exit(f"No dSYMs for build {build}: {archive}")
    with tempfile.TemporaryDirectory() as directory:
        zipfile.ZipFile(archive).extractall(directory)
        dwarf = {}
        for entry in os.listdir(directory):
            name = entry.replace(".framework.dSYM", "").replace(".app.dSYM", "")
            folder = os.path.join(directory, entry, "Contents", "Resources", "DWARF")
            if os.path.isdir(folder) and os.listdir(folder):
                dwarf[name] = os.path.join(folder, os.listdir(folder)[0])
        for line in text.splitlines():
            match = FRAME_RE.match(line.strip())
            if not match or match.group(2) not in dwarf or match.group(2) not in images:
                print(line)
                continue
            result = subprocess.run(
                ["atos", "-o", dwarf[match.group(2)], "-arch", "arm64", "-l", images[match.group(2)], match.group(3)],
                capture_output=True, text=True,
            ).stdout.strip()
            print(f"{match.group(1):<4}{match.group(2):<28}{result or match.group(4)}")


if __name__ == "__main__":
    main()
