#!/bin/sh
set -eu

source_dir=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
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
    mode=$1
    source=$2
    target=$destination$3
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

install_if_missing 0755 "$source_dir/scripts/strada-headless" /usr/local/libexec/strada-headless
install_if_missing 0755 "$source_dir/scripts/strada-cli" /usr/local/bin/strada-cli
install_if_missing 0644 "$source_dir/systemd/strada.service" /etc/systemd/system/strada.service
install_if_missing 0644 "$source_dir/config/strada.env.example" /etc/strada-headless/strada.env.example

bundle=/usr/local/libexec/strada-cli
for file in scripts/build-runtime.sh scripts/build-wine-iphlpapi.sh scripts/cache-strada.sh scripts/install-strada-service.sh \
    scripts/strada-cli scripts/strada-headless scripts/update-strada.sh; do
    install_if_missing 0755 "$source_dir/$file" "$bundle/$file"
done
for file in scripts/deployment.sh scripts/enable-proxy-capability.py scripts/extract_strada.py \
    scripts/strada-release.py config/strada.env.example systemd/strada.service \
    patches/nvenc-input-formats.patch; do
    install_if_missing 0644 "$source_dir/$file" "$bundle/$file"
done
