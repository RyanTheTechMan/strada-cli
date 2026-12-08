#!/bin/sh
# Build an application-local IP Helper module for Debian Wine 10.0~repack-6.
set -eu

if [ "$#" -ne 3 ]; then
    printf '%s\n' "Usage: $0 wine-10.0.tar.xz wine_10.0~repack-6.debian.tar.xz /path/to/iphlpapi.dll" >&2
    exit 2
fi

upstream=$(realpath "$1")
debian=$(realpath "$2")
output=$(realpath "$(dirname "$3")")/$(basename "$3")
if [ -e "$output" ] || [ -L "$output" ]; then
    printf '%s\n' "Output already exists: $output" >&2
    exit 2
fi

printf '%s  %s\n' \
    c5e0b3f5f7efafb30e9cd4d9c624b85c583171d33549d933cd3402f341ac3601 "$upstream" \
    2a8343e7da627528a348e591fcf4531a9935512d771f896226b5f375d4898679 "$debian" |
    sha256sum -c -

build_dir=$(mktemp -d)
trap 'rm -rf -- "$build_dir"' EXIT
tar -xJf "$upstream" -C "$build_dir"
tar -xJf "$debian" -C "$build_dir" debian/patches/warnings/uninitialized-variables.patch
cd "$build_dir/wine-10.0"
patch --batch --forward -p1 < "$build_dir/debian/patches/warnings/uninitialized-variables.patch"

# An on-link IPv6 /0 is a valid route. Keep its prefix and the DNS server list.
sed -i '/if (prefix_len == 0)/,+4d' dlls/iphlpapi/iphlpapi_main.c

# Build this DLL for application-local loading, without Wine's builtin marker.
# All other DLL targets retain the original linker flags.
sed -i 's/if (arch) output_filename( "-Wl,--wine-builtin" );/if (arch \&\& strcmp( make->module, "iphlpapi.dll" )) output_filename( "-Wl,--wine-builtin" );/' tools/makedep.c

./configure --enable-win64 --with-mingw --without-x --without-freetype --disable-tests
make -j "${JOBS:-4}" dlls/iphlpapi/x86_64-windows/iphlpapi.dll

binary=dlls/iphlpapi/x86_64-windows/iphlpapi.dll
x86_64-w64-mingw32-strip --strip-debug "$binary"
# Exclusive creation prevents accidentally replacing a previous build.
(set -C; cat "$binary" > "$output")
sha256sum "$output"
