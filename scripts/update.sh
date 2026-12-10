#!/usr/bin/env bash

set -Eeuo pipefail
umask 077

# shellcheck source=scripts/project.sh
source "${BASH_SOURCE[0]%/*}/project.sh"

fail() {
    printf '%s lifecycle operation failed: %s\n' "$PROJECT_NAME" "$1" >&2
    exit 1
}

[[ "$EUID" -eq 0 ]] || fail "run through the Just recipe with sudo"
[[ $# -ge 2 && $# -le 3 ]] || fail "usage: update.sh update|rollback VERSION [true|false]"

operation=$1
version=$2
verbose=${3:-false}
[[ "$verbose" == verbose=true ]] && verbose=true
[[ "$verbose" == verbose=false ]] && verbose=false
[[ "$verbose" == true || "$verbose" == false ]] || fail "verbose must be true or false"
case "$operation" in
    update|rollback) ;;
    *) fail "operation must be update or rollback" ;;
esac

script_directory=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
release_directory=$(cd -- "$script_directory/.." && pwd -P)
installer="$release_directory/install.sh"
[[ -f "$installer" && ! -L "$installer" ]] || fail "the active release installer is unavailable"

installer_arguments=(--version "$version" --config "$PROJECT_CONFIG_PATH" --lifecycle-operation "$operation")
[[ "$verbose" != true ]] || installer_arguments+=(--verbose)
if [[ "$operation" == rollback ]]; then
    installer_arguments+=(--reuse-installed-release)
fi

exec /bin/bash -p "$installer" "${installer_arguments[@]}"
