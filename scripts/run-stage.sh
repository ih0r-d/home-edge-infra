#!/usr/bin/env bash

set -Eeuo pipefail
umask 077

# Validate the first library before it can supply any trust checks.
project_library_is_trusted() {
    local caller=$1 path=$2 metadata owner mode expected_owner release
    local installed=false
    if [[ "$caller" == /opt/home-edge-infra/* || "$caller" == /opt/home-pi-infra/* ||
        "$path" == /opt/home-edge-infra/* || "$path" == /opt/home-pi-infra/* ]]; then
        release=${path%/scripts/project.sh}
        [[ "${release%/*}" == /opt/home-edge-infra/releases || "${release%/*}" == /opt/home-pi-infra/releases ]] ||
            return 1
        installed=true
        expected_owner=0
    else
        # A directly selected checkout can belong to its developer.
        expected_owner=$(/usr/bin/stat -c '%u' -- "${path%/*}" 2>/dev/null ||
            /usr/bin/stat -f '%u' -- "${path%/*}") || return 1
    fi
    [[ -f "$path" ]] || return 1
    while :; do
        [[ ! -L "$path" ]] || return 1
        metadata=$(/usr/bin/stat -c '%u %a' -- "$path" 2>/dev/null ||
            /usr/bin/stat -f '%u %Lp' -- "$path") || return 1
        read -r owner mode <<< "$metadata"
        [[ "$owner" == "$expected_owner" || "$owner" == 0 ]] && (( (8#$mode & 0022) == 0 )) || return 1
        [[ "$path" != / && ( "$installed" == true || "${path##*/}" != scripts ) ]] || return 0
        path=${path%/*}
        path=${path:-/}
    done
}

runner_path=${BASH_SOURCE[0]}
[[ "$runner_path" == /* ]] || runner_path=$PWD/$runner_path
runner_directory=$(cd -- "${runner_path%/*}" && pwd -P)
project_library="$runner_directory/project.sh"
if ! project_library_is_trusted "$runner_path" "$project_library"; then
    printf '[ERROR] The release has invalid or unsafe project metadata.\n' >&2
    exit 1
fi
# shellcheck source=scripts/project.sh
source "$project_library"

if [[ $# == 1 && "$1" == --check-platform ]]; then
    hei_check_platform
    exit
fi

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
elapsed_offset=0
lifecycle=false
while (($#)); do
    case "$1" in
        --completed) (($# >= 2)) || usage; completed_csv=$2; shift 2 ;;
        --disabled) (($# >= 2)) || usage; disabled_csv=$2; shift 2 ;;
        --log-file) (($# >= 2)) || usage; log_override=$2; shift 2 ;;
        --log-root) (($# >= 2)) || usage; log_root_override=$2; shift 2 ;;
        --continuation) continuation=true; shift ;;
        --elapsed) (($# >= 2)) || usage; elapsed_offset=$2; shift 2 ;;
        --lifecycle) lifecycle=true; shift ;;
        --run) break ;;
        *) usage ;;
    esac
done

if [[ "$lifecycle" == true || "$operation" == bootstrap || "$operation" == deploy ||
    ( "$continuation" == true && "$log_override" == /var/log/home-pi-infra/* ) ]]; then
    fail() { printf '[ERROR] %s\n' "$1" >&2; exit 1; }
    hei_check_platform
fi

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

if [[ "$operation" == bootstrap && "$EUID" == 0 && "$PROJECT_CURRENT_LINK" -ef "$project_root/.." ]]; then
    lifecycle=true
fi
if [[ "$lifecycle" == true ]]; then
    [[ "$EUID" == 0 ]] || { printf '[ERROR] This operation requires root privileges.\n' >&2; exit 1; }
    release_root=$(cd -- "$project_root/.." && pwd -P)
    lock_stage=""
    trap '[[ -z "$lock_stage" ]] || rm -f -- "$lock_stage"' EXIT
    lock_path=/run/lock/$PROJECT_SLUG-install.lock
    if [[ -L /opt/home-pi-infra/current || -e /opt/home-pi-infra/current ]]; then
        lock_path=/run/lock/home-pi-infra-install.lock
    fi
    acquire_lifecycle_lock "$lock_path"
    recovery_root=$PROJECT_INSTALL_ROOT
    [[ "$lock_path" != /run/lock/home-pi-infra-install.lock ]] || recovery_root=/opt/home-pi-infra
    recover_pending_activation "$recovery_root"
    [[ "$PROJECT_CURRENT_LINK" -ef "$release_root" ]] || fail "The active release changed. Retry this operation."
    if [[ ! -x "$release_root/.venv/bin/ansible-playbook" ]]; then
        fail "The installed Ansible environment is missing. Recover the active release before applying changes."
    fi
fi

completed=("")
disabled=("")
[[ -z "$completed_csv" ]] || IFS=, read -r -a completed <<<"$completed_csv"
[[ -z "$disabled_csv" ]] || IFS=, read -r -a disabled <<<"$disabled_csv"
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
current=""
child_pid=""
reader_pid=""
fifo_directory=""
progress_directory=""
activation_snapshot=""
finish() {
    local status=$?
    trap '' HUP INT TERM
    if [[ -n "$activation_snapshot" ]]; then
        if ! /usr/bin/python3 -I "$activation_helper" recover "$activation_root"; then
            printf '[ERROR] Could not restore the installed HEI interface. Recovery files: %s\n' "$activation_snapshot" >&2
            ((status != 0)) || status=1
            exit "$status"
        fi
    fi
    [[ -z "$progress_directory" ]] || rm -rf -- "$progress_directory"
    exit "$status"
}
on_signal() {
    local received_signal=$1
    local exit_status=130
    case "$received_signal" in
        INT) exit_status=130 ;;
        TERM) exit_status=143 ;;
        HUP) exit_status=129 ;;
    esac
    if [[ -n "$child_pid" ]]; then
        local attempt
        kill -TERM -- "-$child_pid" 2>/dev/null || kill -TERM "$child_pid" 2>/dev/null || true
        for ((attempt = 0; attempt < 10; attempt++)); do
            kill -0 -- "-$child_pid" 2>/dev/null || break
            sleep 0.1
        done
        if ((attempt == 10)); then
            kill -KILL -- "-$child_pid" 2>/dev/null || true
        fi
    fi
    [[ -z "$reader_pid" ]] || kill -TERM "$reader_pid" 2>/dev/null || true
    [[ -z "$child_pid" ]] || wait "$child_pid" 2>/dev/null || true
    [[ -z "$reader_pid" ]] || wait "$reader_pid" 2>/dev/null || true
    printf '[FAIL] %s interrupted (exit %d).\nLog: %s\n' "${current:-$operation}" "$exit_status" "$log_path" >&2
    exit "$exit_status"
}
trap finish EXIT
trap 'on_signal INT' INT
trap 'on_signal TERM' TERM
trap 'on_signal HUP' HUP
operation_label=$(capitalize "$operation")
if [[ "$operation" == apply-* ]]; then operation_label="Apply: $(capitalize "${operation#apply-}")"; fi
if [[ "$continuation" != true ]]; then
    printf '%s | %s\n' "$PROJECT_NAME" "$operation_label"
    for version_file in "$project_root/VERSION" "$project_root/../VERSION"; do
        if [[ -r "$version_file" ]]; then
            deployment_root=$(cd -- "${version_file%/*}" && pwd -P)
            if ! active_version=$(hei_deployment_identity "$deployment_root"); then
                printf '[ERROR] The release has invalid or unsafe deployment metadata.\n' >&2
                exit 1
            fi
            printf 'Release: v%s\n' "$active_version"
            break
        fi
    done
fi
printf '%s %s started (verbose=%s)\n' "$(date -u +%FT%TZ)" "$operation_label" "$verbose" >>"$log_path"

export HOME_EDGE_INFRA_VERBOSE=0
[[ "$verbose" != true ]] || export HOME_EDGE_INFRA_VERBOSE=1
export HOME_EDGE_INFRA_LOG_PATH="$log_path"
status=0
changes=0 warnings=0 failures=0
statistics_seen=false
flat_offset=0
progress_directory=$(mktemp -d "${TMPDIR:-/tmp}/hei-stage.XXXXXX")
if [[ "$continuation" == true ]]; then
    activation_helper="${BASH_SOURCE[0]%/*}/hei-activation.py"
    activation_target=$(cd -- "$project_root/.." && pwd -P)
    activation_root=${activation_target%/releases/*}
    activation_snapshot="$activation_root/.hei-activation"
    /usr/bin/python3 -I "$activation_helper" recover "$activation_root"
    /usr/bin/python3 -I "$activation_helper" prepare "$activation_root" "$activation_target"
fi
component=""
if [[ -f "$project_root/playbooks/tasks/provisioning.yaml" ]]; then
    case "$operation" in
        apply-*) component=${operation#apply-} ;;
        bootstrap|Install\ *|Update\ *|Rollback\ *) component=all ;;
    esac
fi
if [[ "$component" == all ]]; then
    # Historical installers append optional component names as extra shell stages.
    filtered_stages=()
    for stage in "${stages[@]}"; do
        case "$stage" in Tailscale|Samba|Cockpit|Restic) ;; *) filtered_stages+=("$stage") ;; esac
    done
    stages=("${filtered_stages[@]}")
fi
stage_csv=$(IFS=,; printf '%s' "${stages[*]}")
elapsed() {
    local seconds=$((SECONDS + elapsed_offset))
    printf '%02d:%02d' "$((seconds / 60))" "$((seconds % 60))"
}
print_statistics() {
    if [[ "$statistics_seen" == true ]]; then
        printf 'Changed tasks: %d | Warnings: %d | Failed: %d\n' "$changes" "$warnings" "$failures"
    fi
    printf 'Elapsed: %s\nLog: %s\n' "$(elapsed)" "$log_path"
}
for ((index = 0; index < ${#run_names[@]}; index++)); do
    stage=${run_names[index]}
    current=$stage
    command=()
    for ((arg_index = 0; arg_index < run_lengths[index]; arg_index++)); do
        command+=("${flat_commands[flat_offset]}")
        ((flat_offset += 1))
    done

    # Install the active CLI only after readiness. Preserve the historical
    # Just restoration path when activating the transitional release.
    unset HOME_EDGE_INFRA_DEFER_LAUNCHER
    if [[ "$continuation" == true && "$stage" == Bootstrap && "$component" == all ]]; then
        export HOME_EDGE_INFRA_DEFER_LAUNCHER=1
    fi
    if [[ "$continuation" == true && "$stage" == Activation ]]; then
        command=(true)
        if [[ "$component" == all ]]; then
            activation_tags=hei-cli-activate
            if [[ -L "$PROJECT_CONFIG_ROOT" ]]; then
                activation_tags+=,hei-activate
            fi
            command=(uv run --no-sync --locked ansible-playbook playbooks/bootstrap.yaml --tags "$activation_tags")
        fi
    fi

    native_compact=false
    if [[ -f "$project_root/callback_plugins/home_edge_infra_compact.py" &&
        ( "$stage" == Bootstrap || "$stage" == Readiness || "$stage" == Activation ) ]]; then
        native_compact=true
    fi
    printf '%s START %s\n' "$(date -u +%FT%TZ)" "$stage" >>"$log_path"
    fifo_directory="$progress_directory/$index"
    mkdir -- "$fifo_directory"
    fifo="$fifo_directory/output"
    mkfifo -m 0600 "$fifo"
    # Open both endpoints before spawning either child so a failed renderer
    # cannot leave the command blocked opening the FIFO.
    exec 8<>"$fifo"
    exec 7<"$fifo"
    exec 6>"$fifo"
    exec 8>&-
    export HOME_EDGE_INFRA_PROGRESS_EVENTS="$fifo_directory/events"
    touch -- "$HOME_EDGE_INFRA_PROGRESS_EVENTS"
    render_flags=()
    [[ "$verbose" != true ]] || render_flags+=(--verbose)
    [[ "$native_compact" != true ]] || render_flags+=(--native)
    completed_argument=$(IFS=,; printf '%s' "${completed[*]}")
    completed_argument=${completed_argument#,}
    python3 "${BASH_SOURCE[0]%/*}/stage-progress.py" "$HOME_EDGE_INFRA_PROGRESS_EVENTS" \
        "$log_path" "$fifo_directory/status" "$progress_directory/state" "$fifo_directory/statistics" \
        "$stage_csv" "$completed_argument" "$disabled_csv" "$stage" "$component" \
        "$((SECONDS + elapsed_offset))" ${render_flags[@]+"${render_flags[@]}"} <&7 7<&- 6>&- 9>&- &
    reader_pid=$!
    # A distinct child session lets the runner clean up subprocesses together.
    (cd -- "$project_root" && exec python3 -c 'import os, sys; os.setsid(); os.execvp(sys.argv[1], sys.argv[1:])' \
        "${command[@]}") >&6 2>&1 6>&- 7<&- 9>&- &
    child_pid=$!
    exec 6>&- 7<&-
    wait "$child_pid" || status=$?
    child_pid=""
    if (( status == 0 )) && [[ "$continuation" == true && "$stage" == Activation ]]; then
        /usr/bin/python3 -I "$activation_helper" commit "$activation_root" || status=$?
        if (( status == 0 )); then activation_snapshot=""; fi
    fi
    printf '%d\n' "$status" > "$fifo_directory/status.pending"
    mv -- "$fifo_directory/status.pending" "$fifo_directory/status"
    reader_status=0
    wait "$reader_pid" || reader_status=$?
    reader_pid=""
    if (( status == 0 && reader_status != 0 )); then status=$reader_status; fi
    if [[ -f "$fifo_directory/statistics" ]]; then
        read -r changed warned failed < "$fifo_directory/statistics"
        changes=$((changes + changed))
        warnings=$((warnings + warned))
        failures=$((failures + failed))
        statistics_seen=true
    fi
    unset HOME_EDGE_INFRA_PROGRESS_EVENTS
    printf '%s END %s (exit %d)\n' "$(date -u +%FT%TZ)" "$stage" "$status" >>"$log_path"
    if ((status)); then
        printf '[FAIL] %s failed (exit %d).\n' "$stage" "$status" >&2
        print_statistics
        exit "$status"
    fi
    completed+=("$stage")
    current=""
    case "$operation:$stage" in
        bootstrap:Bootstrap|apply-all:Readiness) printf '[OK] Infrastructure reconciled\n' ;;
        deploy:Readiness) printf '[OK] Platform readiness verified\n' ;;
        doctor:Diagnostics) printf 'All checks passed.\n' ;;
        apply-*:Bootstrap)
            if [[ "$operation" != apply-all ]]; then printf '[OK] %s completed\n' "$operation_label"; fi ;;
        *) printf '[OK] %s\n' "$stage" ;;
    esac
done

for stage in "${disabled[@]}"; do
    [[ -z "$stage" || "$component" == all && "$stage_csv" != *"$stage"* ]] || printf '[SKIP] %s disabled or inapplicable\n' "$stage"
done
if [[ "$continuation" == true ]]; then
    printf '[OK] %s completed\n' "$operation_label"
fi
if [[ -r "$progress_directory/progress" ]]; then
    cat -- "$progress_directory/progress"
fi
print_statistics
