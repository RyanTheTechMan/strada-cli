# Shared setup for install.sh and update.sh.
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
    (( EUID == 0 )) || fail "Run this command as root inside the LXC."
    . /etc/os-release
    [[ $ID = debian && $VERSION_ID = 13 && $(dpkg --print-architecture) = amd64 ]] ||
        fail "This build requires Debian 13 amd64."
    [[ -d /run/systemd/system ]] || fail "Start the guest with systemd first."
}

lock_deployment() {
    exec 9>/run/lock/strada-headless-install.lock
    flock -n 9 || fail "A Strada install or update is already running."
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
