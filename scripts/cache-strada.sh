#!/bin/bash
# Configure the cache directory passed to the Windows helper.
set -Eeuo pipefail

repo_dir=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
. "$repo_dir/scripts/deployment.sh"

usage() {
    cat <<'USAGE'
Usage: sudo strada-cli cache [path]
       sudo strada-cli cache set /path/to/cache
       sudo strada-cli cache move /path/to/empty-cache

Set uses the destination directory as-is. Move copies the existing cache first
and keeps the original copy. An active helper stops during the switch.
USAGE
}

action=${1:-path}
case "$action" in
    -h|--help) usage; exit 0 ;;
    path) (( $# <= 1 )) || { usage >&2; exit 2; } ;;
    set|move) [[ $# = 2 && $2 = /* ]] || { usage >&2; exit 2; } ;;
    *) usage >&2; exit 2 ;;
esac

require_guest
[[ -f $marker && -f $config && ! -L $config ]] ||
    fail "No installer-managed Strada configuration was found."

cache_setting() {
    python3 - "$1" "$state/cache" "${2-}" <<'PY'
from pathlib import Path
import re
import shlex
import sys

path = Path(sys.argv[1])
text = path.read_text()
lines = text.splitlines(keepends=True)
name = "STRADA_CACHE_DIR"
matches = [i for i, line in enumerate(lines) if re.match(rf"^[ \t]*{name}[ \t]*=", line)]
if len(matches) > 1:
    sys.exit("The service config contains duplicate cache settings.")

new_path = sys.argv[3]
if not new_path:
    value = lines[matches[0]].partition("=")[2].strip() if matches else ""
    if value.startswith(("'", '"')):
        parts = shlex.split(value)
        if len(parts) != 1:
            sys.exit("The service config contains an invalid cache directory.")
        value = parts[0]
    print(value or sys.argv[2])
else:
    escaped = new_path.replace("\\", "\\\\").replace('"', '\\"')
    setting = f'{name}="{escaped}"\n'
    if matches:
        lines[matches[0]] = setting
        path.write_text("".join(lines))
    else:
        if text and not text.endswith("\n"):
            text += "\n"
        path.write_text(text + setting)
PY
}

if [[ $action = path ]]; then
    cache_setting "$config"
    exit 0
fi

# The service account cannot traverse a caller's private directory, such as /root.
# All paths used by set and move are absolute.
cd /
lock_deployment
load_service_account
unit=$(installed_service_unit)
current=$(cache_setting "$config")
[[ $current = /* ]] || fail "The existing cache directory must use an absolute path."
previous=$(realpath -m -- "$current")
destination=$(realpath -m -- "$2")
case "$destination" in
    /|*\\*|*$'\n'*|*$'\r'*) fail "Use a dedicated cache directory without backslashes or line breaks." ;;
esac

if [[ $destination = "$previous" ]]; then
    printf 'Strada cache is already at %s\n' "$destination"
    exit 0
fi

case "$destination/" in
    "$state/data/"*|"$state/home/"*|"$state/logs/"*|"$state/wineprefix/"*|"$managed/"*)
        fail "Choose a dedicated cache directory outside the Strada runtime and persistent state directories." ;;
esac
if [[ $state/ = "$destination/"* || $previous/ = "$destination/"* ||
    $destination/ = "${previous%/}/"* ]]; then
    fail "The new cache directory must be separate from the current cache and Strada state."
fi

as_service_user mkdir -p -- "$destination" ||
    fail "Create a cache directory writable by $service_user at $destination."
for permission in -r -w -x; do
    as_service_user test "$permission" "$destination" ||
        fail "The $service_user user needs read, write, and traversal access to $destination."
done

if [[ $action = move ]]; then
    as_service_user test -d "$previous" || fail "The current cache directory is unavailable."
    existing=$(as_service_user find "$destination" -mindepth 1 -maxdepth 1 -print -quit) ||
        fail "Could not check whether the cache directory is empty: $destination."
    [[ -z $existing ]] || fail "Use an empty directory for cache move, or use cache set to reuse an existing cache."
fi

work=$(mktemp -d -- "${config%/*}/.cache.XXXXXXXX")
changing=false
was_active=false

finish() {
    local result=$?
    trap - EXIT HUP INT TERM
    if "$changing"; then
        printf '%s\n' 'Cache switch failed. Restoring the previous service configuration.' >&2
        if "$was_active"; then systemctl stop "$unit" || true; fi
        if ! replace_file "$work/previous" "$config"; then
            printf 'Recovery configuration is saved in %s/previous.\n' "$work" >&2
            exit 1
        fi
        if "$was_active"; then
            systemctl reset-failed "$unit" || true
            systemctl start "$unit" || result=1
        fi
    fi
    rm -rf -- "$work"
    exit "$result"
}
trap finish EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

cp -p -- "$config" "$work/previous"
cp -p -- "$config" "$work/next"
cache_setting "$work/next" "$destination"
case "$(systemctl show --property=ActiveState --value "$unit")" in
    active) was_active=true ;;
    inactive|failed) ;;
    *) fail "Let the current Strada service operation finish before changing its cache." ;;
esac

changing=true
if "$was_active"; then
    systemctl stop "$unit"
fi
if [[ $action = move ]]; then
    as_service_user cp -a --no-preserve=ownership -- "$previous/." "$destination"
fi
replace_file "$work/next" "$config"
if "$was_active"; then
    systemctl start "$unit"
    "$repo_dir/scripts/strada-cli" status
fi
changing=false
printf 'Strada cache: %s\n' "$destination"
if [[ $action = move ]]; then
    printf 'The previous cache copy is still at %s\n' "$previous"
fi
