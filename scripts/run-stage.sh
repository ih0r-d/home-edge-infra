#!/usr/bin/env bash

set -Eeuo pipefail
umask 077

# shellcheck source=scripts/project.sh
source "${BASH_SOURCE[0]%/*}/project.sh"

usage() {
    printf 'Usage: run-stage.sh OPERATION VERBOSE ROOT --plan NAME,... [--completed NAME,...] [--disabled NAME,...] [--run NAME -- COMMAND... ]...\n' >&2
    exit 2
}
capitalize() { printf '%s' "$1" | awk '{ print toupper(substr($0, 1, 1)) substr($0, 2) }'; }

(( $# >= 5 )) || usage
operation=$1
verbose=$2
project_root=$3
shift 3
case "$verbose" in true|verbose=true) verbose=true ;; false|verbose=false) verbose=false ;; *) usage ;; esac
[[ "$1" == --plan && $# -ge 2 ]] || usage
IFS=, read -r -a stages <<<"$2"
shift 2
completed_csv=""
disabled_csv=""
log_override=""
log_root_override=""
continuation=false
while (($#)); do
    case "$1" in
        --completed) (($# >= 2)) || usage; completed_csv=$2; shift 2 ;;
        --disabled) (($# >= 2)) || usage; disabled_csv=$2; shift 2 ;;
        --log-file) (($# >= 2)) || usage; log_override=$2; shift 2 ;;
        --log-root) (($# >= 2)) || usage; log_root_override=$2; shift 2 ;;
        --continuation) continuation=true; shift ;;
        --run) break ;;
        *) usage ;;
    esac
done
# The tagged legacy installer acquires FD 9 and delegates the final stages
# to this verified target release. Keep old physical paths for its rollback
# and for the absolute paths recorded in existing Python environments.
legacy_handoff=false
if [[ "$continuation" == true && "$log_override" == /var/log/home-pi-infra/* ]]; then
    legacy_handoff=true
    legacy_install=/opt/home-pi-infra
    edge_install=$PROJECT_INSTALL_ROOT
    legacy_config=/etc/home-pi-infra
    edge_config=$PROJECT_CONFIG_ROOT
    protected_parent() {
        local path=$1 mode
        [[ -d "$path" && ! -L "$path" && "$(stat -c '%u' -- "$path")" == 0 ]] || return 1
        mode=$(stat -c '%a' -- "$path")
        (( (8#$mode & 0022) == 0 ))
    }
    migration_fail() { printf '[FAIL] Migration: %s\n' "$1" >&2; exit 1; }
    link_available() {
        local link=$1 target=$2
        if [[ -L "$link" ]]; then
            [[ "$(stat -c '%u' -- "$link")" == 0 && "$(readlink -- "$link")" == "$target" ]]
        else
            [[ ! -e "$link" ]]
        fi
    }
    [[ "$EUID" == 0 && /proc/$$/fd/9 -ef /run/lock/home-pi-infra-install.lock \
        && "$project_root" == "$legacy_install"/releases/*/ansible ]] \
        || migration_fail "the inherited lifecycle lock or verified release path is unavailable"
    legacy_lock=/run/lock/home-pi-infra-install.lock
    [[ -f "$legacy_lock" && ! -L "$legacy_lock" && "$(stat -c '%u' -- "$legacy_lock")" == 0 ]] \
        || migration_fail "the inherited lifecycle lock is untrusted"
    legacy_lock_mode=$(stat -c '%a' -- "$legacy_lock")
    (( (8#$legacy_lock_mode & 0022) == 0 )) || migration_fail "the inherited lifecycle lock is writable by others"
    flock -n 9 || migration_fail "the inherited lifecycle lock is held by another operation"
    for path in /opt /etc "$legacy_install" "$legacy_install/releases" "$legacy_config"; do
        protected_parent "$path" || migration_fail "untrusted directory $path"
    done
    if [[ -e "$edge_install" || -L "$edge_install" ]]; then
        protected_parent "$edge_install" || migration_fail "untrusted destination $edge_install"
        # A physical directory with a native layout or unexpected contents is
        # never merged into the legacy installation.
        (
            shopt -s dotglob nullglob
            for path in "$edge_install"/*; do
                [[ "$path" == "$edge_install/releases" || "$path" == "$edge_install/current" ]] || exit 1
            done
        ) || migration_fail "the destination contains unrelated files"
    fi
    if ! link_available "$edge_install/releases" "$legacy_install/releases" \
        || ! link_available "$edge_install/current" "$legacy_install/current" \
        || ! link_available "$edge_config" "$legacy_config"; then
        migration_fail "the canonical destination is already in use"
    fi
    [[ -d "$edge_install" ]] || install -d -o root -g root -m 0755 "$edge_install"
    for pair in releases current; do
        [[ -L "$edge_install/$pair" ]] || ln -sT -- "$legacy_install/$pair" "$edge_install/$pair"
    done
    [[ -L "$edge_config" ]] || ln -sT -- "$legacy_config" "$edge_config"
fi
completed=("")
disabled=("")
[[ -z "$completed_csv" ]] || IFS=, read -r -a completed <<<"$completed_csv"
[[ -z "$disabled_csv" ]] || IFS=, read -r -a disabled <<<"$disabled_csv"
if [[ -z "$disabled_csv" && "$operation" =~ ^(bootstrap|deploy)$ ]]; then
    release_root=$(cd -- "$project_root/.." && pwd -P)
    if [[ -x "$release_root/.venv/bin/python" && -r "$PROJECT_CONFIG_PATH" ]]; then
        disabled_csv=$("$release_root/.venv/bin/python" "$release_root/scripts/validate-config.py" \
            --disabled-optional "$PROJECT_CONFIG_PATH")
        [[ -z "$disabled_csv" ]] || IFS=, read -r -a disabled <<<"$disabled_csv"
    fi
fi
run_names=()
run_lengths=()
flat_commands=()
while (($#)); do
    [[ "$1" == --run && $# -ge 4 ]] || usage
    run_names+=("$2")
    [[ "$3" == -- ]] || usage
    shift 3
    command=()
    while (($#)) && [[ "$1" != --run ]]; do command+=("$1"); shift; done
    ((${#command[@]})) || usage
    run_lengths+=("${#command[@]}")
    flat_commands+=("${command[@]}")
done

for stage in "${stages[@]}"; do [[ -n "$stage" ]] || usage; done
for stage in "${run_names[@]}"; do
    [[ " ${stages[*]} " == *" $stage "* ]] || usage
done

log_root=${log_root_override:-$PROJECT_LOG_ROOT}
private_log=false
if [[ -z "$log_root_override" && -z "$log_override" && "$EUID" -ne 0 ]]; then
    private_log=true
    if [[ -n "${CI:-}" ]]; then
        log_root="${TMPDIR:-/tmp}/$PROJECT_SLUG-${EUID}/logs"
    else
        log_root="${XDG_STATE_HOME:-$HOME/.local/state}/$PROJECT_SLUG/logs"
    fi
    mkdir -p -- "$log_root"
elif [[ -n "$log_root_override" ]]; then
    private_log=true
fi
if [[ -n "$log_override" ]]; then
    log_path=$log_override
    python3 - "$log_path" "$EUID" <<'PYLOG'
import os, stat, sys
metadata = os.lstat(sys.argv[1])
if not stat.S_ISREG(metadata.st_mode) or metadata.st_uid != int(sys.argv[2]) or metadata.st_mode & 0o077:
    raise SystemExit("The supplied operation log must be a trusted private file")
PYLOG
else
    if [[ "$private_log" == false && ! -e "$log_root" && ! -L "$log_root" ]]; then
        install -d -o root -g root -m 0700 -- "$log_root"
    fi
    python3 - "$log_root" "$EUID" "$private_log" <<'PYLOG'
import os, stat, sys
metadata = os.lstat(sys.argv[1])
forbidden = 0o077 if sys.argv[3] == "true" else 0o022
if not stat.S_ISDIR(metadata.st_mode) or metadata.st_uid != int(sys.argv[2]) or metadata.st_mode & forbidden:
    raise SystemExit("The operation log directory must be protected and owned by the caller")
PYLOG
    log_path=$(mktemp "$log_root/${operation// /-}-$(date -u +%Y%m%dT%H%M%SZ).XXXXXX")
    mv -- "$log_path" "$log_path.log"
    log_path+=.log
    find "$log_root" -maxdepth 1 -type f -name '*.log' -mtime +30 -delete
fi

if [[ "$legacy_handoff" == true ]]; then
    [[ ! -L "$log_root" ]] || migration_fail "untrusted log directory"
    [[ -d "$log_root" ]] || install -d -o root -g root -m 0700 -- "$log_root"
    protected_parent "$log_root" || migration_fail "untrusted log directory"
    legacy_log=$log_path
    log_path=$(mktemp "$log_root/migration-$(date -u +%Y%m%dT%H%M%SZ).XXXXXX")
    mv -- "$log_path" "$log_path.log"
    log_path+=.log
    cat -- "$legacy_log" >>"$log_path"
    find "$log_root" -maxdepth 1 -type f -name '*.log' -mtime +30 -delete
fi

tty_progress=false
if [[ -t 1 && -t 2 && -z "${CI:-}" && "${TERM:-dumb}" != dumb ]]; then tty_progress=true; fi
if [[ "$tty_progress" != true || -n "${NO_COLOR:-}" ]]; then
    export ANSIBLE_FORCE_COLOR=0 ANSIBLE_NOCOLOR=1
fi
frames=( '|' '/' '-' )
frame_index=0
current=""

contains_stage() {
    local wanted=$1 stage
    shift
    for stage in "$@"; do [[ "$stage" != "$wanted" ]] || return 0; done
    return 1
}

draw() {
    if [[ "$tty_progress" == true && -n "$current" ]]; then
        local prefix=""
        if ((progress_total > 1)); then prefix="[$progress_done/$progress_total] "; fi
        printf '\r\033[K%s[RUN] %s %s' "$prefix" "$current" "${frames[frame_index]}"
    fi
}

count_progress() {
    local stage
    progress_done=0
    progress_total=0
    for stage in "${stages[@]}"; do
        if ! contains_stage "$stage" "${disabled[@]}"; then
            ((progress_total += 1))
            if contains_stage "$stage" "${completed[@]}"; then ((progress_done += 1)); fi
        fi
    done
}

restore_terminal() {
    if [[ "$tty_progress" == true ]]; then printf '\r\033[K' >&2; fi
}
on_exit() { restore_terminal; }
child_pid=""
reader_pid=""
fifo_directory=""
on_signal() {
    local received_signal=$1
    local exit_status=130
    case "$received_signal" in
        INT) exit_status=130 ;;
        TERM) exit_status=143 ;;
        HUP) exit_status=129 ;;
    esac
    restore_terminal
    if [[ -n "$child_pid" ]]; then
        local attempt
        kill -TERM -- "-$child_pid" 2>/dev/null || kill -TERM "$child_pid" 2>/dev/null || true
        for ((attempt = 0; attempt < 10; attempt++)); do
            kill -0 -- "-$child_pid" 2>/dev/null || break
            sleep 0.1
        done
        kill -KILL -- "-$child_pid" 2>/dev/null || true
    fi
    [[ -z "$reader_pid" ]] || kill -TERM "$reader_pid" 2>/dev/null || true
    [[ -z "$child_pid" ]] || wait "$child_pid" 2>/dev/null || true
    [[ -z "$reader_pid" ]] || wait "$reader_pid" 2>/dev/null || true
    [[ -z "$fifo_directory" ]] || rm -rf -- "$fifo_directory"
    printf '[FAIL] %s interrupted (exit %d).\nLog: %s\n' "${current:-$operation}" "$exit_status" "$log_path" >&2
    exit "$exit_status"
}
trap on_exit EXIT
trap 'on_signal INT' INT
trap 'on_signal TERM' TERM
trap 'on_signal HUP' HUP
operation_label=$(capitalize "$operation")
[[ "$continuation" == true ]] || printf '%s | %s\n' "$PROJECT_NAME" "$operation_label"
printf '%s %s started (verbose=%s)\n' "$(date -u +%FT%TZ)" "$operation_label" "$verbose" >>"$log_path"

export HOME_EDGE_INFRA_VERBOSE=0
[[ "$verbose" != true ]] || export HOME_EDGE_INFRA_VERBOSE=1
export HOME_EDGE_INFRA_LOG_PATH="$log_path"
if [[ -f "$project_root/callback_plugins/home_pi_compact.py" ]]; then
    # A legacy rollback still runs the original playbooks.
    export HOME_PI_INFRA_VERBOSE=$HOME_EDGE_INFRA_VERBOSE HOME_PI_INFRA_LOG_PATH=$log_path
fi

status=0
changes=0 warnings=0 failures=0
statistics_seen=false
aggregate=false
if [[ "$continuation" == true || "$operation" == doctor ]]; then aggregate=true; fi
stats_pattern='^Changed: ([0-9]+) +[|]? *Warnings: ([0-9]+) +[|]? *Failed: ([0-9]+)$'
flat_offset=0
count_progress
if [[ "$continuation" != true && "${#run_names[@]}" -gt 1 ]]; then
    printf '[PENDING] %s\n' "${run_names[*]}"
fi
for ((index = 0; index < ${#run_names[@]}; index++)); do
    stage=${run_names[index]}
    current=$stage
    draw
    if [[ "$tty_progress" != true && "$continuation" != true ]]; then printf '[RUN] %s\n' "$stage"; fi
    command=()
    for ((arg_index = 0; arg_index < run_lengths[index]; arg_index++)); do
        command+=("${flat_commands[flat_offset]}")
        ((flat_offset += 1))
    done

    # Restore the native Just executable only after the readiness stage succeeds.
    if [[ "$stage" == Activation && "$continuation" == true && -L "$PROJECT_CONFIG_ROOT" \
        && -f "$project_root/callback_plugins/home_edge_infra_compact.py" ]]; then
        command=(bash -e -c 'uv run --no-sync --locked ansible-playbook playbooks/bootstrap.yaml --tags hei-activate; exec "$@"' _ "${command[@]}")
    fi

    native_compact=false
    if [[ -f "$project_root/callback_plugins/home_edge_infra_compact.py" &&
        ( "$stage" == Bootstrap || "$stage" == Readiness || "$stage" == Activation ) ]]; then
        native_compact=true
    fi
    printf '%s START %s\n' "$(date -u +%FT%TZ)" "$stage" >>"$log_path"
    fifo_directory=$(mktemp -d "${TMPDIR:-/tmp}/hei-stage.XXXXXX")
    fifo="$fifo_directory/output"
    mkfifo -m 0600 "$fifo"
    # A new session keeps the child tree separate from the operator's foreground
    # process group. PTYs without a controlling terminal also work this way.
    (cd -- "$project_root" && exec python3 -c 'import os, sys; os.setsid(); os.execvp(sys.argv[1], sys.argv[1:])' \
        "${command[@]}") >"$fifo" 2>&1 &
    child_pid=$!
    while IFS= read -r line || [[ -n "$line" ]]; do
        printf '%s\n' "$line" >>"$log_path"
        if [[ "$aggregate" == true && "$line" =~ $stats_pattern ]]; then
            printf '%s %s %s\n' "${BASH_REMATCH[@]:1:3}" >> "$fifo_directory/statistics"
            [[ "$verbose" == true ]] || continue
        fi
        if [[ "$verbose" == true || "$native_compact" == true ]]; then
            restore_terminal
            case "$line" in
                '[FAIL]'*|'[ERROR]'*) printf '%s\n' "$line" >&2 ;;
                *) printf '%s\n' "$line" ;;
            esac
        else
            case "$line" in
                '[WARN]'*|'[WARNING]'*|'[DEPRECATION WARNING]'*|'[FAIL]'*|'[ERROR]'*|warning:\ *|WARNING:\ *|error:\ *|ERROR:\ *|ERROR!\ *|W:\ *|E:\ *|fatal:\ *|failed:\ *)
                    restore_terminal
                    printf '%s\n' "$line" >&2 ;;
                '[CHANGED]'*|Changed:\ *|'[OK]'*)
                    restore_terminal
                    printf '%s\n' "$line" ;;
            esac
        fi
    done <"$fifo" &
    reader_pid=$!
    while kill -0 "$child_pid" 2>/dev/null; do
        if [[ "$tty_progress" == true ]]; then
            frame_index=$(((frame_index + 1) % ${#frames[@]}))
            draw
        fi
        sleep 0.12
    done
    wait "$child_pid" || status=$?
    wait "$reader_pid" || true
    reader_pid=""
    if [[ -f "$fifo_directory/statistics" ]]; then
        while read -r changed warned failed; do
            changes=$((changes + changed))
            warnings=$((warnings + warned))
            failures=$((failures + failed))
            statistics_seen=true
        done < "$fifo_directory/statistics"
        rm -f -- "$fifo_directory/statistics"
    fi
    rm -f -- "$fifo"
    rmdir -- "$fifo_directory"
    child_pid=""
    fifo_directory=""
    restore_terminal
    printf '%s END %s (exit %d)\n' "$(date -u +%FT%TZ)" "$stage" "$status" >>"$log_path"
    if ((status)); then
        printf '[FAIL] %s failed (exit %d).\n' "$stage" "$status" >&2
        if [[ "$statistics_seen" == true ]]; then
            printf 'Changed: %d | Warnings: %d | Failed: %d\n' "$changes" "$warnings" "$failures"
        fi
        printf 'Log: %s\n' "$log_path" >&2
        exit "$status"
    fi
    completed+=("$stage")
    current=""
    case "$operation:$stage" in
        bootstrap:Bootstrap) printf '[OK] Infrastructure reconciled\n' ;;
        deploy:Readiness) printf '[OK] Platform readiness verified\n' ;;
        doctor:Diagnostics) printf 'All checks passed.\n' ;;
        *) printf '[OK] %s\n' "$stage" ;;
    esac
    count_progress
done

for stage in "${disabled[@]}"; do
    [[ -z "$stage" ]] || printf '[SKIP] %s disabled or inapplicable\n' "$stage"
done
if [[ "$continuation" == true || ${#run_names[@]} -gt 1 ]]; then
    printf '%s successful [%d/%d]\n' "$operation_label" "$progress_done" "$progress_total"
fi
if [[ "$statistics_seen" == true && "$operation" != doctor ]]; then
    printf 'Changed: %d | Warnings: %d | Failed: %d\n' "$changes" "$warnings" "$failures"
fi
printf 'Log: %s\n' "$log_path"
