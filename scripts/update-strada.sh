#!/bin/bash
# Apply Strada's latest stable release to an installer-managed guest.
set -Eeuo pipefail
umask 022

repo_dir=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
. "$repo_dir/scripts/deployment.sh"
installer=

usage() {
    cat <<'USAGE'
Usage: sudo strada-cli update [--installer FILE] [--downloads DIRECTORY]

Update an installation created by install.sh to Strada's latest stable release.
An active service restarts only if files change. The original install mode,
device name, Wine prefix, and Strada data remain in use.
USAGE
}

while (( $# )); do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --installer|--downloads)
            (( $# >= 2 )) && [[ -n $2 && $2 != --* ]] || fail "Missing value for $1"
            if [[ $1 = --installer ]]; then installer=$2; else downloads=$2; fi
            shift 2
            ;;
        *) usage >&2; fail "Unknown argument: $1" ;;
    esac
done

require_guest
lock_deployment
[[ -f $marker && ! -L $marker && -f $config && ! -L $config ]] ||
    fail "No completed installer-managed installation was found."
read -r installed_release mode device_name < "$marker"
[[ $installed_release =~ ^[0-9]+(\.[0-9]+){2,3}(-[0-9]+)?(\+[a-f0-9]{16})?$ &&
    ( $mode = proxy || $mode = stock ) ]] ||
    fail "The Strada installation marker is invalid."
load_service_account
previous_unit=$(installed_service_unit)
migrating=false
restore_enablement=false
enable_options=()
enabled=false
if [[ $previous_unit = "$legacy_unit" ]]; then
    grep -Fxq 'ExecStart=/usr/local/libexec/strada-headless run' "$unit_dir/$legacy_unit" ||
        fail "The legacy systemd unit is not managed by this installer."
    migrating=true
    legacy_mode=$(systemctl is-enabled "$legacy_unit" 2>/dev/null || true)
    case "$legacy_mode" in
        enabled) enabled=true ;;
        enabled-runtime) enabled=true; enable_options=(--runtime) ;;
        disabled) ;;
        *) fail "The legacy unit has an unsupported enablement state: $legacy_mode." ;;
    esac
fi
require_wine
resolve_release
dpkg --compare-versions "$version" ge "${installed_release%%+*}" ||
    fail "The stable feed returned an older version than the installed release."

previous=$managed/releases/$installed_release-$mode
runtime=$managed/releases/$release-$mode
prefix_system32=$state/wineprefix/drive_c/windows/system32
[[ -f $previous/build && $(cat "$previous/build") = "$installed_release $mode" ]] ||
    fail "The previous runtime is missing or has an invalid build marker."
for dll in "${compat_dlls[@]}"; do
    link=$prefix_system32/$dll
    [[ -L $link && $(readlink -- "$link") = "$previous/compat/$dll" ]] ||
        fail "Unexpected Wine DLL link at $link."
done
prepare_runtime

work=$(mktemp -d -- "$managed/.update.XXXXXXXX")
changing=false
was_active=false
new_unit_loaded=false
targets=()

set_wine_links() {
    local release=$1 dll
    for dll in "${compat_dlls[@]}"; do
        as_service_user ln -sfnT -- "$release/compat/$dll" "$prefix_system32/$dll" || return 1
    done
}

finish() {
    local result=$? destination rollback_error=0
    trap - EXIT HUP INT TERM
    if "$changing"; then
        printf '%s\n' 'Update failed. Restoring the previous service files and runtime.' >&2
        if "$new_unit_loaded" || ! "$migrating"; then
            systemctl stop "$service_unit" || rollback_error=1
        fi
        if "$restore_enablement"; then
            systemctl disable "${enable_options[@]}" "$service_unit" || rollback_error=1
        fi
        for destination in "${targets[@]}"; do
            if [[ -f $work/old$destination ]]; then
                replace_file "$work/old$destination" "$destination" || rollback_error=1
            else
                rm -f -- "$destination" || rollback_error=1
            fi
        done
        if [[ $previous != "$runtime" ]]; then
            set_wine_links "$previous" || rollback_error=1
        fi
        systemctl daemon-reload || rollback_error=1
        if "$restore_enablement"; then
            systemctl enable "${enable_options[@]}" "$previous_unit" || rollback_error=1
        fi
        if "$was_active"; then
            systemctl reset-failed "$previous_unit" || true
            systemctl start "$previous_unit" && "$repo_dir/scripts/strada-cli" status || rollback_error=1
        fi
        if (( rollback_error )); then
            printf 'Check the service and saved files in %s. Automatic recovery did not complete.\n' "$work" >&2
            exit 1
        fi
    fi
    rm -rf -- "$work"
    exit "$result"
}
trap finish EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

