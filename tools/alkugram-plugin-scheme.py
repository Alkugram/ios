#!/usr/bin/env python3
"""Rewrites the TL scheme that plugins' Telegram requests are encoded with (`AlkuGramTLScheme.swift`).

It is a gzipped copy of `TelegramApi/swift_scheme.tl`, so run this after every change of that file (a new API layer).
With an old copy, answers with a changed constructor (`message`, `user`, ...) fail to decode and every such plugin
request returns TL_PARSING_ERROR. `--check` only compares the two.
"""

import base64
import gzip
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCHEME = os.path.join(ROOT, "submodules/TelegramApi/swift_scheme.tl")
LAYER = os.path.join(ROOT, "submodules/TelegramCore/Sources/State/Serialization.swift")
TARGET = os.path.join(ROOT, "submodules/TelegramUI/Sources/AlkuGramTLScheme.swift")
PART_LENGTH = 120


def embedded(text):
    parts = re.findall(r'^        "([A-Za-z0-9+/=]+)",?$', text, re.M)
    return gzip.decompress(base64.b64decode("".join(parts))).decode("utf-8")


def layer():
    with open(LAYER, encoding="utf-8") as file:
        return re.search(r"func currentLayer\(\) -> UInt \{\s*return (\d+)", file.read()).group(1)


def rendered(scheme):
    data = base64.b64encode(gzip.compress(scheme.encode("utf-8"), 9, mtime=0)).decode("ascii")
    parts = "\n".join('        "%s",' % data[i:i + PART_LENGTH] for i in range(0, len(data), PART_LENGTH))
    return """import Foundation

/// Gzipped layer-%s TL scheme used to encode plugin API calls: a copy of `TelegramApi/swift_scheme.tl`. Regenerate it
/// with `tools/alkugram-plugin-scheme.py` whenever that file changes, or answers carrying a changed constructor
/// (`user`, `channel`, …) fail to decode and every such call returns TL_PARSING_ERROR.
enum AlkuGramTLScheme {
    static let gzippedBase64: String = parts.joined()
    private static let parts = [
%s
    ]
}
""" % (layer(), parts)


def main():
    with open(SCHEME, encoding="utf-8") as file:
        scheme = file.read()
    with open(TARGET, encoding="utf-8") as file:
        current = embedded(file.read())
    if current == scheme:
        print("AlkuGramTLScheme.swift is up to date")
        return 0
    if "--check" in sys.argv[1:]:
        print("AlkuGramTLScheme.swift is not the current TL scheme: run tools/alkugram-plugin-scheme.py")
        return 1
    with open(TARGET, "w", encoding="utf-8") as file:
        file.write(rendered(scheme))
    print("AlkuGramTLScheme.swift rewritten for layer %s" % layer())
    return 0


if __name__ == "__main__":
    sys.exit(main())
