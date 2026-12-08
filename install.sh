#!/bin/bash
# Provision a fresh GPU-enabled Debian 13 guest.
set -Eeuo pipefail
umask 022

repo_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
version=2026.12.3-1
mode=proxy
device_name=
installer=
downloads=/var/cache/strada-headless/downloads
state=/var/lib/strada
managed=/opt/strada-headless
config=/etc/strada-headless/strada.env
wine=/usr/lib/wine/wine64

usage() {
    cat <<'USAGE'
Usage: sudo ./install.sh [--name DNS_LABEL] [--stock-helper] [--installer FILE]
                         [--downloads DIRECTORY]

Install Strada in a fresh Debian 13 amd64 LXC with working NVIDIA passthrough.
The default enables the version-pinned proxy capability fix. Use --stock-helper
to keep the official Windows executable unchanged.
USAGE
}

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

while (( $# )); do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --stock-helper) mode=stock; shift ;;
        --name|--installer|--downloads)
            (( $# >= 2 )) && [[ -n $2 && $2 != --* ]] || fail "Missing value for $1"
            case "$1" in
                --name) device_name=$2 ;;
                --installer) installer=$2 ;;
                --downloads) downloads=$2 ;;
            esac
            shift 2 ;;
        *) usage >&2; fail "Unknown argument: $1" ;;
    esac
done

(( EUID == 0 )) || fail "Run the installer as root inside the LXC."
. /etc/os-release
[[ $ID = debian && $VERSION_ID = 13 && $(dpkg --print-architecture) = amd64 ]] ||
    fail "This build requires Debian 13 amd64."
[[ -d /run/systemd/system ]] || fail "Start the guest with systemd before installing Strada."
if [[ -n $device_name && ! $device_name =~ ^[[:alnum:]]([[:alnum:]-]{0,61}[[:alnum:]])?$ ]]; then
    fail "The device name must be a single DNS label using ASCII letters, numbers, or hyphens."
fi
if [[ -n $device_name && $device_name = *[^a-zA-Z0-9-]* ]]; then
    fail "The device name must be ASCII."
fi

exec 9>/run/lock/strada-headless-install.lock
flock -n 9 || fail "Another Strada installer is already running."

marker=$managed/install
runtime=$managed/releases/$version-$mode
if [[ -f $marker ]]; then
    read -r installed_version installed_mode installed_name < "$marker"
    [[ $installed_version = "$version" && $installed_mode = "$mode" ]] ||
        fail "A different installer-managed build is present. Its registration and config have been preserved."
    [[ -z $device_name || $device_name = "$installed_name" ]] ||
        fail "For an existing installation, change STRADA_WINDOWS_DNS_HOSTNAME in $config."
    device_name=$installed_name
elif [[ -e $config || -e /etc/systemd/system/strada.service || -e $state/wineprefix ||
        -e $state/data || -e /usr/local/libexec/strada-headless ]] ||
     systemctl cat strada.service >/dev/null 2>&1; then
    fail "An existing Strada installation was found. This installer only provisions a fresh guest."
fi
if command -v nvidia-smi >/dev/null; then
    nvidia-smi -L || fail "The NVIDIA GPU is unavailable inside this guest."
else
    fail "nvidia-smi is missing. Set up NVIDIA device and library access in this guest first."
fi
for lib in libcuda.so.1 libnvidia-encode.so.1 libnvcuvid.so.1; do
    ldconfig -p | awk -v lib="$lib" '$1 == lib && /x86-64/ { found = 1 } END { exit !found }' ||
        fail "The guest cannot find $lib. Complete the existing NVIDIA setup first."
done

if [[ ! -f $runtime/build ]]; then
    printf 'Installing Debian Wine and build dependencies\n'
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        wine64 libwine wine64-tools libwine-dev xvfb xauth procps util-linux coreutils \
        ca-certificates curl python3 unzip xz-utils \
        gcc g++ libc6-dev make binutils bison flex patch gettext gcc-mingw-w64-x86-64-posix \
        meson ninja-build
fi
[[ $(dpkg-query -W -f='${Version}' wine64) = 10.0~repack-6 ]] ||
    fail "This build needs Debian Wine 10.0~repack-6. Check the compatibility notes before changing Wine."

