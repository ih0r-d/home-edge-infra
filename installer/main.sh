# shellcheck shell=bash

for module in trust platform lifecycle progress dependencies artifacts; do
    module_path="$runtime_root/installer/$module.sh"
    trusted_installer_path "$module_path" file "$temporary_root" ||
        fail "unsafe release installer module: $module_path"
    source "$module_path"
done

RELEASES_ROOT="$INSTALL_ROOT/releases"
CURRENT_LINK="$INSTALL_ROOT/current"
CONFIG_ROOT="/etc/$PROJECT_SLUG"
CONFIG_PATH="$CONFIG_ROOT/config.yaml"
TAILSCALE_RUNTIME_ROOT="/run/$PROJECT_SLUG"
TAILSCALE_KEY_PATH="$TAILSCALE_RUNTIME_ROOT/tailscale.auth-key"
readonly LOG_ROOT="/var/log/$PROJECT_SLUG"
readonly LEGACY_CONFIG_ROOT="/etc/home-pi-infra"
readonly UV_VERSION="0.11.6"
readonly JUST_VERSION="1.59.0"

provisioning_started=false
runner_started=false
staging_directory=""
config_stage=""
temporary_key_created=false
temporary_key_directory_created=false
active_stage_pid=""
active_reader_pid=""
active_stage_group=false
stage_output_directory=""
operation_log=""
temporary_link=""
completed_stages=("")
disabled_stages=("")
current_stage=""

trap on_exit EXIT

[[ "$lifecycle_operation" == install || "$lifecycle_operation" == update || "$lifecycle_operation" == rollback ]] \
    || fail "invalid internal lifecycle operation"
if [[ "$lifecycle_operation" == rollback ]]; then
    [[ "$reuse_installed_release" == true ]] || fail "rollback requires a previously installed release"
    [[ -z "$artifact_directory" ]] || fail "rollback cannot use a local artifact"
else
    [[ "$reuse_installed_release" == false ]] || fail "installed release reuse is only valid for rollback"
fi

[[ -r "$config_source" && -f "$config_source" && ! -L "$config_source" ]] \
    || fail "the supplied configuration must be a readable regular file, not a symbolic link"
if [[ -n "$tailscale_key_source" ]]; then
    [[ -r "$tailscale_key_source" && -s "$tailscale_key_source" && -f "$tailscale_key_source" && ! -L "$tailscale_key_source" ]] \
        || fail "the Tailscale key must be a readable regular file, not a symbolic link"
fi
validated_platform=""
require_provisioning_platform --trusted-tools validated_platform
lock_selected_lifecycle

if [[ "$recovery_root" == "$LEGACY_INSTALL_ROOT" ]]; then
    [[ ! -L "$INSTALL_ROOT" && -d "$INSTALL_ROOT" && "$(stat -c '%u' "$INSTALL_ROOT")" == 0 ]] \
        || fail "run the first migration via sudo just update 0.1.6"
    [[ -L "$RELEASES_ROOT" && "$(readlink "$RELEASES_ROOT")" == "$LEGACY_INSTALL_ROOT/releases" \
        && -L "$CURRENT_LINK" && "$(readlink "$CURRENT_LINK")" == "$LEGACY_INSTALL_ROOT/current" \
        && -L "$CONFIG_ROOT" && "$(readlink "$CONFIG_ROOT")" == "$LEGACY_CONFIG_ROOT" ]] \
        || fail "the legacy migration paths are incomplete or conflict with existing paths"
    INSTALL_ROOT=$LEGACY_INSTALL_ROOT
    RELEASES_ROOT="$INSTALL_ROOT/releases"
    CURRENT_LINK="$INSTALL_ROOT/current"
    CONFIG_ROOT=$LEGACY_CONFIG_ROOT
    CONFIG_PATH="$CONFIG_ROOT/config.yaml"
    TAILSCALE_RUNTIME_ROOT=/run/home-pi-infra
    TAILSCALE_KEY_PATH="$TAILSCALE_RUNTIME_ROOT/tailscale.auth-key"
fi

active_version=none
active_commit=""
if [[ -e "$CURRENT_LINK" || -L "$CURRENT_LINK" ]]; then
    [[ ! -L "$RELEASES_ROOT" ]] && details=$(active_deployment "$CURRENT_LINK") ||
        fail "the current release must point to a trusted version under $RELEASES_ROOT with valid deployment metadata"
    read -r active_version active_commit <<< "$details"
    valid_release_version "$active_version" || fail "the active release version is invalid"
fi
if [[ "$lifecycle_operation" == rollback ]]; then
    [[ -z "$active_commit" ]] && hei_rollback_target_supported "$active_version" "$version" ||
        fail "rollback from v$active_version to v$version is unsupported. Keep the active release or use a verified update."
