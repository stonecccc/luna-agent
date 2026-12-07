#!/usr/bin/env python3
"""Build locally without an Apple identity or provisioning updates; package requires PiRuntime."""
import argparse
import os
from pathlib import Path
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
from sources import refresh
from home_paths import prepare_dsym, scan_home_paths
from package_mac import DELIVERIES, OUT, ROOT, deliver, package

DESTINATIONS = {
    "mac": ("PiLinkMac", "macOS"),
    "ios": ("PiLinkPhone", "iOS"),
    "sim": ("PiLinkPhone", "iOS Simulator"),
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=[*DESTINATIONS, "all", "package", "archive-ios"], default="all", nargs="?")
    action = parser.parse_args().action
    if action == "package" and not os.getenv("PI_LINK_RUNTIME_DIR"):
        parser.error("package requires PI_LINK_RUNTIME_DIR")
    refresh()
    for dest in DESTINATIONS if action == "all" else [{"package": "mac", "archive-ios": "ios"}.get(action, action)]:
        scheme, platform = DESTINATIONS[dest]
        cmd = ["xcodebuild", "-project", "PiLink.xcodeproj", "-scheme", scheme,
               "-configuration", "Release", "-destination", "generic/platform=" + platform,
               "-derivedDataPath", OUT / dest, "-disableAutomaticPackageResolution",
               "-skipPackageUpdates", "-quiet"]
        if dest != "sim":
            cmd.append("CODE_SIGNING_ALLOWED=NO")
        if action == "archive-ios":
            DELIVERIES.mkdir(parents=True, exist_ok=True)
            with tempfile.TemporaryDirectory(prefix=".PiLink-archive-", dir=DELIVERIES) as staging:
                arc = Path(staging) / "PiLinkPhone.xcarchive"
                subprocess.run([*cmd, "-archivePath", arc, "archive"], cwd=ROOT, check=True)
                for dsym in (arc / "dSYMs").glob("*.dSYM"):
                    prepare_dsym(dsym)
                print(deliver(arc))
        else:
            subprocess.run([*cmd, "build"], cwd=ROOT, check=True)
            subdir = {"mac": "Release", "ios": "Release-iphoneos", "sim": "Release-iphonesimulator"}[dest]
            products = OUT / dest / "Build/Products" / subdir
            scan_home_paths(products / "Luna Agent.app")
            prepare_dsym(products / "Luna Agent.app.dSYM")
            if dest == "mac" and os.getenv("PI_LINK_RUNTIME_DIR"):
                package()


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as e:
        sys.exit(str(e))
