#!/usr/bin/env bash

set -Eeuo pipefail
umask 077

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
completed=("")
disabled=("")
[[ -z "$completed_csv" ]] || IFS=, read -r -a completed <<<"$completed_csv"
[[ -z "$disabled_csv" ]] || IFS=, read -r -a disabled <<<"$disabled_csv"
if [[ -z "$disabled_csv" && -x "$project_root/.venv/bin/python" && -r /etc/home-pi-infra/config.yaml ]]; then
    disabled_csv=$("$project_root/.venv/bin/python" "$project_root/scripts/validate-config.py" \
        --disabled-optional /etc/home-pi-infra/config.yaml)
    [[ -z "$disabled_csv" ]] || IFS=, read -r -a disabled <<<"$disabled_csv"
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

log_root=${log_root_override:-/var/log/home-pi-infra}
if [[ -z "$log_root_override" && -z "$log_override" && "$EUID" -ne 0 ]]; then
    can_create_root_log=false
    if [[ -z "${CI:-}" ]] && command -v sudo >/dev/null 2>&1 \
        && sudo -n true >/dev/null 2>&1; then
        can_create_root_log=true
    fi
    if [[ "$can_create_root_log" != true ]]; then
        if [[ -n "${CI:-}" ]]; then
            log_root="${TMPDIR:-/tmp}/home-pi-infra-${EUID}/logs"
        else
            log_root="${XDG_STATE_HOME:-$HOME/.local/state}/home-pi-infra/logs"
        fi
        mkdir -p -- "$log_root"
        chmod 0700 "$log_root"
        log_root_override=$log_root
    fi
fi
if [[ -n "$log_root_override" ]]; then
    [[ -d "$log_root" && ! -L "$log_root" && "$(python3 -c 'import os,sys; print(os.stat(sys.argv[1],follow_symlinks=False).st_uid)' "$log_root")" == "$EUID" ]] \
        || { printf 'Isolated log directory must be a physical directory owned by the caller\n' >&2; exit 1; }
    python3 -c 'import os,sys; raise SystemExit(bool(os.stat(sys.argv[1],follow_symlinks=False).st_mode & 0o077))' "$log_root" \
        || { printf 'Isolated log directory must have mode 0700 or stricter\n' >&2; exit 1; }
else
    command -v flock >/dev/null 2>&1 || { printf 'flock is required for protected logs\n' >&2; exit 1; }
fi
if [[ -n "$log_override" ]]; then
    [[ -f "$log_override" && ! -L "$log_override" && "$(python3 -c 'import os,sys; print(os.stat(sys.argv[1],follow_symlinks=False).st_uid)' "$log_override")" == "$EUID" ]] \
        || { printf 'The supplied operation log is not a trusted regular file\n' >&2; exit 1; }
    python3 -c 'import os,sys; raise SystemExit(bool(os.stat(sys.argv[1],follow_symlinks=False).st_mode & 0o077))' "$log_override" \
        || { printf 'The operation log must have mode 0600 or stricter\n' >&2; exit 1; }
    log_path=$log_override
