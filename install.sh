#!/bin/bash
# Provision a fresh GPU-enabled Debian 13 guest.
set -Eeuo pipefail
umask 022

repo_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
. "$repo_dir/scripts/deployment.sh"
mode=proxy
device_name=
installer=
assume_yes=false
chosen_user=
chosen_group=
local_account_client=

usage() {
    cat <<'USAGE'
Usage: sudo ./install.sh [--name DNS_LABEL] [--stock-helper] [--installer FILE] [--yes]
                         [--downloads DIRECTORY] [--user USER] [--group GROUP]
                         [--account-client FILE]

Install Strada on Debian 13 amd64 with working NVIDIA access.
Installs the latest stable Windows helper. Use --stock-helper to keep the
official executable unchanged on builds with a verified proxy fix.
USAGE
}

while (( $# )); do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        -y|--yes) assume_yes=true; shift ;;
        --stock-helper) mode=stock; shift ;;
        --name|--installer|--downloads|--user|--group|--account-client)
            (( $# >= 2 )) && [[ -n $2 && $2 != --* ]] || fail "Missing value for $1"
            case "$1" in
                --name) device_name=$2 ;;
                --installer) installer=$2 ;;
                --downloads) downloads=$2 ;;
                --user) chosen_user=$2 ;;
                --group) chosen_group=$2 ;;
                --account-client) local_account_client=$2 ;;
            esac
            shift 2 ;;
        *) usage >&2; fail "Unknown argument: $1" ;;
    esac
done

require_guest
if [[ -n $local_account_client ]]; then
    local_account_client=$(realpath -e -- "$local_account_client") ||
        fail "The supplied Windows account client does not exist."
    [[ -f $local_account_client ]] || fail "Supply the path to a Windows account client file."
fi
if [[ -n $device_name ]]; then
    validate_device_name "$device_name"
fi

lock_deployment

if [[ -n $local_account_client && ( -e $account_client || -L $account_client ) ]]; then
    [[ -f $account_client && ! -L $account_client ]] &&
        cmp -s -- "$local_account_client" "$account_client" ||
        fail "A different account client is already installed. Use strada-cli login with the new client's path."
fi
[[ ! -L $marker ]] || fail "Unexpected installation marker link at $marker."
if [[ -f $marker ]]; then
    read -r installed_release installed_mode installed_name < "$marker"
    [[ $installed_mode = "$mode" ]] ||
        fail "The existing installation uses $installed_mode mode. Use its original install options."
    [[ -z $device_name || $device_name = "$installed_name" ]] ||
        fail "For an existing installation, use strada-cli rename NAME."
    device_name=$installed_name
    [[ $(installed_service_unit) = "$service_unit" ]] ||
        fail "Use ./scripts/strada-cli update to migrate the existing installation."
    load_service_account
    [[ ( -z $chosen_user || $chosen_user = "$service_user" ) &&
        ( -z $chosen_group || $chosen_group = "$service_group" ) ]] ||
        fail "This installation already uses $service_user:$service_group."
elif [[ -e $config || -e $state/wineprefix || -e $state/data || -e /usr/local/libexec/strada-headless ||
        -e /usr/local/libexec/strada-agent ]] ||
     systemctl cat "$service_unit" >/dev/null 2>&1 ||
     systemctl cat "$legacy_unit" >/dev/null 2>&1; then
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

create_user=false
if [[ ! -f $marker ]]; then
    if [[ -z $chosen_user && -t 0 && $assume_yes = false ]]; then
        read -r -p 'Linux service user [strada]: ' chosen_user || exit 1
    fi
    service_user=${chosen_user:-strada}
    validate_account_name "$service_user"
    if group_default=$(id -gn "$service_user" 2>/dev/null); then
        [[ $(id -u "$service_user") != 0 ]] || fail "Select an unprivileged Linux user."
    else
        group_default=$service_user
        create_user=true
    fi
    if [[ -z $chosen_group && -t 0 && $assume_yes = false ]]; then
        read -r -p "Linux service group [$group_default]: " chosen_group || exit 1
    fi
    service_group=${chosen_group:-$group_default}
    validate_account_name "$service_group"
    if group_record=$(getent group "$service_group"); then
        IFS=: read -r _ _ gid _ <<< "$group_record"
        [[ $gid != 0 ]] || fail "Select an unprivileged Linux group."
    else
        [[ $create_user = true && $service_group = "$service_user" ]] ||
            fail "Linux group $service_group does not exist."
    fi
    if "$create_user"; then
        confirm_default_yes "Create the dedicated $service_user user with NVIDIA video access?" ||
            fail "Choose or create an unprivileged service account before continuing."
    fi
fi

if [[ ! -f $marker ]]; then
    printf 'Installing Debian Wine and build dependencies\n'
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        wine64 libwine wine64-tools libwine-dev xvfb xauth procps util-linux coreutils \
        ca-certificates curl python3 unzip xz-utils \
        gstreamer1.0-plugins-base gstreamer1.0-plugins-ugly gstreamer1.0-libav \
        gcc g++ libc6-dev make binutils bison flex patch gettext gcc-mingw-w64-x86-64-posix \
        meson ninja-build
fi
require_wine
resolve_release
runtime=$managed/releases/$release-$mode
if [[ -f $marker && $installed_release != "$release" ]]; then
    fail "A different build is installed. Run ./scripts/strada-cli update from this checkout."
