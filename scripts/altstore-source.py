#!/usr/bin/env python3
"""Writes altstore.json, an AltStore and SideStore source listing every GitHub release with an .ipa.

Usage: scripts/altstore-source.py [output]
Needs the gh CLI signed in, or GH_TOKEN set. GITHUB_REPOSITORY picks the repository,
tfourj/MysteryLight by default.

Versions already in the output keep their build number and minimum iOS version, so only new
releases are downloaded. Notes, dates, sizes and links are read from GitHub on every run.
"""

import json
import os
import plistlib
import subprocess
import sys
import tempfile
import urllib.request
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO = os.environ.get("GITHUB_REPOSITORY", "tfourj/MysteryLight")
RAW = f"https://raw.githubusercontent.com/{REPO}/main"
BUNDLE_ID = "com.tfourj.MysteryLight"

DESCRIPTION = (
    "Unofficial third-party client for the Mysterium VPN network. It runs the Mysterium node on "
    "device and connects over WireGuard.\n\n"
    "Requires a paid Apple developer account to sign: free accounts cannot sign the Network "
    "Extension entitlement the VPN needs, so the app installs but cannot connect.\n\n"
    "MysteryLight is not affiliated with, endorsed by or supported by Mysterium Dark, Mysterium "
    "Network or their team."
)


def releases():
    out = subprocess.run(
        ["gh", "api", "--paginate", "--slurp", f"repos/{REPO}/releases"],
        check=True, capture_output=True, text=True,
    ).stdout
    pages = json.loads(out)
    return [release for page in pages for release in page]


def version_key(version):
    return tuple(int(part) if part.isdigit() else 0 for part in version.split("."))


def read_ipa(url):
    """Returns the app's Info.plist and the Info.plists of its extensions."""
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "app.ipa"
        urllib.request.urlretrieve(url, path)
        with zipfile.ZipFile(path) as ipa:
            names = ipa.namelist()
            app = next(n for n in names if n.count("/") == 2 and n.endswith(".app/Info.plist"))
            prefix = app.removesuffix("Info.plist")
            extensions = [
                n for n in names
                if n.startswith(prefix + "PlugIns/") and n.endswith(".appex/Info.plist") and n.count("/") == 4
            ]
            return plistlib.loads(ipa.read(app)), [plistlib.loads(ipa.read(n)) for n in extensions]


def entitlements():
    keys = set()
    for path in sorted((ROOT / "Config").glob("*.entitlements")):
        keys.update(plistlib.loads(path.read_bytes()))
    return sorted(keys)


def main():
    output = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "altstore.json"
    old = json.loads(output.read_text()) if output.exists() else {}
    old_app = next((a for a in old.get("apps", []) if a.get("bundleIdentifier") == BUNDLE_ID), {})
    known = {v["version"]: v for v in old_app.get("versions", [])}
    privacy = old_app.get("appPermissions", {}).get("privacy", {})

    versions = []
    for release in releases():
        if release["draft"] or release["prerelease"]:
            continue
        ipa = next((a for a in release["assets"] if a["name"].endswith(".ipa")), None)
        if not ipa:
            continue
        version = release["tag_name"].removeprefix("v")
        entry = {
            "version": version,
            "date": release["published_at"],
            "localizedDescription": (release["body"] or "").strip(),
            "downloadURL": ipa["browser_download_url"],
            "size": ipa["size"],
        }
        if version in known:
            entry["buildVersion"] = known[version]["buildVersion"]
            entry["minOSVersion"] = known[version]["minOSVersion"]
        else:
            print(f"Reading {ipa['name']}", file=sys.stderr)
            info, extensions = read_ipa(ipa["browser_download_url"])
            entry["buildVersion"] = str(info["CFBundleVersion"])
            entry["minOSVersion"] = str(info["MinimumOSVersion"])
            entry["_privacy"] = {
                key: value
                for plist in [info, *extensions]
                for key, value in plist.items()
                if key.endswith("UsageDescription")
            }
        versions.append(entry)

    versions.sort(key=lambda v: version_key(v["version"]), reverse=True)
    # Privacy descriptions come from the newest release that was read on this run.
    newest_read = next((v for v in versions if "_privacy" in v), None)
    if newest_read and newest_read is versions[0]:
        privacy = newest_read["_privacy"]
    for entry in versions:
        entry.pop("_privacy", None)

    source = {
        "name": "MysteryLight",
        "identifier": f"{BUNDLE_ID}.source",
        "subtitle": "Unofficial iOS client for the Mysterium VPN network",
        "iconURL": f"{RAW}/.github/assets/icon.png",
        "website": f"https://github.com/{REPO}",
        "tintColor": "#984BFF",
        "apps": [
            {
                "name": "MysteryLight",
                "bundleIdentifier": BUNDLE_ID,
                "developerName": "tfourj",
                "subtitle": "Mysterium VPN on iPhone",
                "localizedDescription": DESCRIPTION,
                "iconURL": f"{RAW}/.github/assets/icon.png",
                "tintColor": "#984BFF",
                "category": "utilities",
                "screenshots": [
                    {"imageURL": f"{RAW}/.github/assets/screenshots/{name}.png", "width": 552, "height": 1200}
                    for name in ("onboarding", "home", "account", "settings")
                ],
                "versions": versions,
                "appPermissions": {
                    "entitlements": entitlements(),
                    "privacy": privacy,
                },
            }
        ],
        "news": [],
    }
    output.write_text(json.dumps(source, indent=2, ensure_ascii=False) + "\n")
    print(f"Wrote {output} with {len(versions)} versions", file=sys.stderr)


if __name__ == "__main__":
    main()
