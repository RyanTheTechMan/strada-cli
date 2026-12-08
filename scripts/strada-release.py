#!/usr/bin/env python3
"""Select the newest full Windows package from Strada's stable release feed."""

import argparse
import hashlib
import json
import mmap
import re
import sys
from pathlib import Path

from extract_strada import find_archive


VERSION = re.compile(r"([0-9]+(?:\.[0-9]+){2,3})(?:-([0-9]+))?")


def full_releases(feed):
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
        release = (version, filename, sha256, asset.get("Size"))
        if key in packages and packages[key] != release:
            raise ValueError(f"Conflicting packages for version {version!r}")
        packages[key] = release
    if not packages:
        raise ValueError("No full Strada packages in the stable feed")
    return [packages[key] for key in sorted(packages, reverse=True)]


def latest_release(feed):
    return full_releases(feed)[0][:3]


def select_local_release(feed, source):
    with source.open("rb") as handle, mmap.mmap(handle.fileno(), 0, access=mmap.ACCESS_READ) as data:
        offset = find_archive(data) if data[:2] == b"MZ" else 0
        for version, filename, sha256, size in full_releases(feed):
            if not isinstance(size, int) or not 0 < size <= len(data) - offset:
                continue
            if offset == 0 and size != len(data):
                continue
            with memoryview(data)[offset:offset + size] as package:
                if hashlib.sha256(package).hexdigest() == sha256:
                    return version, filename, sha256, offset, size
    raise ValueError("The local file contains no full package matching Strada's stable feed")


def copy_verified_package(source, destination, offset, size, expected):
    remaining = int(size)
    offset = int(offset)
    if remaining <= 0 or offset < 0:
        raise ValueError("Invalid package size or offset")
    digest = hashlib.sha256()
    with Path(source).open("rb") as handle, Path(destination).open("xb") as output:
        handle.seek(offset)
        while remaining:
            chunk = handle.read(min(remaining, 1024 * 1024))
            if not chunk:
                raise ValueError("The local package is truncated")
            output.write(chunk)
            digest.update(chunk)
            remaining -= len(chunk)
    if digest.hexdigest() != expected:
        raise ValueError("The local package SHA-256 does not match the stable feed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("installer", type=Path, nargs="?")
    parser.add_argument("--copy-verified-package", nargs=5,
                        metavar=("SOURCE", "DESTINATION", "OFFSET", "SIZE", "SHA256"))
    args = parser.parse_args()
    try:
        if args.copy_verified_package:
            copy_verified_package(*args.copy_verified_package)
        else:
            feed = json.load(sys.stdin)
            print(*(select_local_release(feed, args.installer) if args.installer else latest_release(feed)))
    except (OSError, KeyError, TypeError, AttributeError, ValueError) as error:
        sys.exit(f"Could not verify the Strada release: {error}")
