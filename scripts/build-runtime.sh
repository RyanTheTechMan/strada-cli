#!/bin/bash
# Assemble the verified Windows runtime from upstream downloads.
set -Eeuo pipefail
umask 022

repo_dir=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
if (( $# < 6 || $# > 7 )); then
    printf 'Usage: %s NEW_RUNTIME_DIR DOWNLOAD_DIR proxy|stock RELEASE PACKAGE SHA256 [LOCAL_INSTALLER]\n' "$0" >&2
    exit 2
fi

destination=$(realpath -m -- "$1")
downloads=$(realpath -m -- "$2")
mode=$3
release=$4
package_file=$5
package_sha256=$6
installer=${7:-}
case "$mode" in proxy|stock) ;; *) exit 2 ;; esac
version=${release%%+*}
if [[ ! $version =~ ^[0-9]+(\.[0-9]+){2,3}(-[0-9]+)?$ ||
    ! $package_sha256 =~ ^[a-f0-9]{64}$ ||
    $release != "$version+${package_sha256:0:16}" ||
    $package_file != "Strada-$version-stable-full.nupkg" ]]; then
    printf 'Invalid Strada release metadata.\n' >&2
    exit 2
fi
if [[ -e $destination || -L $destination ]]; then
    printf 'Runtime destination already exists: %s\n' "$destination" >&2
    exit 1
fi
mkdir -p -- "$(dirname -- "$destination")" "$downloads"
work_dir=$(mktemp -d -- "$(dirname -- "$destination")/.strada-build.XXXXXXXX")
partial=
trap 'if [[ -n $partial ]]; then rm -f -- "$partial"; fi; rm -rf -- "$work_dir"' EXIT

check_sha() {
    printf '%s  %s\n' "$1" "$2" | sha256sum --check --status
}

fetch() {
    local filename=$1 url=$2 sha=$3
    local cached=$downloads/$filename
    if [[ -f $cached ]] && check_sha "$sha" "$cached"; then
        printf 'Verified cached %s\n' "$filename" >&2
    else
        partial=$(mktemp -- "$downloads/.download.XXXXXXXX")
        printf 'Downloading %s\n' "$filename" >&2
        curl --fail --silent --show-error --location --retry 3 --connect-timeout 15 \
            --proto '=https' --proto-redir '=https' --output "$partial" "$url"
        if ! check_sha "$sha" "$partial"; then
            printf 'Checksum mismatch for %s. Use the pinned upstream release.\n' "$filename" >&2
            exit 1
        fi
        mv -fT -- "$partial" "$cached"
        partial=
    fi
    downloaded=$cached
}

if [[ -z $installer ]]; then
    fetch "$package_file" \
        "https://download.strada.tech/langohr/stable/$package_file" \
        "$package_sha256"
    package=$downloaded
else
    package=$(realpath -- "$installer")
    if ! check_sha "$package_sha256" "$package"; then
        if [[ $package_sha256 != 61db8a5bd41f4450743ab9a65e70a95dfbf0701d5acd4404cba07273ba0f961e ]] ||
            ! check_sha 713d1ca482d7542a007a8da49fb534d40ddf93122addf48906b30175d031ea0a "$package"; then
            printf 'The supplied installer does not match the latest full package for Strada %s.\n' "$version" >&2
            exit 1
        fi
    fi
fi

python3 "$repo_dir/scripts/extract_strada.py" "$package" "$work_dir/extracted"
mkdir -p "$work_dir/runtime/compat"
mv -- "$work_dir/extracted/lib/app" "$work_dir/runtime/app"
app=$work_dir/runtime/app
compat=$work_dir/runtime/compat
proxy_capability=stock
if [[ $mode = proxy ]]; then
    python3 "$repo_dir/scripts/enable-proxy-capability.py" --allow-unknown-build \
        "$app/strada-helper.exe" "$work_dir/strada-helper.exe"
    if [[ -f $work_dir/strada-helper.exe ]]; then
        mv -- "$app/strada-helper.exe" "$work_dir/runtime/strada-helper.stock.exe"
        mv -- "$work_dir/strada-helper.exe" "$app/strada-helper.exe"
        proxy_capability=patched
    fi
