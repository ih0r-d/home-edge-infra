# shellcheck shell=bash

cleanup_resources() {
    if [[ -n "$active_stage_pid" ]]; then
        if [[ "$active_stage_group" == true ]]; then
            kill -TERM -- "-$active_stage_pid" 2>/dev/null || kill -TERM "$active_stage_pid" 2>/dev/null || true
            local attempt
            for ((attempt = 0; attempt < 10; attempt++)); do
                kill -0 -- "-$active_stage_pid" 2>/dev/null || break
                sleep 0.1
            done
            if ((attempt == 10)); then
                kill -KILL -- "-$active_stage_pid" 2>/dev/null || true
            fi
        else
            kill -TERM "$active_stage_pid" 2>/dev/null || true
        fi
        wait "$active_stage_pid" 2>/dev/null || true
        active_stage_pid=""
    fi
    if [[ -n "$active_reader_pid" ]]; then
        kill -TERM "$active_reader_pid" 2>/dev/null || true
        wait "$active_reader_pid" 2>/dev/null || true
        active_reader_pid=""
    fi
    if [[ -n "$stage_output_directory" && -d "$stage_output_directory" ]]; then
        rm -rf -- "$stage_output_directory"
        stage_output_directory=""
    fi
    if [[ "$temporary_key_created" == true ]]; then
        rm -f -- "$TAILSCALE_KEY_PATH"
        temporary_key_created=false
    fi
    if [[ "$temporary_key_directory_created" == true ]]; then
        rmdir -- "$TAILSCALE_RUNTIME_ROOT"
        temporary_key_directory_created=false
    fi
    if [[ -n "$lock_stage" ]]; then
        rm -f -- "$lock_stage"
        lock_stage=""
    fi
    if [[ -n "$config_stage" && -e "$config_stage" ]]; then
        rm -f -- "$config_stage"
        config_stage=""
    fi
    if [[ -n "$temporary_link" && -L "$temporary_link" ]]; then
        rm -f -- "$temporary_link"
    fi
    if [[ -n "$staging_directory" && -d "$staging_directory" ]]; then
        rm -rf -- "$staging_directory"
        staging_directory=""
    fi
    if [[ -n "$temporary_root" && -d "$temporary_root" ]]; then
        rm -rf -- "$temporary_root"
        temporary_root=""
    fi
}

mark_stage_complete() {
    completed_stages+=("$1")
    current_stage=""
    printf '[OK] %s\n' "$1"
}

on_exit() {
    local status=$?
    trap - EXIT
    trap '' HUP INT TERM
    cleanup_resources || { (( status != 0 )) || status=1; }
    if (( status != 0 )); then
        local running_deployment=none
        if [[ -e "$CURRENT_LINK" || -L "$CURRENT_LINK" ]]; then
            running_deployment=$(active_deployment "$CURRENT_LINK" 2>/dev/null || printf 'invalid')
        fi
        if [[ "$runner_started" != true ]]; then
            printf '[FAIL] %s failed during %s (exit %d).\n' "$lifecycle_operation" "${current_stage:-system requirements}" "$status" >&2
        fi
        printf 'Active version: %s\n' "${running_deployment%% *}" >&2
        if [[ "$runner_started" != true && -n "$operation_log" && -f "$operation_log" ]]; then
            printf 'Diagnostics: %s\n' "$operation_log" >&2
        fi
        if [[ "$provisioning_started" == true ]]; then
            printf 'Provisioning may have partially changed system state. Review the failure before retrying.\n' >&2
        fi
    fi
    exit "$status"
}

run_compact() {
    local label=$1
    local status=0
    shift
    current_stage=$label
    printf '[RUN] %s\n' "$label"
    stage_output_directory=$(mktemp -d "/tmp/$PROJECT_SLUG-stage.XXXXXX")
    local stage_output_fifo="$stage_output_directory/output"
    mkfifo -m 0600 "$stage_output_fifo"
    if [[ "$verbose" == true ]]; then
        tee -a "$operation_log" <"$stage_output_fifo" 9>&- &
    else
        while IFS= read -r stage_output_line; do
            printf '%s\n' "$stage_output_line" >>"$operation_log"
            case "$stage_output_line" in
                '[WARN]'*|*WARNING*|*Warning*|*warning*|*'W: '*|*ERROR*|*Error*|*error*|*'E: '*|*FAILED*|*fatal:*|*'installation failed:'*)
                    printf '%s\n' "$stage_output_line" >&2
                    ;;
            esac
        done <"$stage_output_fifo" 9>&- &
    fi
    active_reader_pid=$!
    # A job group includes shell functions and all subprocesses of early stages.
    set -m
    "$@" >"$stage_output_fifo" 2>&1 9>&- &
    active_stage_pid=$!
    active_stage_group=true
    set +m
    wait "$active_stage_pid" || status=$?
    wait "$active_reader_pid" || true
    active_stage_pid=""
    active_stage_group=false
    active_reader_pid=""
    rm -f -- "$stage_output_fifo"
    rmdir -- "$stage_output_directory"
    stage_output_directory=""
    if ((status == 0)); then
        mark_stage_complete "$label"
    else
        return "$status"
    fi
}
