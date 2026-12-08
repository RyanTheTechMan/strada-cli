#!/bin/bash
set -euo pipefail

repo_dir=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
. "$repo_dir/scripts/deployment.sh"
if (( $# )); then
    (( $# == 2 )) || fail "Specify both a service user and group."
    service_user=$1
    service_group=$2
    validate_service_account
else
    load_service_account
fi
destination=${DESTDIR:-}
case "$destination" in
    '') if [ "$(id -u)" -ne 0 ]; then
            printf '%s\n' 'Run as root to install on the system, or set DESTDIR to stage the files.' >&2
            exit 2
        fi ;;
    /*) ;;
    *) printf '%s\n' 'DESTDIR must be absolute.' >&2; exit 2 ;;
esac

install_if_missing() {
    local mode=$1 source=$2 target=$destination$3
    if [ -L "$target" ]; then
        printf '%s\n' "Refusing to replace a link at $target" >&2
        return 1
    fi
    if [ -e "$target" ]; then
        if cmp -s "$source" "$target"; then
            return 0
        fi
        printf '%s\n' "Existing file differs: $target" >&2
        return 1
    fi
    mkdir -p -- "$(dirname -- "$target")"
    install -m "$mode" -- "$source" "$target"
}

unit_file=$(mktemp)
trap 'rm -f -- "$unit_file"' EXIT
cat > "$unit_file" <<UNIT
[Unit]
Description=Strada Agent
Wants=network-online.target
After=network-online.target
StartLimitIntervalSec=120
StartLimitBurst=5

[Service]
Type=exec
User=$service_user
Group=$service_group
Environment=HOME=$state
EnvironmentFile=-$config
RuntimeDirectory=strada-agent
RuntimeDirectoryMode=0700
UMask=0077
NoNewPrivileges=yes
ExecStart=/usr/local/libexec/strada-agent run
ExecStartPost=/usr/local/libexec/strada-agent wait-ready
ExecStop=/usr/local/libexec/strada-agent stop
Restart=on-failure
RestartSec=5
TimeoutStartSec=50
TimeoutStopSec=20

[Install]
WantedBy=multi-user.target
UNIT

install_if_missing 0755 "$repo_dir/scripts/strada-agent" /usr/local/libexec/strada-agent
install_if_missing 0755 "$repo_dir/scripts/strada-cli" /usr/local/bin/strada-cli
install_if_missing 0644 "$unit_file" "$unit_dir/$service_unit"
install_if_missing 0644 "$repo_dir/config/strada.env.example" "${config}.example"

bundle=/usr/local/libexec/strada-cli
for file in scripts/build-runtime.sh scripts/build-wine-iphlpapi.sh scripts/cache-strada.sh scripts/install-strada-service.sh \
    scripts/strada-cli scripts/strada-agent scripts/update-strada.sh; do
    install_if_missing 0755 "$repo_dir/$file" "$bundle/$file"
done
for file in scripts/deployment.sh scripts/enable-proxy-capability.py scripts/extract_strada.py \
    scripts/strada-release.py config/strada.env.example \
    patches/nvenc-input-formats.patch patches/wine-iphlpapi.patch patches/strada-proxy-capability.json; do
    install_if_missing 0644 "$repo_dir/$file" "$bundle/$file"
done