fi

fetch wine-10.0.tar.xz https://dl.winehq.org/wine/source/10.0/wine-10.0.tar.xz \
    c5e0b3f5f7efafb30e9cd4d9c624b85c583171d33549d933cd3402f341ac3601
wine_source=$downloaded
fetch wine_10.0~repack-6.debian.tar.xz https://deb.debian.org/debian/pool/main/w/wine/wine_10.0~repack-6.debian.tar.xz \
    2a8343e7da627528a348e591fcf4531a9935512d771f896226b5f375d4898679
wine_debian=$downloaded
printf 'Building the Wine IP Helper DLL\n'
"$repo_dir/scripts/build-wine-iphlpapi.sh" "$wine_source" "$wine_debian" "$app/iphlpapi.dll"

fetch nvidia-libs-v1.0.5.tar.xz https://github.com/SveSop/nvidia-libs/releases/download/v1.0.5/nvidia-libs-v1.0.5.tar.xz \
    17d4fdfc59bdad4e8425fbd75df1f2828b8e7d6f1ef6434881be47447f78f8de
for dll in nvcuda.dll nvcuvid.dll; do
    tar -xJOf "$downloaded" "nvidia-libs-v1.0.5/x64/$dll" > "$compat/$dll"
done

nvenc_commit=9f022e368e2534d8faae428c0687076456ef3da7
fetch "nvenc-$nvenc_commit.tar.gz" "https://codeload.github.com/SveSop/nvenc/tar.gz/$nvenc_commit" \
    54340cff3a55ec38c178d67c9327904c21825c59d7f27d0bcc0ead107b913460
tar -xzf "$downloaded" -C "$work_dir"
printf 'Building the NVENC wrapper\n'
(
    cd "$work_dir/nvenc-$nvenc_commit"
    patch --batch --forward -p1 < "$repo_dir/patches/nvenc-input-formats.patch"
    PATH="/usr/lib/wine:$PATH" meson setup --cross-file build-wine64.txt --buildtype release --strip \
        --prefix "$work_dir/nvenc-install" --libdir x64 build
    ninja -j "${JOBS:-4}" -C build install
)
install -m 0644 -- "$work_dir/nvenc-install/x64/nvencodeapi64.dll.so" "$compat/nvencodeapi64.dll"

nvrtc_archive=cuda_nvrtc-windows-x86_64-12.9.86-archive
fetch "$nvrtc_archive.zip" "https://developer.download.nvidia.com/compute/cuda/redist/cuda_nvrtc/windows-x86_64/$nvrtc_archive.zip" \
    1aa0644fa53c8ca34cdc73db17bcc73530557bdd3f582c7bfdbd7916c8b48f65
for dll in nvrtc64_120_0.dll nvrtc-builtins64_129.dll; do
    unzip -p "$downloaded" "$nvrtc_archive/bin/$dll" > "$app/$dll"
done
unzip -p "$downloaded" "$nvrtc_archive/LICENSE" > "$work_dir/runtime/NVIDIA-NVRTC-LICENSE"

printf '%s %s\n' "$release" "$mode" > "$work_dir/runtime/build"
printf '%s\n' "$package_sha256" > "$work_dir/runtime/package.sha256"
printf '%s\n' "$proxy_capability" > "$work_dir/runtime/proxy-capability"
(
    cd "$work_dir/runtime"
    sha256sum proxy-capability app/strada-helper.exe app/iphlpapi.dll app/nvrtc*.dll compat/*.dll > SHA256SUMS
)
chmod 0755 "$work_dir/runtime"
mv -T -- "$work_dir/runtime" "$destination"
printf 'Prepared Strada runtime at %s\n' "$destination"
