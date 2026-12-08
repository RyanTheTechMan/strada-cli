# Shared setup for install.sh and the installed CLI.
wine_version=10.0~repack-6
strada_download_url=https://download.strada.tech/langohr/stable

downloads=/var/cache/strada-headless/downloads
state=/var/lib/strada
managed=/opt/strada-headless
marker=$managed/install
config=/etc/strada-headless/strada.env
wine=/usr/lib/wine/wine64
compat_dlls=(nvcuda.dll nvcuvid.dll nvencodeapi64.dll)

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

require_guest() {
    (( EUID == 0 )) || fail "Run this command as root on the Debian installation."
    . /etc/os-release
    [[ $ID = debian && $VERSION_ID = 13 && $(dpkg --print-architecture) = amd64 ]] ||
        fail "This build requires Debian 13 amd64."
    [[ -d /run/systemd/system ]] || fail "Start the guest with systemd first."
}

confirm_default_yes() {
    local answer
    if [[ ! -t 0 || ${assume_yes:-false} = true ]]; then
        return 0
    fi
    while true; do
        read -r -p "$1 [Y/n] " answer || return 1
        case "${answer,,}" in
            ''|y|yes) return 0 ;;
            n|no) return 1 ;;
        esac
        printf '%s\n' 'Answer yes or no.' >&2
    done
}

lock_deployment() {
    exec 9>/run/lock/strada-headless-install.lock
    flock -n 9 || fail "A Strada install, update, or configuration change is already running."
}

validate_device_name() {
    local LC_ALL=C
    [[ $1 =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ ]] ||
        fail "Use a single DNS label of up to 63 ASCII letters, numbers, or hyphens for the device name."
}

replace_file() {
    local source=$1 destination=$2 temporary
    temporary=$(mktemp -- "${destination%/*}/.strada-cli.XXXXXXXX") || return 1
    if ! cp -p -- "$source" "$temporary" || ! mv -fT -- "$temporary" "$destination"; then
        rm -f -- "$temporary"
        return 1
    fi
}

require_wine() {
    [[ $(dpkg-query -W -f='${Version}' wine64) = "$wine_version" ]] ||
        fail "This build needs Debian Wine $wine_version. See docs/compatibility.md."
}

resolve_release() {
    local metadata
    metadata=$(curl --fail --silent --show-error --location --retry 3 \
        --connect-timeout 15 --max-time 60 --proto '=https' --proto-redir '=https' \
        "$strada_download_url/releases.stable.json" |
        python3 "$repo_dir/scripts/strada-release.py") ||
        fail "Could not determine Strada's latest stable release."
    read -r version package_file package_sha256 <<< "$metadata"
    release=$version+${package_sha256:0:16}
    printf 'Latest Strada stable release: %s\n' "$version"
}

prepare_runtime() {
    if [[ ! -f $runtime/build ]]; then
        "$repo_dir/scripts/build-runtime.sh" "$runtime" "$downloads" "$mode" \
            "$release" "$package_file" "$package_sha256" "$installer"
    fi
    [[ $(cat "$runtime/build") = "$release $mode" &&
        $(cat "$runtime/package.sha256") = "$package_sha256" ]] ||
        fail "The runtime build marker does not match $release $mode."
    (cd "$runtime" && sha256sum --check --status SHA256SUMS) ||
        fail "Runtime checksum mismatch in $runtime."
}

report_proxy_mode() {
    if [[ $mode = proxy && $(cat "$runtime/proxy-capability") = stock ]]; then
        printf '%s\n' "Strada $version uses the official proxy behavior for this build."
    fi
}
