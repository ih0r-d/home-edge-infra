#!/usr/bin/env bash

set -Eeuo pipefail

readonly NATIVE_JUST="/usr/local/libexec/home-pi-infra/just-native"
readonly GLOBAL_JUSTFILE="/opt/home-pi-infra/current/justfile"

if [[ ! -x "$NATIVE_JUST" ]]; then
    printf 'Home Pi Infra: native Just executable is unavailable at %s\n' "$NATIVE_JUST" >&2
    exit 127
fi

if [[ -n "${JUST_JUSTFILE:-}" || -n "${JUST_JUSTFILE_NAME:-}" ]]; then
    exec "$NATIVE_JUST" "$@"
fi
if [[ -n "${JUST_CEILING:-}" || -n "${JUST_WORKING_DIRECTORY:-}" ]]; then
    exec "$NATIVE_JUST" "$@"
fi

recipe=""
working_directory=$(pwd -P)
original_arguments=("$@")
argument_count=${#original_arguments[@]}
position=0
while ((position < argument_count)); do
    argument=${original_arguments[position]}
    case "$argument" in
        --justfile=*|--justfile-name=*|--ceiling=*|-f=*)
            exec "$NATIVE_JUST" "$@"
            ;;
        --working-directory=*)
            working_directory=${argument#*=}
            ((position += 1))
            ;;
        --)
            ((position += 1))
            if ((position < argument_count)); then recipe=${original_arguments[position]}; fi
            break
            ;;
        -f|--justfile|-g|--global-justfile|--justfile-name|--ceiling)
            exec "$NATIVE_JUST" "$@"
            ;;
        --working-directory|-d)
            ((position + 1 < argument_count)) || exec "$NATIVE_JUST" "$@"
            working_directory=${original_arguments[position + 1]}
            ((position += 2))
            ;;
        --color|--command-color|--chooser|--dotenv-command|--dotenv-filename|-F|--dotenv-path|-E|--dump-format|--evaluate-format|--group|--indentation|--jobs|--list-heading|--list-prefix|--shell|--shell-arg|--shell-command|--tempdir)
            ((position + 1 < argument_count)) || exec "$NATIVE_JUST" "$@"
            ((position += 2))
            ;;
        --set)
            ((position + 2 < argument_count)) || exec "$NATIVE_JUST" "$@"
            ((position += 3))
            ;;
        --allow-missing|--check|--clear-shell-args|--complete-aliases|--default-list|--dry-run|-n|--explain|--highlight|--no-aliases|--no-cache|--no-deps|--no-dotenv|--no-highlight|--one|-q|--quiet|--time|--timestamp|--unsorted|--yes|-v|-vv|-vvv)
            ((position += 1))
            ;;
        --version|--help|-h|-V|--list|-l|--summary|--dump|--edit|--choose|--completions|--changelog|--man|--evaluate|--variables|--groups|--usage|--json)
            exec "$NATIVE_JUST" "$@"
            ;;
        --*=*) ((position += 1)) ;;
        -*) exec "$NATIVE_JUST" "$@" ;;
        *=*) ((position += 1)) ;;
        *)
            recipe=$argument
            break
            ;;
    esac
done

case "$recipe" in
    version|doctor|update|rollback|bootstrap|deploy|tailscale-login) ;;
    *) exec "$NATIVE_JUST" "$@" ;;
esac

local_justfile=""
directory=$(cd -- "$working_directory" 2>/dev/null && pwd -P) || exec "$NATIVE_JUST" "$@"
while :; do
    for justfile_name in justfile Justfile; do
        if [[ -f "$directory/$justfile_name" ]]; then
            local_justfile="$directory/$justfile_name"
            break 2
        fi
    done
    [[ "$directory" == / ]] && break
    directory=${directory%/*}
    [[ -n "$directory" ]] || directory=/
done

if [[ -n "$local_justfile" ]]; then
    if ! summary=$("$NATIVE_JUST" --justfile "$local_justfile" --summary 2>/dev/null); then
        exec "$NATIVE_JUST" "$@"
    fi
    if [[ " $summary " == *" $recipe "* ]]; then
        exec "$NATIVE_JUST" "$@"
    fi
fi

if [[ ! -r "$GLOBAL_JUSTFILE" || ! -f "$GLOBAL_JUSTFILE" ]]; then
    printf 'Home Pi Infra is not installed or its active Justfile is unavailable.\n' >&2
    exit 1
fi

exec "$NATIVE_JUST" --justfile "$GLOBAL_JUSTFILE" "$@"