if ! id strada >/dev/null 2>&1; then
    useradd --system --user-group --home-dir "$state" --shell /usr/sbin/nologin strada
fi
[[ $(getent passwd strada | cut -d: -f6) = "$state" ]] ||
    fail "The existing strada account uses a different home directory."
for group in video render; do
    if getent group "$group" >/dev/null && ! id -Gn strada | tr ' ' '\n' | grep -Fxq "$group"; then
        usermod -aG "$group" strada
    fi
done
runuser -u strada -- nvidia-smi -L || fail "The strada service user cannot access the NVIDIA GPU."

install -d -m 0755 "$managed"
if [[ ! -f $marker ]]; then
    (set -C; printf '%s %s %s\n' "$version" "$mode" "$device_name" > "$marker")
fi
if [[ ! -f $runtime/build ]]; then
    "$repo_dir/scripts/build-runtime.sh" "$runtime" "$downloads" "$mode" "$installer"
fi
if [[ $(cat "$runtime/build") != "$version $mode" ]]; then
    fail "The installed runtime build marker does not match."
fi
(cd "$runtime" && sha256sum --check --status SHA256SUMS) || fail "Installed runtime checksum mismatch."

install -d -m 0750 -o strada -g strada "$state"
for directory in data cache logs home; do
    install -d -m 0700 -o strada -g strada "$state/$directory"
done
wine_env=(HOME="$state" WINEPREFIX="$state/wineprefix" WINEARCH=win64 WINEDLLOVERRIDES=mscoree,mshtml= WINEDEBUG=-all)
if [[ ! -f $state/wineprefix/system.reg || ! -f $state/wineprefix/drive_c/windows/system32/kernel32.dll ]]; then
    printf 'Initializing the dedicated Wine prefix\n'
    runuser -u strada -- env "${wine_env[@]}" xvfb-run -a -s '-screen 0 1280x720x24 -nolisten tcp' "$wine" wineboot.exe -u
    runuser -u strada -- env "${wine_env[@]}" /usr/lib/wine/wineserver64 -k
fi
for dll in nvcuda.dll nvcuvid.dll nvencodeapi64.dll; do
    target=$state/wineprefix/drive_c/windows/system32/$dll
    if [[ -L $target && $(readlink -- "$target") = "$runtime/compat/$dll" ]]; then
        continue
    fi
    [[ ! -e $target && ! -L $target ]] || fail "Refusing to replace the existing $target."
    runuser -u strada -- ln -s -- "$runtime/compat/$dll" "$target"
done

install -d -m 0755 /etc/strada-headless
if [[ ! -e $config ]]; then
    app_path="Z:${runtime//\//\\}\\app"
    cache_path="Z:${state//\//\\}\\cache"
    config_tmp=$(mktemp -- /etc/strada-headless/.strada.env.XXXXXXXX)
    trap 'rm -f -- "$config_tmp"' EXIT
    cat > "$config_tmp" <<CONFIG
HOME=$state
WINEPREFIX=$state/wineprefix
WINEARCH=win64
STRADA_STATE_DIR=$state
STRADA_APP_DIR=$runtime/app
STRADA_WINE64=$wine
STRADA_WINDOWS_DNS_HOSTNAME=$device_name
WINEDLLOVERRIDES='mscoree,mshtml=;iphlpapi=n,b;nvcuda,nvcuvid,nvencodeapi64=n'
WINEDEBUG=fixme-all
STRADA_LOG=info
GST_REGISTRY='$cache_path\gstreamer-$version-$mode.bin'
GST_CUDA_NVRTC_LIBNAME='$app_path\nvrtc64_120_0.dll'
CONFIG
    mv -nT -- "$config_tmp" "$config"
fi
"$repo_dir/scripts/install-strada-service.sh"
systemctl daemon-reload
systemctl enable --now strada.service
/usr/local/bin/strada-headlessctl status

cat <<'NEXT'

Strada is installed. For first-time OAuth access, see the sign-in section
in docs/installation.md. After signing in, export a media directory with
  sudo strada-headlessctl share /path/to/media
NEXT
