#!/usr/bin/env python3
"""Build a source-only Strada headless installation archive."""

import argparse
import gzip
from io import BytesIO
from pathlib import Path
import tarfile


FILES = {
    "README.md",
    "config/strada.env.example",
    "docs/compatibility.md",
    "docs/installation.md",
    "install.sh",
    "patches/nvenc-input-formats.patch",
    "scripts/build-runtime.sh",
    "scripts/build-wine-iphlpapi.sh",
    "scripts/deployment.sh",
    "scripts/enable-proxy-capability.py",
    "scripts/extract_strada.py",
    "scripts/gst-encoder-probe.go",
    "scripts/install-strada-service.sh",
    "scripts/package-strada-headless.py",
    "scripts/strada-headless",
    "scripts/strada-headlessctl",
    "scripts/strada-release.py",
    "scripts/wine-network-probe.go",
    "systemd/strada.service",
    "update.sh",
}
EXECUTABLES = {
    "install.sh",
    "scripts/build-runtime.sh",
    "scripts/build-wine-iphlpapi.sh",
    "scripts/enable-proxy-capability.py",
    "scripts/extract_strada.py",
    "scripts/install-strada-service.sh",
    "scripts/package-strada-headless.py",
    "scripts/strada-headless",
    "scripts/strada-headlessctl",
    "update.sh",
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    root = Path(__file__).resolve().parent.parent
    sources = [(name, (root / name).read_bytes()) for name in sorted(FILES)]

    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("xb") as output:
        with gzip.GzipFile(fileobj=output, filename="", mode="wb", mtime=0) as compressed:
            with tarfile.open(fileobj=compressed, mode="w") as archive:
                for dest, contents in sources:
                    entry = tarfile.TarInfo(f"strada-headless/{dest}")
                    entry.mode = 0o755 if dest in EXECUTABLES else 0o644
                    entry.size = len(contents)
                    archive.addfile(entry, BytesIO(contents))


if __name__ == "__main__":
    main()
