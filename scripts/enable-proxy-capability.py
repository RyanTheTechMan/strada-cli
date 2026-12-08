#!/usr/bin/env python3
"""Build the proxy-capability variant of Strada 2026.12.3-1."""

import argparse
import hashlib
from pathlib import Path
import struct


STOCK_SHA256 = "14bb1061c404451559c48f139dac15297c9201f080fee5413f592755c7e0ecf8"
PATCHED_SHA256 = "6b3b9700b2a0759668197aa5334b24b0b21e3f48a0c1f3ba9bfa1441f45338d1"
REMOVAL_RVA = 0x64B9DF9
NEXT_REMOVAL_RVA = 0x64B9EFA


def patch_helper(stock):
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
    if not address <= REMOVAL_RVA < NEXT_REMOVAL_RVA < address + size:
        raise ValueError("Unexpected addresses for the capability removals")

    offset = raw + REMOVAL_RVA - address
    successor = raw + NEXT_REMOVAL_RVA - address
    if (stock[offset:offset + 7] != bytes.fromhex("48 8d 15 20 7f a4 00")
            or stock[successor:successor + 7] != bytes.fromhex("48 8d 15 20 7e a4 00")):
        raise ValueError("The capability function does not match the verified build")
    # Skip the removal of proxy capability 0x10. The 0x12 removal still runs.
    displacement = NEXT_REMOVAL_RVA - (REMOVAL_RVA + 5)
    jump = b"\xe9" + struct.pack("<i", displacement) + b"\x90\x90"
    result = stock[:offset] + jump + stock[offset + len(jump):]
    if hashlib.sha256(result).hexdigest() != PATCHED_SHA256:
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
        stock = args.stock.read_bytes()
        if hashlib.sha256(stock).hexdigest() != STOCK_SHA256:
            if args.allow_unknown_build:
                print("Using the official executable. No verified proxy patch matches this build.")
                return
            raise ValueError("Only the verified Strada 2026.12.3-1 helper can be patched")
        result = patch_helper(stock)
        with args.output.open("xb") as output:
            output.write(result)
    except (OSError, ValueError) as error:
        parser.exit(1, f"Proxy capability patch failed: {error}\n")


if __name__ == "__main__":
    main()