DESTDIR=$work/new "$repo_dir/scripts/install-strada-service.sh" "$service_user" "$service_group"
if "$migrating"; then
    for override in "$unit_dir/$legacy_unit.d/"*.conf; do
        [[ -f $override ]] || continue
        destination=$unit_dir/$service_unit.d/${override##*/}
        if [[ ! -e $destination && ! -L $destination ]]; then
            install -d -- "$work/new${destination%/*}"
            cp -pL -- "$override" "$work/new$destination"
        fi
    done
fi
if [[ ! -f $service_account ]]; then
    install -d -- "$work/new${service_account%/*}"
    printf '%s %s\n' "$service_user" "$service_group" > "$work/new$service_account"
fi
if [[ $previous != "$runtime" ]]; then
    install -d -- "$work/new${config%/*}" "$work/new${marker%/*}"
    cp -p -- "$config" "$work/new$config"
    cp -p -- "$marker" "$work/new$marker"
    python3 - "$work/new$config" "$state" "$previous" "$runtime" "$installed_release-$mode" "$release-$mode" <<'PY'
from pathlib import Path
import re
import sys

config, state, previous, runtime, old_release, new_release = sys.argv[1:]
path = Path(config)
lines = path.read_text().splitlines(keepends=True)


def windows_path(path):
    return "Z:" + path.replace("/", "\\")


def update(key, old, new, *, required=False):
    matches = [i for i, line in enumerate(lines) if re.match(rf"^\s*{key}\s*=", line)]
    if len(matches) == 1:
        index = matches[0]
        value = lines[index].partition("=")[2].strip()
        if value in (old, f"'{old}'", f'"{old}"'):
            if old != new:
                lines[index] = f"{key}='{new}'\n"
            return
    if required:
        sys.exit(f"Update needs the installer-managed {key} in the service environment.")


update("WINEPREFIX", f"{state}/wineprefix", f"{state}/wineprefix", required=True)
update("STRADA_STATE_DIR", state, state, required=True)
update("STRADA_APP_DIR", f"{previous}/app", f"{runtime}/app", required=True)
update("GST_REGISTRY", windows_path(f"{state}/cache/gstreamer-{old_release}.bin"),
       windows_path(f"{state}/cache/gstreamer-{new_release}.bin"))
update("GST_CUDA_NVRTC_LIBNAME", windows_path(f"{previous}/app/nvrtc64_120_0.dll"),
       windows_path(f"{runtime}/app/nvrtc64_120_0.dll"))
path.write_text("".join(lines))
PY
    printf '%s %s %s\n' "$release" "$mode" "$device_name" > "$work/new$marker"
fi

while IFS= read -r -d '' staged; do
    destination=${staged#"$work/new"}
    [[ ! -L $destination && ( ! -e $destination || -f $destination ) ]] ||
        fail "Refusing to replace an unexpected file at $destination."
    if cmp -s -- "$staged" "$destination"; then
        continue
    fi
    if [[ -f $destination ]]; then
        install -d -- "$work/old${destination%/*}"
        cp -p -- "$destination" "$work/old$destination"
    fi
    targets+=("$destination")
done < <(find "$work/new" -type f -print0)

if (( ${#targets[@]} == 0 )); then
    printf 'Strada %s (%s) is up to date.\n' "$version" "$mode"
    report_proxy_mode
    exit 0
fi

case "$(systemctl show --property=ActiveState --value "$previous_unit")" in
    active) was_active=true ;;
    inactive|failed) ;;
    *) fail "Let the current Strada service operation finish before updating." ;;
esac

changing=true
if "$was_active"; then
    systemctl stop "$previous_unit"
fi
for destination in "${targets[@]}"; do
    install -d -- "${destination%/*}"
    replace_file "$work/new$destination" "$destination"
done
if [[ $previous != "$runtime" ]]; then
    set_wine_links "$runtime"
fi
systemctl daemon-reload
new_unit_loaded=true
verify_service_identity
if "$was_active"; then
    systemctl start "$service_unit"
    /usr/local/bin/strada-cli status
fi
if "$enabled"; then
    restore_enablement=true
    systemctl disable "${enable_options[@]}" "$previous_unit"
    systemctl enable "${enable_options[@]}" "$service_unit"
fi
changing=false
printf 'Updated Strada to %s (%s).\n' "$version" "$mode"
report_proxy_mode