elif [[ -n "$snapshot_target" ]]; then
    if [[ -n "$active_commit" ]]; then
        [[ "$snapshot_target" == "${active_version%-snapshot.*}" ]] ||
            fail "snapshot updates must have the same target release"
    else
        [[ "$active_version" == none || "$active_version" == 0.1.7 ]] ||
            fail "local snapshots require a fresh host or the v0.1.7 stable baseline"
    fi
elif [[ -n "$active_commit" ]]; then
    [[ "$version" == "${active_version%-snapshot.*}" ]] ||
        fail "the active snapshot can only update to its final release v${active_version%-snapshot.*}"
elif [[ "$active_version" != none ]] && hei_version_precedes "$version" "$active_version"; then
    fail "install and update cannot downgrade v$active_version to v$version. Use rollback with a verified compatible target."
fi
release_directory="$RELEASES_ROOT/$version"
if [[ "$reuse_installed_release" == true ]]; then
    for metadata in VERSION .release.sha256; do
        trusted_installer_path "$release_directory/$metadata" file ||
            fail "release v$version is not installed with trusted verification metadata"
    done
    [[ "$(<"$release_directory/VERSION")" == "$version" ]] ||
        fail "installed release version does not match $version"
    [[ "$(<"$release_directory/.release.sha256")" =~ ^[0-9a-fA-F]{64}$ ]] ||
        fail "installed release marker is invalid"
    trusted_installer_path "$release_directory/scripts/hei-activation.py" file ||
        fail "the target activation helper is unavailable or unsafe"
    require_installer_tool "$release_directory/scripts/run-stage.sh"
    require_installer_tool "$release_directory/.venv/bin/ansible-playbook"
fi
progress_plan=("System requirements" "Base tools" "Toolchain" "$release_input_stage" "Release integrity" "Release extraction" "Dependencies" "Configuration" "Bootstrap" "Readiness" "Activation")
recover_pending_activation "$recovery_root"

[[ ! -L $LOG_ROOT ]] || fail "the operation log directory cannot be a symbolic link"
if [[ ! -e $LOG_ROOT ]]; then
    install -d -o root -g root -m 0700 "$LOG_ROOT"
fi
[[ -d $LOG_ROOT && "$(stat -c '%u' "$LOG_ROOT")" == 0 ]] \
    || fail "the operation log directory must be a root-owned directory"
log_directory_mode=$(stat -c '%a' "$LOG_ROOT")
(( (8#$log_directory_mode & 0022) == 0 )) || fail "the operation log directory cannot be group/world writable"
find "$LOG_ROOT" -maxdepth 1 -type f -name '*.log' -mtime +30 -delete
operation_log=$(mktemp "$LOG_ROOT/$lifecycle_operation-$(date -u +%Y%m%dT%H%M%SZ).XXXXXX")
mv -- "$operation_log" "$operation_log.log"
operation_log+=.log
printf '%s %s v%s started\n' "$(date -u +%FT%TZ)" "$lifecycle_operation" "$version" >>"$operation_log"
case "$lifecycle_operation" in
    install) operation_display=Install; printf '%s | Installing v%s\n' "$PROJECT_NAME" "$version" ;;
    update) operation_display=Update; printf '%s | Updating v%s -> v%s\n' "$PROJECT_NAME" "$active_version" "$version" ;;
    rollback) operation_display=Rollback; printf '%s | Rolling back v%s -> v%s\n' "$PROJECT_NAME" "$active_version" "$version" ;;
esac
export DEBIAN_FRONTEND=noninteractive
mark_stage_complete "System requirements"

if [[ -z "$artifact_directory" ]]; then
    prepare_system_tools
fi