else
    if [[ -n "$log_root_override" ]]; then
        :
    elif [[ "$EUID" -eq 0 ]]; then
        [[ ! -L "$log_root" ]] || { printf 'The operation log directory cannot be a symbolic link\n' >&2; exit 1; }
        install -d -o root -g root -m 0711 "$log_root"
        chmod 0711 "$log_root"
    else
        sudo install -d -o root -g root -m 0711 "$log_root"
        [[ ! -L "$log_root" ]] || { printf 'The operation log directory cannot be a symbolic link\n' >&2; exit 1; }
        sudo chmod 0711 "$log_root"
    fi
    if [[ -n "$log_root_override" ]]; then :
    elif [[ "$EUID" -eq 0 ]]; then
        [[ -d "$log_root" && "$(stat -c '%u' "$log_root")" == 0 ]] || { printf 'The operation log directory must be a root-owned directory\n' >&2; exit 1; }
        log_dir_mode=$(stat -c '%a' "$log_root")
        (( (8#$log_dir_mode & 0022) == 0 )) || { printf 'The operation log directory cannot be group/world writable\n' >&2; exit 1; }
    else
        [[ -d "$log_root" && "$(sudo stat -c '%u' "$log_root")" == 0 ]] || { printf 'The operation log directory must be a root-owned directory\n' >&2; exit 1; }
        log_dir_mode=$(sudo stat -c '%a' "$log_root")
        (( (8#$log_dir_mode & 0022) == 0 )) || { printf 'The operation log directory cannot be group/world writable\n' >&2; exit 1; }
    fi
    log_path="$log_root/${operation}-$(date -u +%Y%m%dT%H%M%SZ)-$$.log"
    if [[ -n "$log_root_override" ]]; then
        (umask 077; : >"$log_path")
        chmod 0600 "$log_path"
    elif [[ "$EUID" -eq 0 ]]; then
        install -o root -g root -m 0600 /dev/null "$log_path"
    else
        sudo install -o "$(id -u)" -g "$(id -g)" -m 0600 /dev/null "$log_path"
    fi
    if [[ -n "$log_root_override" ]]; then
        find "$log_root" -maxdepth 1 -type f -name '*.log' -mtime +30 -delete 2>/dev/null || true
    elif [[ "$EUID" -eq 0 ]]; then
        exec 9>"$log_root/.retention.lock"
        flock 9
        find "$log_root" -maxdepth 1 -type f -name '*.log' -mtime +30 -delete 2>/dev/null || true
        flock -u 9
    else
        sudo bash -c 'exec 9>/var/log/home-pi-infra/.retention.lock; flock 9; find /var/log/home-pi-infra -maxdepth 1 -type f -name "*.log" -mtime +30 -delete 2>/dev/null || true; flock -u 9'
    fi
fi

tty_progress=false
if [[ -t 1 && -t 2 && -z "${CI:-}" && "${TERM:-dumb}" != dumb ]]; then tty_progress=true; fi
frames=( '|' '/' '-' )
frame_index=0
current=""
failed=""

status_for() {
    local stage=$1
    if [[ " ${disabled[*]} " == *" $stage "* ]]; then printf '– %s disabled' "$stage"
    elif [[ " ${failed[*]} " == *" $stage "* ]]; then printf '✗ %s failed' "$stage"
    elif [[ " ${completed[*]} " == *" $stage "* ]]; then printf '✓ %s completed' "$stage"
    elif [[ "$current" == "$stage" ]]; then printf '%s %s running' "${frames[frame_index]}" "$stage"
    else printf '· %s pending' "$stage"
    fi
}

draw() {
    local done_count=0 total_count=0 stage
    for stage in "${stages[@]}"; do
        if [[ " ${disabled[*]} " != *" $stage "* ]]; then
            ((total_count += 1))
            if [[ " ${completed[*]} " == *" $stage "* ]]; then ((done_count += 1)); fi
        fi
    done
    if [[ "$tty_progress" == true ]]; then
        if [[ -n "$current" ]]; then
            printf '\r\033[K[%d/%d] %s running %s' "$done_count" "$total_count" "$current" "${frames[frame_index]}"
        fi
    fi
}

render_plan() {
    local rows=() stage
    for stage in "${stages[@]}"; do rows+=("$(status_for "$stage")"); done
    printf '  Stages: %s\n' "${rows[*]}"
}

count_progress() {
    local stage
    progress_done=0
    progress_total=0
    for stage in "${stages[@]}"; do
        if [[ " ${disabled[*]} " != *" $stage "* ]]; then
            ((progress_total += 1))
            if [[ " ${completed[*]} " == *" $stage "* ]]; then ((progress_done += 1)); fi
        fi
    done
}

restore_terminal() {
    if [[ "$tty_progress" == true ]]; then printf '\r\033[K' >&2; fi
}
secure_log() {
    if [[ -z "$log_override" && -z "$log_root_override" && "$EUID" -ne 0 && -f "$log_path" ]]; then
        sudo chown root:root "$log_path" 2>/dev/null || true
        sudo chmod 0600 "$log_path" 2>/dev/null || true
    fi
}
on_exit() { restore_terminal; secure_log; }
on_signal() {
    local received_signal=$1
    local exit_status=130
    case "$received_signal" in
        INT) exit_status=130 ;;
        TERM) exit_status=143 ;;
        HUP) exit_status=129 ;;
    esac
    if [[ "$tty_progress" == true ]]; then printf '\r\033[K' >&2; fi
    if [[ -n "$child_pid" ]]; then
        if [[ "${child_is_group:-false}" == true ]]; then kill -TERM -- "-$child_pid" 2>/dev/null || true
        else kill -TERM "$child_pid" 2>/dev/null || true
        fi
    fi
    [[ -z "$child_pid" ]] || wait "$child_pid" 2>/dev/null || true
    [[ -z "${reader_pid:-}" ]] || wait "$reader_pid" 2>/dev/null || true
    [[ -z "${fifo_directory:-}" ]] || rm -rf -- "$fifo_directory"
    exit "$exit_status"
}
trap on_exit EXIT
trap 'on_signal INT' INT
trap 'on_signal TERM' TERM
trap 'on_signal HUP' HUP
child_pid=""
child_is_group=false
reader_pid=""
fifo_directory=""

operation_label=$(capitalize "$operation")
[[ "$continuation" == true ]] || printf 'Home Pi Infra · %s\n' "$operation_label"
render_plan
draw

export HOME_PI_INFRA_VERBOSE=0
[[ "$verbose" != true ]] || export HOME_PI_INFRA_VERBOSE=1
export HOME_PI_INFRA_LOG_PATH="$log_path"
status=0
flat_offset=0
for ((index = 0; index < ${#run_names[@]}; index++)); do
    stage=${run_names[index]}
    current=$stage
    draw
    if [[ "$tty_progress" != true ]]; then
        count_progress
        printf '  · %s running [%d/%d]\n' "$stage" "$progress_done" "$progress_total"
    fi
    command=()
    for ((arg_index = 0; arg_index < run_lengths[index]; arg_index++)); do
        command+=("${flat_commands[flat_offset]}")
        ((flat_offset += 1))
    done
    fifo_directory=$(mktemp -d "${TMPDIR:-/tmp}/hpi-stage.XXXXXX")
    fifo="$fifo_directory/output"
    mkfifo -m 0600 "$fifo"
    if command -v setsid >/dev/null 2>&1; then
        (cd "$project_root" && exec setsid -- "${command[@]}") >"$fifo" 2>&1 &
        child_is_group=true
    else
        (cd "$project_root" && exec "${command[@]}") >"$fifo" 2>&1 &
        child_is_group=false
    fi
    child_pid=$!
    while IFS= read -r line; do
        printf '%s\n' "$line" >>"$log_path"
        if [[ "$verbose" == true ]]; then
            if [[ "$tty_progress" == true ]]; then printf '\r\033[K'; fi
            printf '%s\n' "$line"
        elif [[ "$stage" == Bootstrap || "$stage" == Deploy || "$stage" == Readiness ]]; then
            if [[ "$tty_progress" == true ]]; then printf '\r\033[K'; fi
            printf '%s\n' "$line"
        elif [[ "$line" == *WARNING* || "$line" == *Warning* || "$line" == *warning* || "$line" == *FAILED* || "$line" == *fatal:* ]]; then
            if [[ "$tty_progress" == true ]]; then printf '\r\033[K'; fi
            printf '%s\n' "$line" >&2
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
    rm -f -- "$fifo"
    rmdir -- "$fifo_directory"
    child_pid=""
    child_is_group=false
    fifo_directory=""
    if ((status)); then
        failed=$stage
        current=""
        restore_terminal
        printf '✗ %s failed (exit %d). Diagnostics: %s\n' "$stage" "$status" "$log_path" >&2
        exit "$status"
    fi
    completed+=("$stage")
    current=""
    restore_terminal
    local_done_count=0 local_total_count=0
    for completed_stage in "${completed[@]}"; do
        [[ " ${disabled[*]} " == *" $completed_stage "* ]] || ((local_done_count += 1))
    done
    for planned_stage in "${stages[@]}"; do
        [[ " ${disabled[*]} " == *" $planned_stage "* ]] || ((local_total_count += 1))
    done
    if ((index + 1 < ${#run_names[@]})); then
        printf '  ✓ %s completed [%d/%d]\n' "$stage" "$local_done_count" "$local_total_count"
    elif [[ "$stage" == "$operation_label" ]]; then
        printf '✓ %s completed [%d/%d]. Log: %s\n' "$stage" "$local_done_count" "$local_total_count" "$log_path"
    else
        printf '✓ %s completed; %s completed [%d/%d]. Log: %s\n' \
            "$stage" "$operation_label" "$local_done_count" "$local_total_count" "$log_path"
    fi
done
restore_terminal
