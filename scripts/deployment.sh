# Shared setup for install.sh and the installed CLI.
wine_version=10.0~repack-6
strada_download_url=https://download.strada.tech/langohr/stable

downloads=/var/cache/strada-headless/downloads
state=/var/lib/strada
managed=/opt/strada-cli
legacy_managed=/opt/strada-headless
if [[ ! -e $managed/install && ! -L $managed/install &&
    ( -e $legacy_managed/install || -L $legacy_managed/install ) ]]; then
    managed=$legacy_managed
fi
marker=$managed/install
service_account=$managed/service-account
config=/etc/strada-headless/strada.env
account_client=${config%/*}/account-client.exe
unit_dir=/etc/systemd/system
service_unit=strada-agent.service
legacy_unit=strada.service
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

print_login_command() {
    if [[ -f $account_client ]]; then
        printf '%s\n' 'To log in later, run' '  strada-cli login'
    else
        printf '%s\n' 'To log in later, supply a Windows account client and run' \
            '  strada-cli login /path/to/account-client.exe'
    fi
}

print_signed_in_commands() {
    cat <<'COMMANDS'

Move your Strada cache, proxies, and pinned files to another drive
  strada-cli cache move '/mnt/fast-storage/Strada Cache'

Share a folder
  strada-cli share '/mnt/media/Project Test'

Find more commands at https://github.com/RyanTheTechMan/strada-cli
COMMANDS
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

validate_account_name() {
    local LC_ALL=C
    [[ $1 =~ ^[a-zA-Z_][a-zA-Z0-9_.-]*\$?$ ]] || fail "Invalid Linux user or group name: $1"
}

validate_service_account() {
    local uid group_record gid
    validate_account_name "$service_user"
    validate_account_name "$service_group"
    uid=$(id -u "$service_user") || fail "Linux user $service_user does not exist."
    group_record=$(getent group "$service_group") || fail "Linux group $service_group does not exist."
    IFS=: read -r _ _ gid _ <<< "$group_record"
    [[ $uid != 0 && $gid != 0 ]] || fail "Select an unprivileged Linux user and group."
}

load_service_account() {
    service_user=strada
    service_group=strada
    if [[ -e $service_account || -L $service_account ]]; then
        local extra
        [[ -f $service_account && ! -L $service_account ]] ||
            fail "Unexpected service account file at $service_account."
        read -r service_user service_group extra < "$service_account" ||
            fail "Could not read the service account file."
        [[ -z $extra ]] || fail "Invalid service account file."
    fi
    validate_service_account
}

installed_service_unit() {
    if [[ -f $unit_dir/$service_unit || ! -f $unit_dir/$legacy_unit ]]; then
        printf '%s\n' "$service_unit"
    else
        printf '%s\n' "$legacy_unit"
    fi
}

as_service_user() {
    # Match systemd by retaining supplementary groups with the selected primary group.
    setpriv --reuid "$service_user" --regid "$service_group" --init-groups -- \
        env HOME="$state" USER="$service_user" LOGNAME="$service_user" "$@"
}

verify_service_identity() {
    local user group
    user=$(systemctl show --property=User --value "$service_unit")
    group=$(systemctl show --property=Group --value "$service_unit")
    [[ $user = "$service_user" && $group = "$service_group" ]] ||
        fail "The effective systemd user or group differs from the selected service account."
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
    local installer_args=()
    if [[ -n ${installer:-} ]]; then
        [[ -f $installer ]] || fail "Cannot read the local Windows installer at $installer."
        installer=$(realpath -- "$installer")
        installer_args=("$installer")
    fi
    metadata=$(curl --fail --silent --show-error --location --retry 3 \
        --connect-timeout 15 --max-time 60 --proto '=https' --proto-redir '=https' \
        "$strada_download_url/releases.stable.json" |
        python3 "$repo_dir/scripts/strada-release.py" -- "${installer_args[@]}") ||
        fail "Could not verify a Strada Windows package using the stable release feed."
    read -r version package_file package_sha256 package_offset package_size <<< "$metadata"
    release=$version+${package_sha256:0:16}
    if [[ -n ${installer:-} ]]; then
        printf 'Verified local Strada Windows package: %s\n' "$version"
    else
        printf 'Latest Strada stable release: %s\n' "$version"
    fi
}

prepare_runtime() {
    if [[ ! -f $runtime/build ]]; then
        local installer_args=()
        if [[ -n ${installer:-} ]]; then
            installer_args=("$installer" "$package_offset" "$package_size")
        fi
        "$repo_dir/scripts/build-runtime.sh" "$runtime" "$downloads" "$mode" \
            "$release" "$package_file" "$package_sha256" "${installer_args[@]}"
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