ensure_root_directory() {
    local directory=$1
    local mode
    if [[ -L "$directory" ]]; then
        fail "installation directory cannot be a symbolic link: $directory"
    fi
    if [[ -e "$directory" ]]; then
        [[ -d "$directory" ]] || fail "installation path is not a directory: $directory"
        [[ "$(stat -c '%u' -- "$directory")" == 0 ]] || fail "installation directory must be root-owned: $directory"
        mode=$(stat -c '%a' -- "$directory")
        (( (8#$mode & 0022) == 0 )) || fail "installation directory cannot be group/world writable: $directory"
    else
        install -d -o root -g root -m 0755 -- "$directory"
    fi
}

ensure_root_directory /opt
ensure_root_directory "$INSTALL_ROOT"
ensure_root_directory "$RELEASES_ROOT"
ensure_root_directory /etc
ensure_root_directory "$CONFIG_ROOT"

stage_release_artifacts

if [[ "$reuse_installed_release" == false ]]; then
    run_compact "Dependencies" prepare_release_dependencies "$release_directory" "$verbose"
else
    disabled_stages+=("Dependencies")
fi

sync_options=()
if [[ "$reuse_installed_release" == true ]]; then
    sync_options=(--no-sync)
fi
current_stage="Configuration"
printf '[RUN] %s\n' "$current_stage"
config_stage=$(mktemp "$CONFIG_ROOT/.config.yaml.XXXXXX")
install -o root -g root -m 0600 -- "$config_source" "$config_stage"
(
    cd "$release_directory"
    ANSIBLE_COLLECTIONS_PATH="$release_directory/ansible/collections" \
        uv run ${sync_options[@]+"${sync_options[@]}"} --project "$release_directory" --locked python scripts/validate-config.py --host-config "$config_stage" >>"$operation_log" 9>&-
)
if [[ -e "$CONFIG_PATH" || -L "$CONFIG_PATH" ]]; then
    [[ -f "$CONFIG_PATH" && ! -L "$CONFIG_PATH" ]] || fail "the existing host configuration is not a physical regular file"
    cmp -s -- "$config_stage" "$CONFIG_PATH" \
        || fail "a different host configuration already exists; it was preserved"
    rm -f -- "$config_stage"
    config_stage=""
else
    mv -- "$config_stage" "$CONFIG_PATH"
    config_stage=""
fi
if [[ -n "$tailscale_key_source" ]]; then
    if [[ -L "$TAILSCALE_RUNTIME_ROOT" ]]; then
        fail "Tailscale runtime directory cannot be a symbolic link"
    elif [[ -e "$TAILSCALE_RUNTIME_ROOT" ]]; then
        [[ -d "$TAILSCALE_RUNTIME_ROOT" ]] || fail "Tailscale runtime path is not a directory"
        [[ "$(stat -c '%u' -- "$TAILSCALE_RUNTIME_ROOT")" == 0 ]] \
            || fail "Tailscale runtime directory must be root-owned"
        [[ "$(stat -c '%a' -- "$TAILSCALE_RUNTIME_ROOT")" == 700 ]] \
            || fail "Tailscale runtime directory must have mode 0700"
    else
        temporary_key_directory_created=true
        install -d -o root -g root -m 0700 -- "$TAILSCALE_RUNTIME_ROOT"
    fi
    [[ ! -e "$TAILSCALE_KEY_PATH" && ! -L "$TAILSCALE_KEY_PATH" ]] \
        || fail "a Tailscale authentication key already exists at the runtime path"
    temporary_key_created=true
    install -o root -g root -m 0600 -- "$tailscale_key_source" "$TAILSCALE_KEY_PATH"
fi
mark_stage_complete "Configuration"

provisioning_started=true
current_stage="Infrastructure provisioning"
stage_plan=$(IFS=,; printf '%s' "${progress_plan[*]}")
completed_stage_csv=$(IFS=,; printf '%s' "${completed_stages[*]}")
disabled_stage_csv=$(IFS=,; printf '%s' "${disabled_stages[*]}")
completed_stage_csv=${completed_stage_csv#,}
disabled_stage_csv=${disabled_stage_csv#,}
export ANSIBLE_COLLECTIONS_PATH="$release_directory/ansible/collections"
stage_runner="$release_directory/scripts/run-stage.sh"
runner_options=()
activation_command=(true)
if [[ ! -f "$release_directory/scripts/hei-activation.py" ]]; then
    temporary_link="$INSTALL_ROOT/.current-${version}-$$"
    activation_command=(bash -c "ln -s -- \"\$1\" \"\$2\" && mv -Tf -- \"\$2\" \"\$3\"" _
        "$release_directory" "$temporary_link" "$CURRENT_LINK")
fi
if [[ -f "${stage_runner%/*}/stage-progress.py" ]]; then
    runner_options=(--elapsed "$SECONDS")
fi
runner_started=true
"$stage_runner" "$operation_display v$version" "$verbose" "$release_directory/ansible" \
    --plan "$stage_plan" --completed "$completed_stage_csv" \
    --disabled "$disabled_stage_csv" --log-file "$operation_log" --continuation ${runner_options[@]+"${runner_options[@]}"} \
    --run Bootstrap -- uv run ${sync_options[@]+"${sync_options[@]}"} --project "$release_directory" --locked ansible-playbook playbooks/bootstrap.yaml \
    --run Readiness -- uv run ${sync_options[@]+"${sync_options[@]}"} --project "$release_directory" --locked ansible-playbook playbooks/deploy.yaml \
    --run Activation -- "${activation_command[@]}" &
active_stage_pid=$!
stage_status=0
wait "$active_stage_pid" || stage_status=$?
active_stage_pid=""
((stage_status == 0)) || exit "$stage_status"
cleanup_resources
trap - EXIT HUP INT TERM
