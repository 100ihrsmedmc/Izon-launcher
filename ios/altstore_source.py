#!/usr/bin/env python3
"""The AltStore / SideStore source for the iOS port, from this repo's `ios-v*` GitHub releases.

Each release with a `Horizon-<version>.ipa` asset is one version, newest first; its notes
(the Russian half, above `---`) are the version's description. The release step uploads the
result as `altstore.json`, so the source URL is always
https://github.com/<repo>/releases/latest/download/altstore.json
"""
import json
import os
import subprocess
import sys

REPO = sys.argv[1] if len(sys.argv) > 1 else "neosay-dev/horizon-ios"
# The icons and screenshots come from the commit that built the release: a fork need not keep
# upstream's `ios-port` branch, and a branch would drift from the build anyway.
REF = (sys.argv[2] if len(sys.argv) > 2 else os.environ.get("GITHUB_SHA", "ios-port"))
RAW = f"https://raw.githubusercontent.com/{REPO}/{REF}"


def gh(*args):
    return json.loads(subprocess.check_output(["gh", *args, "-R", REPO]))


versions = []
for r in gh("release", "list", "--limit", "100", "--json", "tagName"):
    tag = r["tagName"]
    if not tag.startswith("ios-v"):
        continue
    rel = gh("release", "view", tag, "--json", "tagName,publishedAt,createdAt,body,assets")
    version = tag.removeprefix("ios-v")
    names = (f"IZON-{version}.ipa", f"Horizon-{version}.ipa")
    ipa = next((a for a in rel["assets"] if a["name"] in names), None)
    if ipa is None:
        continue
    notes = (rel.get("body") or "").split("\n---", 1)[0].strip()
    versions.append({
        "version": version,
        "date": rel.get("publishedAt") or rel["createdAt"],
        "localizedDescription": notes,
        "downloadURL": ipa["url"],
        "size": ipa["size"],
        "minOSVersion": "17.0",
    })

versions.sort(key=lambda v: [int(p) if p.isdigit() else p for p in v["version"].split(".")], reverse=True)

source = {
    "name": "IZON",
    "identifier": "dev.neosay.horizon.source",
    "subtitle": "Minecraft Java Edition 26.3 in Rust",
    "description": "An unofficial Horizon port for iOS. The game files come from your own copy of Minecraft: Java Edition.",
    "iconURL": f"{RAW}/ios/Horizon/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png",
    "website": f"https://github.com/{REPO}",
    "tintColor": "#B9A4FF",
    "apps": [{
        "name": "IZON",
        "bundleIdentifier": "dev.neosay.horizon",
        "developerName": "neosay-dev",
        "subtitle": "Minecraft Java Edition 26.3 in Rust",
        "localizedDescription": "Horizon — Minecraft: Java Edition 26.3, rewritten in Rust, on iPhone: "
            "a launcher, touch controls with an editor, a virtual mouse, Horizon's built-in mods. "
            "It needs the game files from your own copy of Java Edition.",
        "iconURL": f"{RAW}/ios/Horizon/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png",
        "tintColor": "#B9A4FF",
        "category": "games",
        "screenshots": [f"{RAW}/docs/media/ios/gameplay.jpg", f"{RAW}/docs/media/ios/settings.jpg"],
        "versions": versions,
        "appPermissions": {
            "entitlements": ["com.apple.developer.kernel.increased-memory-limit",
                             "com.apple.developer.kernel.extended-virtual-addressing"],
            "privacy": {
                "NSLocalNetworkUsageDescription": "Horizon connects to servers and worlds on the local network (LAN).",
                "NSMicrophoneUsageDescription": "Voice chat in game (the Simple Voice Chat mod).",
            },
        },
    }],
    "news": [],
}
json.dump(source, sys.stdout, ensure_ascii=False, indent=2)
print()
