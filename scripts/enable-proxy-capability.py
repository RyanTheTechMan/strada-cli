#!/usr/bin/env python3
"""Apply the verified proxy-capability patch to a Strada Windows helper."""

import argparse
import hashlib
import json
from pathlib import Path
import struct


PATCH_FILE = Path(__file__).resolve().parents[1] / "patches/strada-proxy-capability.json"


def patch_helper(stock, patch):
    removal_rva = int(patch["removal_rva"], 16)
    next_removal_rva = int(patch["next_removal_rva"], 16)
    pe = struct.unpack_from("<I", stock, 0x3C)[0]
    if stock[pe:pe + 6] != b"PE\0\0\x64\x86":
        raise ValueError("Expected an x86-64 PE image")
    section_count = struct.unpack_from("<H", stock, pe + 6)[0]
    optional_size = struct.unpack_from("<H", stock, pe + 20)[0]
    first_section = pe + 24 + optional_size
    for index in range(section_count):
        section = first_section + 40 * index
        if stock[section:section + 8] == b".text\0\0\0":
            address, size, raw = struct.unpack_from("<III", stock, section + 12)
            break
    else:
        raise ValueError("The PE image has no .text section")
    if not address <= removal_rva < next_removal_rva < address + size:
        raise ValueError("Unexpected addresses for the capability removals")

    offset = raw + removal_rva - address
    successor = raw + next_removal_rva - address
    if (stock[offset:offset + 7] != bytes.fromhex(patch["expected_removal"])
            or stock[successor:successor + 7] != bytes.fromhex(patch["expected_next_removal"])):
        raise ValueError("The capability function does not match the verified build")
    # Skip the removal of proxy capability 0x10. The 0x12 removal still runs.
    displacement = next_removal_rva - (removal_rva + 5)
    jump = b"\xe9" + struct.pack("<i", displacement) + b"\x90\x90"
    result = stock[:offset] + jump + stock[offset + len(jump):]
    if hashlib.sha256(result).hexdigest() != patch["patched_sha256"]:
        raise ValueError("Unexpected patched image checksum")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--allow-unknown-build", action="store_true",
                        help="Keep an unfamiliar executable unchanged by producing no output file")
    parser.add_argument("stock", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    try:
        patch = json.loads(PATCH_FILE.read_text())
        stock = args.stock.read_bytes()
        if hashlib.sha256(stock).hexdigest() != patch["stock_sha256"]:
            if args.allow_unknown_build:
                print("Using the official executable. No verified proxy patch matches this build.")
                return
            raise ValueError(f"Only the verified Strada {patch['version']} helper can be patched")
        result = patch_helper(stock, patch)
        with args.output.open("xb") as output:
            output.write(result)
    except (OSError, KeyError, ValueError, struct.error) as error:
        parser.exit(1, f"Proxy capability patch failed: {error}\n")


if __name__ == "__main__":
    main()
