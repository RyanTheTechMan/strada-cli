#!/usr/bin/env python3
"""Extract a Strada Velopack package or installer without executing it.
Uses the ZIP central directory for complete packages and local headers to
diagnose incomplete installers. --allow-partial is for static inspection only.
"""
import argparse
import mmap
from pathlib import Path, PurePosixPath
import struct
import sys
import zipfile
import zlib

HEADER = struct.Struct('<4s5H3I2H')
SIG = b'PK\x03\x04'


def safe_target(root, name):
    path = PurePosixPath(name)
    if path.is_absolute() or '..' in path.parts or '\\' in name or ':' in name:
        raise ValueError(f'Unsafe path: {name!r}')
    return root.joinpath(*path.parts)


def local_header(mm, pos):
    if pos + HEADER.size > len(mm):
        raise ValueError('Truncated ZIP local header')
    sig, version, flags, method, _, _, crc, csize, size, nlen, xlen = HEADER.unpack_from(mm, pos)
    if sig != SIG or not nlen or pos + HEADER.size + nlen + xlen > len(mm):
        raise ValueError(f'Invalid ZIP local header at {pos}')
    name = mm[pos+HEADER.size:pos+HEADER.size+nlen].decode('utf-8' if flags & 2048 else 'cp437')
    start = pos + HEADER.size + nlen + xlen
    return name, flags, method, crc, csize, size, start


def find_archive(mm):
    pos = 0
    while True:
        pos = mm.find(SIG, pos)
        if pos < 0:
            raise ValueError('Embedded Velopack ZIP not found')
        try:
            name, flags, method, crc, csize, size, start = local_header(mm, pos)
            if name == '[Content_Types].xml' and start+csize < len(mm):
                next_name = local_header(mm, start+csize)[0]
                if next_name.lower() == 'strada.nuspec':
                    return pos
        except (ValueError, UnicodeError, struct.error):
            pass
        pos += len(SIG)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('installer', type=Path)
    ap.add_argument('output', type=Path, help='New, empty output directory')
    ap.add_argument('--allow-partial', action='store_true', help='Recover complete entries for inspection only')
    args = ap.parse_args()
    root = args.output
    if root.exists():
        raise ValueError(f'Output already exists: {root}; choose a new directory')
    root.mkdir(parents=True)
    count = 0
    problem = None
    with args.installer.open('rb') as source, mmap.mmap(source.fileno(), 0, access=mmap.ACCESS_READ) as mm:
        # A complete ZIP can also be validated using its central directory.
        try:
            with zipfile.ZipFile(source) as archive:
                entries = archive.infolist()
                if not any(i.filename == 'lib/app/strada-helper.exe' for i in entries):
                    raise zipfile.BadZipFile('Not the Strada application archive')
                for entry in entries:
                    target = safe_target(root, entry.filename)
                    if entry.is_dir():
                        target.mkdir(parents=True, exist_ok=True)
                    else:
                        target.parent.mkdir(parents=True, exist_ok=True)
                        with archive.open(entry) as src, target.open('xb') as dst:
                            while chunk := src.read(1024*1024):
                                dst.write(chunk)
                        count += 1
                print(f'Extracted {count} files (ZIP CRC checks passed).')
                return 0
        except zipfile.BadZipFile as exc:
            if count:
                raise ValueError(f'ZIP error after extracting {count} files: {exc}') from exc
            print(f'Central directory unavailable: {exc}', file=sys.stderr)
        pos = find_archive(mm)
        print(f'Embedded ZIP begins at byte {pos:,}', flush=True)
        while pos + 4 <= len(mm) and mm[pos:pos+4] == SIG:
            name, flags, method, crc, csize, size, start = local_header(mm, pos)
            if flags & (1 | 8 | 64) or csize == 0xffffffff or size == 0xffffffff:
                raise ValueError(f'Unsupported ZIP flags/ZIP64 local header: {name}')
            end = start + csize
            if end > len(mm):
                problem = f'Truncated entry {name} (missing {end-len(mm):,} compressed bytes)'
                break
            raw = mm[start:end]
            if method == 8:
                data = zlib.decompress(raw, -15)
            elif method == 0:
                data = raw
            else:
                raise ValueError(f'Unsupported ZIP compression method {method}: {name}')
            if len(data) != size or zlib.crc32(data) != crc:
                raise ValueError(f'CRC/length mismatch: {name}')
            target = safe_target(root, name)
            if name.endswith('/'):
                target.mkdir(parents=True, exist_ok=True)
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
                with target.open('xb') as dst:
                    dst.write(data)
                count += 1
            pos = end
        if problem is None:
            problem = 'ZIP central directory could not be validated; archive completeness is not established'
    print(f'Recovered {count} complete files (CRC checks passed).', flush=True)
    print(f'WARNING: {problem}', file=sys.stderr)
    if args.allow_partial:
        print('Partial recovery is intended for static inspection only.', file=sys.stderr)
        return 0
    print('Download a complete installer and extract to a new directory before runtime testing.', file=sys.stderr)
    return 2

if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, ValueError, RuntimeError, zlib.error, zipfile.BadZipFile) as exc:
        print(f'Extraction failed: {exc}', file=sys.stderr)
        sys.exit(1)
