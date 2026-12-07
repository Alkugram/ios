#!/bin/sh
# Copies the Loom modules AlkuGram uses from a Loom checkout (default ~/build/Loom, branch ios-port:
# upstream TelegramMessenger/Loom plus the UIKit host LoomUIKit and the iOS build fixes).
set -e
SRC="${1:-$HOME/build/Loom}"
DST="$(cd "$(dirname "$0")" && pwd)"
python3 "$SRC/Scripts/embed-modules.py"
rm -rf "$DST/Sources"
mkdir -p "$DST/Sources"
for m in LoomAtomic LoomGame LoomWireBytes LoomTiledImport LoomCore LoomCompiler LoomUIKit; do
  cp -R "$SRC/Sources/$m" "$DST/Sources/$m"
done
# Docs (.md, recipes) are tooling only; the loom: modules are embedded as Swift (EmbeddedModules.swift).
rm -rf "$DST/Sources/LoomCompiler/Docs"
( cd "$SRC" && git rev-parse HEAD ) > "$DST/UPSTREAM_REVISION"
echo "Loom copied from $SRC"
