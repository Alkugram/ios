#!/usr/bin/env python3
"""Updates apps.json, the source that AltStore, SideStore, Feather and similar installers read.

    update.py <AlkuGram.ipa> <release.json> [apps.json]

release.json is GitHub's release object (`gh api repos/<repo>/releases/...`). The version, build,
bundle id and permissions come from the IPA itself: installers refuse an app that differs from its source.
"""
import json
import os
import plistlib
import re
import struct
import sys
import zipfile

KEEP_VERSIONS = 10
# Every signer replaces these, so installers leave them out of the comparison.
IGNORED_ENTITLEMENTS = {"application-identifier", "com.apple.developer.team-identifier"}


def entitlements(binary):
    """The entitlements in a thin 64-bit Mach-O's code signature."""
    if struct.unpack_from("<I", binary)[0] != 0xFEEDFACF:
        raise SystemExit("not a thin 64-bit Mach-O")
    count = struct.unpack_from("<I", binary, 16)[0]
    offset = 32
    for _ in range(count):
        command, size = struct.unpack_from("<II", binary, offset)
        if command == 0x1D:  # LC_CODE_SIGNATURE
            start = struct.unpack_from("<I", binary, offset + 8)[0]
            blobs = struct.unpack_from(">I", binary, start + 8)[0]
            for index in range(blobs):
                blob = start + struct.unpack_from(">I", binary, start + 12 + index * 8 + 4)[0]
                magic, length = struct.unpack_from(">II", binary, blob)
                if magic == 0xFADE7171:
                    return plistlib.loads(binary[blob + 8:blob + length])
        offset += size
    return {}


def read_ipa(path):
    rights, privacy, main = set(), {}, None
    with zipfile.ZipFile(path) as ipa:
        names = [n for n in ipa.namelist() if re.fullmatch(r"Payload/[^/]+\.app/(PlugIns/[^/]+\.appex/)?Info\.plist", n)]
        for name in sorted(names, key=len):
            info = plistlib.loads(ipa.read(name))
            if "/PlugIns/" not in name:
                main = info
            binary = ipa.read(os.path.dirname(name) + "/" + info["CFBundleExecutable"])
            rights.update(k for k in entitlements(binary) if k not in IGNORED_ENTITLEMENTS)
            for key, text in info.items():
                if key.endswith("UsageDescription"):
                    privacy.setdefault(key, text)
    if main is None:
        raise SystemExit("no app in " + path)
    return main, sorted(rights), dict(sorted(privacy.items()))


def plain_notes(body):
    """Release notes without Markdown, the title and the line about signing."""
    lines = []
    for line in body.replace("\r", "").split("\n"):
        if line.startswith("## ") or line.startswith("IPA без подписи"):
            continue
        line = re.sub(r"\*\*(.+?)\*\*", r"\1", line)
        lines.append(re.sub(r"^- ", "• ", line))
    return re.sub(r"\n{3,}", "\n\n", "\n".join(lines)).strip()


def main():
    ipa, release_path = sys.argv[1:3]
    target = sys.argv[3] if len(sys.argv) > 3 else "apps.json"
    with open(release_path, encoding="utf-8") as file:
        release = json.load(file)
    assets = [a for a in release["assets"] if a["name"].endswith(".ipa")]
    if len(assets) != 1:
        raise SystemExit("expected one IPA in the release, found %d" % len(assets))
    if os.path.getsize(ipa) != assets[0]["size"]:
        raise SystemExit("the IPA's size differs from the release's")
    info, rights, privacy = read_ipa(ipa)
    with open(target, encoding="utf-8") as file:
        source = json.load(file)
    app = source["apps"][0]
    if info["CFBundleIdentifier"] != app["bundleIdentifier"]:
        raise SystemExit("unexpected bundle id " + info["CFBundleIdentifier"])

    version = {
        "version": info["CFBundleShortVersionString"],
        "buildVersion": info["CFBundleVersion"],
        "date": release["published_at"],
        "localizedDescription": plain_notes(release["body"] or ""),
        "downloadURL": assets[0]["browser_download_url"],
        "size": assets[0]["size"],
        "minOSVersion": info["MinimumOSVersion"],
    }
    if (assets[0].get("digest") or "").startswith("sha256:"):
        version["sha256"] = assets[0]["digest"][7:]
    others = [v for v in app["versions"] if v["buildVersion"] != version["buildVersion"]]
    versions = sorted(others + [version], key=lambda v: v["date"], reverse=True)[:KEEP_VERSIONS]
    app["versions"] = versions
    latest = versions[0]
    if latest is version:
        app["appPermissions"] = {"entitlements": rights, "privacy": privacy}
    # Older installers read only these.
    app.update(version=latest["version"], versionDate=latest["date"], versionDescription=latest["localizedDescription"],
               downloadURL=latest["downloadURL"], size=latest["size"])
    with open(target, "w", encoding="utf-8") as file:
        json.dump(source, file, ensure_ascii=False, indent=2)
        file.write("\n")
    print("apps.json: %s (%s)" % (latest["version"], latest["buildVersion"]))


main()