fi

if "$create_user" && ! id "$service_user" >/dev/null 2>&1; then
    if getent group "$service_group" >/dev/null; then
        group_option=(--gid "$service_group")
    else
        group_option=(--user-group)
    fi
    useradd --system "${group_option[@]}" --home-dir "$state" --shell /usr/sbin/nologin -- "$service_user"
else
    create_user=false
    printf 'Linux user %s already exists. Reusing the account.\n' "$service_user"
fi
validate_service_account
missing_gpu_groups=()
for group in video render; do
    if getent group "$group" >/dev/null &&
        ! id -Gn "$service_user" | tr ' ' '\n' | grep -Fxq "$group"; then
        missing_gpu_groups+=("$group")
    fi
done
if (( ${#missing_gpu_groups[@]} )); then
    gpu_groups=$(IFS=,; printf '%s' "${missing_gpu_groups[*]}")
    if "$create_user" || confirm_default_yes "Add $service_user to the missing NVIDIA access groups ($gpu_groups)?"; then
        printf 'Adding %s to GPU groups: %s\n' "$service_user" "$gpu_groups"
        usermod -aG "$gpu_groups" -- "$service_user"
    fi
fi
as_service_user nvidia-smi -L || fail "The $service_user service user cannot access the NVIDIA GPU."

install -d -m 0755 "$managed"
prepare_runtime
if [[ ! -f $marker ]]; then
    if [[ -e $service_account || -L $service_account ]]; then
        [[ -f $service_account && ! -L $service_account &&
            $(cat "$service_account") = "$service_user $service_group" ]] ||
            fail "The pending installation already has a different service account."
    else
        (set -C; printf '%s %s\n' "$service_user" "$service_group" > "$service_account")
    fi
    (set -C; printf '%s %s %s\n' "$release" "$mode" "$device_name" > "$marker")
fi

install -d -m 0750 -o "$service_user" -g "$service_group" "$state"
for directory in data cache logs home; do
    install -d -m 0700 -o "$service_user" -g "$service_group" "$state/$directory"
done
wine_env=(HOME="$state" WINEPREFIX="$state/wineprefix" WINEARCH=win64 WINEDLLOVERRIDES=mscoree,mshtml= WINEDEBUG=-all)
if [[ ! -f $state/wineprefix/system.reg || ! -f $state/wineprefix/drive_c/windows/system32/kernel32.dll ]]; then
    printf 'Initializing the dedicated Wine prefix\n'
    as_service_user env "${wine_env[@]}" xvfb-run -a -s '-screen 0 1280x720x24 -nolisten tcp' "$wine" wineboot.exe -u
    as_service_user env "${wine_env[@]}" /usr/lib/wine/wineserver64 -k
fi
for dll in "${compat_dlls[@]}"; do
    target=$state/wineprefix/drive_c/windows/system32/$dll
    if [[ -L $target && $(readlink -- "$target") = "$runtime/compat/$dll" ]]; then
        continue
    fi
    [[ ! -e $target && ! -L $target ]] || fail "Refusing to replace the existing $target."
    as_service_user ln -s -- "$runtime/compat/$dll" "$target"
done

install -d -m 0755 /etc/strada-headless
if [[ -n $local_account_client && ! -e $account_client ]]; then
    client_tmp=$(mktemp -- "${account_client%/*}/.account-client.XXXXXXXX")
    trap 'rm -f -- "$client_tmp"' EXIT
    install -m 0640 -o root -g "$service_group" -- "$local_account_client" "$client_tmp"
    ln -- "$client_tmp" "$account_client"
    rm -f -- "$client_tmp"
    trap - EXIT
fi
if [[ -n $local_account_client ]]; then
    as_service_user test -r "$account_client" || fail "The $service_user account cannot read the installed account client."
fi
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
STRADA_CACHE_DIR=$state/cache
STRADA_APP_DIR=$runtime/app
STRADA_WINE64=$wine
STRADA_WINDOWS_DNS_HOSTNAME=$device_name
WINEDLLOVERRIDES='mscoree,mshtml=;iphlpapi=n,b;nvcuda,nvcuvid,nvencodeapi64=n'
WINEDEBUG=fixme-all
STRADA_LOG=info
GST_REGISTRY='$cache_path\gstreamer-$release-$mode.bin'
GST_CUDA_NVRTC_LIBNAME='$app_path\nvrtc64_120_0.dll'
CONFIG
    mv -nT -- "$config_tmp" "$config"
fi
"$repo_dir/scripts/install-strada-service.sh" "$service_user" "$service_group"
systemctl daemon-reload
verify_service_identity
systemctl enable --now "$service_unit"
status=$(/usr/local/bin/strada-cli status)
printf '%s\n' "$status"
report_proxy_mode
exec 9>&-

printf '\nStrada is installed.\n'
if grep -Fxq 'authenticated=true' <<< "$status"; then
    print_signed_in_commands
elif [[ -t 0 && $assume_yes = false ]]; then
    while true; do
        read -r -p 'Do you want to log in now? [y/N] ' reply || reply=
        case "${reply,,}" in
            y|yes)
                /usr/local/bin/strada-cli login || print_login_command
                break
                ;;
            ''|n|no)
                print_login_command
                break
                ;;
            *) printf '%s\n' 'Answer yes or no.' >&2 ;;
        esac
    done
else
    print_login_command
fi
