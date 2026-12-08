#!/usr/bin/env python3
"""Select the newest full Windows package from Strada's stable release feed."""

import json
import re
import sys


VERSION = re.compile(r"([0-9]+(?:\.[0-9]+){2,3})(?:-([0-9]+))?")


def latest_release(feed):
    packages = {}
    for asset in feed["Assets"]:
        if asset.get("PackageId") != "Strada" or asset.get("Type") != "Full":
            continue
        version = asset["Version"]
        match = VERSION.fullmatch(version)
        filename = asset["FileName"]
        sha256 = asset["SHA256"].lower()
        if (
            not match
            or filename != f"Strada-{version}-stable-full.nupkg"
            or not re.fullmatch(r"[a-f0-9]{64}", sha256)
        ):
            raise ValueError(f"Unsupported metadata for full package {version!r}")
        numbers = tuple(map(int, match[1].split(".")))
        build = int(match[2] or 0)
        key = numbers + (0,) * (4 - len(numbers)) + (build,)
        release = (version, filename, sha256)
        if key in packages and packages[key] != release:
            raise ValueError(f"Conflicting packages for version {version!r}")
        packages[key] = release
    if not packages:
        raise ValueError("No full Strada packages in the stable feed")
    return packages[max(packages)]


if __name__ == "__main__":
    try:
        print(*latest_release(json.load(sys.stdin)))
    except (KeyError, TypeError, AttributeError, ValueError) as error:
        sys.exit(f"Could not read the Strada release feed: {error}")
