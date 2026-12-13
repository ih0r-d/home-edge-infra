#!/bin/bash -p
# Managed by Home Edge Infra

set -euo pipefail

readonly ACTIVE_RELEASE="/opt/home-edge-infra/current"
readonly LEGACY_NATIVE_JUST="/usr/local/libexec/home-pi-infra/just-native"
readonly NATIVE_JUST="/usr/local/bin/just"
readonly TRUST_ROOT="/"
readonly TRUST_UID=0
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

hei_trusted_path() {
    local path=$1 type=$2 metadata owner mode
    while :; do
        [[ ! -L "$path" ]] || return 1
        if [[ "$type" == file ]]; then [[ -f "$path" ]] || return 1
        else [[ -d "$path" ]] || return 1; fi
        metadata=$(/usr/bin/stat -c '%u %a' -- "$path" 2>/dev/null ||
            /usr/bin/stat -f '%u %Lp' -- "$path") || return 1
        read -r owner mode <<< "$metadata"
        [[ "$owner" == "$TRUST_UID" ]] && (( (8#$mode & 0022) == 0 )) || return 1
        [[ "$path" != "$TRUST_ROOT" ]] || return 0
        path=${path%/*}
        path=${path:-/}
        [[ "$TRUST_ROOT" == / || "$path" == "$TRUST_ROOT" || "$path" == "$TRUST_ROOT/"* ]] || return 1
        type=directory
    done
}

# Pin metadata, recipes and imports to the same physical release.
release=$(cd -- "$ACTIVE_RELEASE" 2>/dev/null && pwd -P) || release=
releases=$(cd -- "${ACTIVE_RELEASE%/*}/releases" 2>/dev/null && pwd -P) || releases=
if [[ -z "$release" || -z "$releases" || "${release%/*}" != "$releases" ||
    ! -r "$release/VERSION" ]] || ! hei_trusted_path "${ACTIVE_RELEASE%/*}" directory ||
    ! hei_trusted_path "$release/justfile" file || ! hei_trusted_path "$release/VERSION" file; then
    printf '[ERROR] The active Home Edge Infra release is unavailable at %s.\n' "$ACTIVE_RELEASE" >&2
    exit 1
fi

hei_clean_exec() {
    local operator_home=${HOME:-/}
    [[ "$EUID" != 0 ]] || operator_home=/root
    exec /usr/bin/env -i "PATH=$PATH" "HOME=$operator_home" "TERM=${TERM:-dumb}" \
        "LANG=${LANG:-C.UTF-8}" "LC_ALL=${LC_ALL:-}" "NO_COLOR=${NO_COLOR:-}" \
        HOME_EDGE_INFRA_CLI=1 "$@"
}

hei_execute() {
    local native=$NATIVE_JUST
    if hei_trusted_path "$NATIVE_JUST" file &&
        [[ -x "$LEGACY_NATIVE_JUST" && "$(/usr/bin/head -c 2 -- "$NATIVE_JUST")" == '#!' ]]; then
        native=$LEGACY_NATIVE_JUST
    fi
    if ! hei_trusted_path "$native" file || [[ ! -x "$native" || "$native" -ef "$0" ]]; then
        printf '%s: native Just is unavailable at %s.\n' "$PROJECT_NAME" "$native" >&2
        return 127
    fi
    hei_clean_exec "$native" --no-dotenv --justfile "$release/justfile" --working-directory "$release" -- "$@"
}

if ! hei_trusted_path "$release/scripts/project.sh" file ||
    { [[ -e "$release/scripts/hei-cli.sh" || -L "$release/scripts/hei-cli.sh" ]] &&
        ! hei_trusted_path "$release/scripts/hei-cli.sh" file; }; then
    printf '[ERROR] Release command metadata must be physical files.\n' >&2
    exit 1
fi
snapshot_namespace='^[0-9]+\.[0-9]+\.[0-9]+-snapshot([.+]|$)'
if [[ ! -r "$release/scripts/hei-cli.sh" && ! "${release##*/}" =~ $snapshot_namespace ]]; then
    case "${1:-}" in
        --version|version) [[ $# == 1 ]] || exit 2; cat -- "$release/VERSION"; exit ;;
        --help|-h|--list)
            [[ $# == 1 ]] || exit 2
            printf 'Home Edge Infra\n\nActive release: %s\nUse the verified installer with --recover.\n' "$(cat -- "$release/VERSION")"
            exit ;;
        *)
            printf '[ERROR] Active release requires its matching launcher. Use the verified installer with --recover, then retry the update.\n' >&2
            exit 2 ;;
    esac
fi
# shellcheck source=scripts/project.sh
source "$release/scripts/project.sh"
# A compatible older release can still be selected during migration recovery.
if [[ "${release##*/}" =~ $snapshot_namespace ]] || declare -F hei_deployment_details >/dev/null; then
    if [[ ! -r "$release/scripts/hei-cli.sh" ]] || ! declare -F hei_deployment_details >/dev/null ||
        ! hei_trusted_path "$release/install.sh" file || ! deployment=$(hei_deployment_details "$release"); then
        printf '[ERROR] The active release has invalid or unsafe deployment metadata.\n' >&2
        exit 1
    fi
fi
# shellcheck source=scripts/hei-cli.sh
source "$release/scripts/hei-cli.sh"
hei_dispatch "$release" "$releases" "$@"
