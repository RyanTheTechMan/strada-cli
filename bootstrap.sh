#!/bin/bash
# Download the Strada CLI source bundle and run its installer.
set -euo pipefail
umask 077

(( EUID == 0 )) || { printf '%s\n' 'Run this command as root on the Debian installation.' >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir -- "$work/source"

curl --fail --silent --show-error --location --retry 2 --connect-timeout 15 \
    --proto '=https' --proto-redir '=https' \
    --output "$work/strada-cli.tar.gz" \
    https://github.com/RyanTheTechMan/strada-cli/archive/refs/heads/main.tar.gz
tar --extract --gzip --file="$work/strada-cli.tar.gz" --directory="$work/source" \
    --strip-components=1 --no-same-owner --no-same-permissions

bash "$work/source/install.sh" "$@"
