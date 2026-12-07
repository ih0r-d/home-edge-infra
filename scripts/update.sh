#!/usr/bin/env bash

set -Eeuo pipefail
umask 077

fail() {
    printf 'Home Pi Infra lifecycle operation failed: %s\n' "$1" >&2
    exit 1
}

[[ "$EUID" -eq 0 ]] || fail "run through the Just recipe with sudo"
[[ $# -eq 2 ]] || fail "usage: update.sh update|rollback VERSION"

operation=$1
version=$2
case "$operation" in
    update|rollback) ;;
    *) fail "operation must be update or rollback" ;;
esac

script_directory=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
release_directory=$(cd -- "$script_directory/.." && pwd -P)
installer="$release_directory/install.sh"
[[ -f "$installer" && ! -L "$installer" ]] || fail "the active release installer is unavailable"

installer_arguments=(--version "$version" --config /etc/home-pi-infra/config.yaml --lifecycle-operation "$operation")
if [[ "$operation" == rollback ]]; then
    installer_arguments+=(--reuse-installed-release)
fi

exec bash "$installer" "${installer_arguments[@]}"
