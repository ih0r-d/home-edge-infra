#!/bin/bash
# Managed by Home Edge Infra

set -euo pipefail

readonly ACTIVE_RELEASE="/opt/home-edge-infra/current"
readonly LEGACY_NATIVE_JUST="/usr/local/libexec/home-pi-infra/just-native"
readonly NATIVE_JUST="/usr/local/bin/just"

# Just's own CLI rejects duplicate --justfile or --working-directory options.
# The environment must not override the project selected by this executable.
unset JUST_JUSTFILE JUST_JUSTFILE_NAME JUST_WORKING_DIRECTORY JUST_CEILING
native=$NATIVE_JUST
# On legacy rollback the older base role restores its global launcher.
if [[ -x "$LEGACY_NATIVE_JUST" && -r "$NATIVE_JUST" && "$(head -c 2 -- "$NATIVE_JUST")" == '#!' ]]; then
    native=$LEGACY_NATIVE_JUST
fi
if [[ ! -f "$native" || -L "$native" || ! -x "$native" || "$native" -ef "$0" ]]; then
    printf 'Home Edge Infra: native Just is unavailable at %s.\n' "$native" >&2
    exit 127
fi

if [[ ${1:-} == --help || ${1:-} == -h ]]; then
    exec "$native" "$@"
fi

# Pin all recipe and import paths to one release, even if current switches.
release=$(cd -- "$ACTIVE_RELEASE" 2>/dev/null && pwd -P) || release=
releases=$(cd -- "${ACTIVE_RELEASE%/*}/releases" 2>/dev/null && pwd -P) || releases=
if [[ -z "$release" || -z "$releases" || "${release%/*}" != "$releases" \
    || ! -f "$release/justfile" || -L "$release/justfile" || ! -r "$release/justfile" ]]; then
    printf 'Home Edge Infra: the active release Justfile is unavailable at %s.\n' "$ACTIVE_RELEASE" >&2
    exit 1
fi

# --global-justfile conflicts with --justfile in native Just.
exec "$native" --justfile "$release/justfile" --working-directory "$release" "$@"
