#!/usr/bin/env python3
"""Build a source-only Strada headless installation archive."""

import argparse
import gzip
from io import BytesIO
from pathlib import Path
import tarfile


FILES = {
    "README.md",
    "bootstrap.sh",
    "config/strada.env.example",
    "docs/compatibility.md",
    "docs/installation.md",
    "install.sh",
    "patches/nvenc-input-formats.patch",
    "patches/strada-proxy-capability.json",
    "patches/wine-iphlpapi.patch",
    "scripts/build-runtime.sh",
    "scripts/build-wine-iphlpapi.sh",
    "scripts/cache-strada.sh",
    "scripts/deployment.sh",
    "scripts/enable-proxy-capability.py",
    "scripts/extract_strada.py",
    "scripts/gst-encoder-probe.go",
    "scripts/install-strada-service.sh",
    "scripts/package-strada-headless.py",
    "scripts/strada-agent",
    "scripts/strada-cli",
    "scripts/strada-release.py",
    "scripts/update-strada.sh",
    "scripts/wine-network-probe.go",
}
EXECUTABLES = {
    "bootstrap.sh",
    "install.sh",
    "scripts/build-runtime.sh",
    "scripts/build-wine-iphlpapi.sh",
    "scripts/cache-strada.sh",
    "scripts/enable-proxy-capability.py",
    "scripts/extract_strada.py",
    "scripts/install-strada-service.sh",
    "scripts/package-strada-headless.py",
    "scripts/strada-agent",
    "scripts/strada-cli",
    "scripts/update-strada.sh",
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
                    entry = tarfile.TarInfo(f"strada-cli/{dest}")
                    entry.mode = 0o755 if dest in EXECUTABLES else 0o644
                    entry.size = len(contents)
                    archive.addfile(entry, BytesIO(contents))


if __name__ == "__main__":
    main()
