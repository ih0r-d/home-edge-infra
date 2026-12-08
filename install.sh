#!/usr/bin/env bash

set -Eeuo pipefail
umask 077

# A piped invocation has no release directory yet. Release validation
# compares these bootstrap constants with scripts/project.sh.
readonly PROJECT_NAME="Home Edge Infra"
readonly PROJECT_SLUG="home-edge-infra"
readonly PROJECT_OWNER="ih0r-d"
readonly REPOSITORY="$PROJECT_OWNER/$PROJECT_SLUG"
INSTALL_ROOT="/opt/$PROJECT_SLUG"
RELEASES_ROOT="$INSTALL_ROOT/releases"
CURRENT_LINK="$INSTALL_ROOT/current"
CONFIG_ROOT="/etc/$PROJECT_SLUG"
CONFIG_PATH="$CONFIG_ROOT/config.yaml"
TAILSCALE_RUNTIME_ROOT="/run/$PROJECT_SLUG"
TAILSCALE_KEY_PATH="$TAILSCALE_RUNTIME_ROOT/tailscale.auth-key"
LOCK_PATH="/run/lock/$PROJECT_SLUG-install.lock"
readonly LOG_ROOT="/var/log/$PROJECT_SLUG"
readonly LEGACY_INSTALL_ROOT="/opt/home-pi-infra"
readonly LEGACY_CONFIG_ROOT="/etc/home-pi-infra"
readonly LEGACY_LOCK_PATH="/run/lock/home-pi-infra-install.lock"
readonly UV_VERSION="0.11.6"
readonly JUST_VERSION="1.59.0"

version=""
config_source=""
tailscale_key_source=""
lifecycle_operation="install"
reuse_installed_release=false
verbose=false
provisioning_started=false
runner_started=false
temporary_root=""
staging_directory=""
config_stage=""
lock_stage=""
temporary_link=""
temporary_key_created=false
temporary_key_directory_created=false
active_stage_pid=""
active_reader_pid=""
active_stage_group=false
stage_output_directory=""
terminal_progress_active=false
operation_log=""
progress_plan=("System requirements" "Base tools" "Toolchain" "Release download" "Release integrity" "Release extraction" "Dependencies" "Configuration" "Bootstrap" "Readiness" "Activation")
completed_stages=("")
disabled_stages=("")
current_stage=""

usage() {
    cat <<'EOF'
Usage: install.sh --version VERSION --config PATH [--tailscale-auth-key-file PATH] [--verbose]
EOF
}

fail() {
    printf '%s installation failed: %s\n' "$PROJECT_NAME" "$1" >&2
    exit 1
}

cleanup_resources() {
    if [[ "$terminal_progress_active" == true ]]; then
        printf '\r\033[K' >&2
        terminal_progress_active=false
    fi
    if [[ -n "$active_stage_pid" ]]; then
        if [[ "$active_stage_group" == true ]]; then
            kill -TERM -- "-$active_stage_pid" 2>/dev/null || kill -TERM "$active_stage_pid" 2>/dev/null || true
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
        temporary_link=""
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

stage_token() {
    case "$1" in
        "System requirements") printf 'System' ;;
        "Base tools") printf 'Tools' ;;
        "Toolchain") printf 'Toolchain' ;;
        "Release download") printf 'Download' ;;
        "Release integrity") printf 'Verify' ;;
        "Release extraction") printf 'Extract' ;;
        "Dependencies") printf 'Deps' ;;
        "Configuration") printf 'Config' ;;
        "Bootstrap") printf 'Bootstrap' ;;
        "Readiness") printf 'Readiness' ;;
        "Activation") printf 'Activate' ;;
        *) printf '%s' "$1" ;;
    esac
}

draw_install_progress() {
    local done_count=0 total_count=0 stage
    for stage in "${progress_plan[@]}"; do
        if [[ " ${disabled_stages[*]} " != *" $stage "* ]]; then
            ((total_count += 1))
            if [[ " ${completed_stages[*]} " == *" $stage "* ]]; then ((done_count += 1)); fi
        fi
    done
    [[ "$progress_tty" != true || -z "$current_stage" ]] && return 0
    printf '\r\033[K[%d/%d] %s running %s' "$done_count" "$total_count" \
        "$(stage_token "$current_stage")" "${progress_frames[progress_frame]}"
}

install_progress_counts() {
    progress_done=0
    progress_total=0
    local stage
    for stage in "${progress_plan[@]}"; do
        if [[ " ${disabled_stages[*]} " != *" $stage "* ]]; then
            ((progress_total += 1))
            if [[ " ${completed_stages[*]} " == *" $stage "* ]]; then ((progress_done += 1)); fi
        fi
    done
}

mark_stage_complete() {
    local stage=$1
    completed_stages+=("$stage")
    current_stage=""
    if [[ "$progress_tty" == true ]]; then
        install_progress_counts
        printf '\r\033[K  [OK] %s completed [%d/%d]\n' "$stage" "$progress_done" "$progress_total"
    else
        local done_count=0 total_count=0 item
        for item in "${progress_plan[@]}"; do
            if [[ " ${disabled_stages[*]} " != *" $item "* ]]; then
                ((total_count += 1))
                if [[ " ${completed_stages[*]} " == *" $item "* ]]; then ((done_count += 1)); fi
            fi
        done
        printf '  [OK] %s [%d/%d]\n' "$stage" "$done_count" "$total_count"
    fi
}

on_exit() {
    local status=$?
    trap - EXIT HUP INT TERM
    cleanup_resources || { (( status != 0 )) || status=1; }
    if (( status != 0 )); then
        local running_version
        running_version=$(cat "$CURRENT_LINK/VERSION" 2>/dev/null || printf 'none')
        if [[ "$runner_started" == true ]]; then
            printf '[FAIL] %s failed.\n' "$lifecycle_operation" >&2
        else
            printf '[FAIL] %s failed during %s (exit %d).\n' "$lifecycle_operation" "${current_stage:-system requirements}" "$status" >&2
        fi
        printf 'Active version: %s\n' "$running_version" >&2
        if [[ "$runner_started" != true && -n "$operation_log" && -f "$operation_log" ]]; then
            printf 'Diagnostics: %s\n' "$operation_log" >&2
        fi
        if [[ "$provisioning_started" == true ]]; then
            printf 'Provisioning may have partially changed system state. Review the failure before retrying.\n' >&2
        fi
    fi
    exit "$status"
}
trap on_exit EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

while (($#)); do
    case "$1" in
        --version)
            (($# >= 2)) || { usage >&2; exit 2; }
            version=$2
            shift 2
            ;;
        --config)
            (($# >= 2)) || { usage >&2; exit 2; }
            config_source=$2
            shift 2
            ;;
        --tailscale-auth-key-file)
            (($# >= 2)) || { usage >&2; exit 2; }
            tailscale_key_source=$2
            shift 2
            ;;
        --lifecycle-operation)
            (($# >= 2)) || { usage >&2; exit 2; }
            lifecycle_operation=$2
            shift 2
            ;;
        --reuse-installed-release)
            reuse_installed_release=true
            shift
            ;;
        --verbose)
            verbose=true
            shift
            ;;
        --help|-h)
            usage
            exit 0
            ;;
        *)
            usage >&2
            fail "unknown argument: $1"
            ;;
    esac
done

[[ "$lifecycle_operation" == install || "$lifecycle_operation" == update || "$lifecycle_operation" == rollback ]] \
    || fail "invalid internal lifecycle operation"
[[ "$reuse_installed_release" == false || "$lifecycle_operation" == rollback ]] \
    || fail "installed release reuse is only valid for rollback"

[[ -n "$version" ]] || { usage >&2; fail "--version is required"; }
[[ -n "$config_source" ]] || { usage >&2; fail "--config is required"; }
semver_pattern='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?(\+[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$'
[[ "$version" =~ $semver_pattern ]] || fail "invalid release version"
version_core=${version%%[-+]*}
version_suffix=${version#"$version_core"}
if [[ "$version_suffix" == -* ]]; then
    prerelease=${version_suffix#-}
    prerelease=${prerelease%%+*}
    IFS=. read -r -a prerelease_identifiers <<< "$prerelease"
    for prerelease_identifier in "${prerelease_identifiers[@]}"; do
        if [[ "$prerelease_identifier" =~ ^[0-9]+$ && ${#prerelease_identifier} -gt 1 && "$prerelease_identifier" == 0* ]]; then
            fail "numeric SemVer prerelease identifiers cannot have leading zeroes"
        fi
    done
fi

[[ "$EUID" -eq 0 ]] || fail "run the installer through sudo as root"
[[ -r "$config_source" && -f "$config_source" && ! -L "$config_source" ]] \
    || fail "the supplied configuration must be a readable regular file, not a symbolic link"
if [[ -n "$tailscale_key_source" ]]; then
    [[ -r "$tailscale_key_source" && -s "$tailscale_key_source" && -f "$tailscale_key_source" && ! -L "$tailscale_key_source" ]] \
        || fail "the Tailscale key must be a readable regular file, not a symbolic link"
fi

[[ -r /etc/os-release ]] || fail "cannot identify the operating system"
# shellcheck disable=SC1091
. /etc/os-release
[[ "${ID:-}" == ubuntu && "${VERSION_ID:-}" == 24.04 ]] \
    || fail "Ubuntu Server 24.04 is required"
[[ "$(dpkg --print-architecture)" == arm64 && "$(uname -m)" == aarch64 ]] \
    || fail "ARM64/aarch64 is required"

command -v flock >/dev/null 2>&1 || fail "flock is required to protect installation"
legacy_layout=false
if [[ -e "$LEGACY_INSTALL_ROOT/current" || -L "$LEGACY_INSTALL_ROOT/current" ]]; then
    legacy_layout=true
    LOCK_PATH=$LEGACY_LOCK_PATH
fi
lock_parent=${LOCK_PATH%/*}
[[ -d "$lock_parent" && ! -L "$lock_parent" && "$(stat -c '%u' -- "$lock_parent")" == 0 ]] \
    || fail "the lifecycle lock directory must be a root-owned physical directory"
lock_parent_mode=$(stat -c '%a' -- "$lock_parent")
(( (8#$lock_parent_mode & 0022) == 0 || (8#$lock_parent_mode & 01000) != 0 )) \
    || fail "a writable lifecycle lock directory must have the sticky bit set"
if [[ ! -e "$LOCK_PATH" && ! -L "$LOCK_PATH" ]]; then
    lock_stage=$(mktemp "$lock_parent/.$PROJECT_SLUG-lock.XXXXXX")
    # Link the private file exclusively. A concurrent invocation may win.
    if ! ln -T -- "$lock_stage" "$LOCK_PATH"; then
        [[ -e "$LOCK_PATH" || -L "$LOCK_PATH" ]] || fail "cannot create the lifecycle lock"
    fi
    rm -f -- "$lock_stage"
    lock_stage=""
fi
[[ -f "$LOCK_PATH" && ! -L "$LOCK_PATH" && "$(stat -c '%u' -- "$LOCK_PATH")" == 0 ]] \
    || fail "the lifecycle lock must be a root-owned regular file"
lock_mode=$(stat -c '%a' -- "$LOCK_PATH")
(( (8#$lock_mode & 0022) == 0 )) || fail "the lifecycle lock cannot be group/world writable"
exec 9<"$LOCK_PATH"
flock -n 9 || fail "another $PROJECT_NAME lifecycle operation is running"
if [[ "$legacy_layout" == true ]]; then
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
run_compact() {
    local label=$1
    local status=0
    shift
    current_stage=$label
    if [[ "$progress_tty" == true ]]; then
        draw_install_progress
        if [[ "$verbose" == true ]]; then printf '\n'; fi
    fi
    stage_output_directory=$(mktemp -d "/tmp/$PROJECT_SLUG-stage.XXXXXX")
    local stage_output_fifo="$stage_output_directory/output"
    mkfifo -m 0600 "$stage_output_fifo"
    if [[ "$verbose" == true ]]; then
        tee -a "$operation_log" <"$stage_output_fifo" &
    else
        while IFS= read -r stage_output_line; do
            printf '%s\n' "$stage_output_line" >>"$operation_log"
            case "$stage_output_line" in
                *WARNING*|*Warning*|*warning*|*'W: '*|*ERROR*|*Error*|*error*|*'E: '*|*FAILED*|*fatal:*)
                    [[ "$progress_tty" != true ]] || printf '\r\033[K' >&2
                    printf '%s\n' "$stage_output_line" >&2
                    ;;
            esac
        done <"$stage_output_fifo" &
    fi
    active_reader_pid=$!
    # A job group includes shell functions and all subprocesses of early stages.
    set -m
    "$@" >"$stage_output_fifo" 2>&1 &
    active_stage_pid=$!
    active_stage_group=true
    set +m
    if [[ "$verbose" != true && "$progress_tty" == true ]]; then
        local frames=( '|' '/' '-' )
        local frame=0
        terminal_progress_active=true
        while kill -0 "$active_stage_pid" 2>/dev/null; do
            frame=$(((frame + 1) % ${#frames[@]}))
            progress_frame=$frame
            draw_install_progress >&2
            sleep 0.12
        done
    fi
    wait "$active_stage_pid" || status=$?
    active_stage_pid=""
    active_stage_group=false
    wait "$active_reader_pid" || true
    active_reader_pid=""
    rm -f -- "$stage_output_fifo"
    rmdir -- "$stage_output_directory"
    stage_output_directory=""
    if [[ "$terminal_progress_active" == true ]]; then
        printf '\r\033[K' >&2
        terminal_progress_active=false
    fi
    if ((status == 0)); then
        mark_stage_complete "$label"
    else
        [[ "$progress_tty" != true ]] || { draw_install_progress >&2; printf '\n' >&2; }
        return "$status"
    fi
}
active_version=none
if [[ -L "$CURRENT_LINK" ]]; then
    active_path=$(readlink -f -- "$CURRENT_LINK" 2>/dev/null || true)
    [[ -f "$active_path/VERSION" ]] && active_version=$(cat "$active_path/VERSION")
fi
case "$lifecycle_operation" in
    install) operation_display=Install; printf '%s | Installing v%s\n' "$PROJECT_NAME" "$version" ;;
    update) operation_display=Update; printf '%s | Updating v%s -> v%s\n' "$PROJECT_NAME" "$active_version" "$version" ;;
    rollback) operation_display=Rollback; printf '%s | Rolling back v%s -> v%s\n' "$PROJECT_NAME" "$active_version" "$version" ;;
esac
progress_frames=( '|' '/' '-' )
progress_frame=0
progress_tty=false
if [[ -t 1 && -t 2 && -z "${CI:-}" && "${TERM:-dumb}" != dumb ]]; then progress_tty=true; fi
initial_stage_rows=()
for initial_stage in "${progress_plan[@]}"; do
    initial_stage_rows+=("[PENDING] $(stage_token "$initial_stage")")
done
printf '  Stages: %s\n' "${initial_stage_rows[*]}"

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export DEBIAN_FRONTEND=noninteractive
mark_stage_complete "System requirements"
prepare_base_tools() {
    local package
    for package in ca-certificates curl python3 python3-venv util-linux; do
        if [[ "$(dpkg-query -W -f='${Status}' "$package" 2>/dev/null)" != 'install ok installed' ]]; then
            apt-get update
            apt-get install --yes --no-install-recommends ca-certificates curl python3 python3-venv util-linux
            return
        fi
    done
}
run_compact "Base tools" prepare_base_tools

prepare_toolchain() {
    if ! command -v uv >/dev/null 2>&1 || [[ "$(uv --version | awk '{print $2}')" != "$UV_VERSION" ]]; then
        curl --fail --silent --show-error --location "https://astral.sh/uv/${UV_VERSION}/install.sh" \
            | env UV_INSTALL_DIR=/usr/local/bin UV_NO_MODIFY_PATH=1 sh
    fi
    if [[ ! -e /usr/local/bin/just && ! -L /usr/local/bin/just ]]; then
        curl --fail --silent --show-error --location https://just.systems/install.sh \
            | bash -s -- --tag "$JUST_VERSION" --to /usr/local/bin
    fi
    [[ "$(uv --version | awk '{print $2}')" == "$UV_VERSION" ]] || fail "could not install the required uv version"
    [[ -f /usr/local/bin/just && ! -L /usr/local/bin/just \
        && "$(stat -c '%u' /usr/local/bin/just)" == 0 ]] || fail "the installed Just command is not a root-owned regular file"
    [[ "$(/usr/local/bin/just --version | awk '{print $2}')" == "$JUST_VERSION" ]] \
        || fail "the existing Just command has a different version and was preserved"
}
run_compact "Toolchain" prepare_toolchain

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

prepare_release_dependencies() {
    cd "$1"
    # Use the target release's recipe without starting a second operation log.
    ANSIBLE_COLLECTIONS_PATH="$1/ansible/collections" HOME_EDGE_INFRA_PARENT_LOG="$operation_log" \
        /usr/local/bin/just dependencies "$2"
}

activate_release() {
    ln -s -- "$1" "$2"
    mv -Tf -- "$2" "$3"
}

ensure_root_directory /opt
ensure_root_directory "$INSTALL_ROOT"
ensure_root_directory "$RELEASES_ROOT"
ensure_root_directory /etc
ensure_root_directory "$CONFIG_ROOT"

if [[ -e "$CURRENT_LINK" || -L "$CURRENT_LINK" ]]; then
    [[ -L "$CURRENT_LINK" ]] || fail "the current release path exists and is not a symbolic link"
    current_target=$(readlink -f -- "$CURRENT_LINK") || fail "the current release link is invalid"
    [[ "$current_target" == "$RELEASES_ROOT/"* && -d "$current_target" ]] \
        || fail "the current release link must point to an existing version under $RELEASES_ROOT"
fi

release_directory="$RELEASES_ROOT/$version"
if [[ "$reuse_installed_release" == true ]]; then
    [[ -d "$release_directory" && ! -L "$release_directory" ]] \
        || fail "release $version is not installed as a physical release directory"
    [[ -f "$release_directory/.release.sha256" && ! -L "$release_directory/.release.sha256" \
        && -f "$release_directory/VERSION" && ! -L "$release_directory/VERSION" ]] \
        || fail "release $version does not have a verified installer marker"
    [[ "$(cat "$release_directory/VERSION")" == "$version" ]] \
        || fail "installed release version does not match $version"
    ensure_root_directory "$release_directory"
    release_digest=$(cat "$release_directory/.release.sha256")
    [[ "$release_digest" =~ ^[0-9a-fA-F]{64}$ ]] || fail "installed release marker is invalid"
    disabled_stages+=("Release download" "Release extraction")
    completed_stages+=("Release integrity")
else
temporary_root=$(mktemp -d "/tmp/$PROJECT_SLUG-install.XXXXXX")
archive_name="$PROJECT_SLUG-${version}.tar.gz"
manifest_name=SHA256SUMS
[[ "$version" != 0.1.6 ]] || manifest_name=SHA256SUMS.edge
release_url="https://github.com/${REPOSITORY}/releases/download/v${version}"
download_release() {
    curl --fail --silent --show-error --location --retry 3 \
        "$release_url/$archive_name" --output "$temporary_root/$archive_name"
    curl --fail --silent --show-error --location --retry 3 \
        "$release_url/$manifest_name" --output "$temporary_root/SHA256SUMS"
}
run_compact "Release download" download_release

verify_release_integrity() {
    (cd "$temporary_root" && sha256sum --check --strict verified.SHA256SUMS)
}

[[ "$(awk 'END { print NR }' "$temporary_root/SHA256SUMS")" == 1 ]] \
    || fail "release checksum manifest must contain exactly one entry"
read -r archive_digest listed_archive extra_checksum_field < "$temporary_root/SHA256SUMS"
[[ "$archive_digest" =~ ^[0-9a-fA-F]{64}$ && "$listed_archive" == "$archive_name" && -z "${extra_checksum_field:-}" ]] \
    || fail "release checksum manifest does not match the requested archive"
printf '%s  %s\n' "$archive_digest" "$archive_name" > "$temporary_root/verified.SHA256SUMS"
run_compact "Release integrity" verify_release_integrity

staging_directory=$(mktemp -d "$RELEASES_ROOT/.staging-${version}.XXXXXX")
archive_prefix="$PROJECT_SLUG-${version}"
# v0.1.6 uses the same verified bytes for both published asset names.
[[ "$version" != 0.1.6 ]] || archive_prefix="home-pi-infra-${version}"
LC_ALL=C tar --quoting-style=escape -tzf "$temporary_root/$archive_name" > "$temporary_root/archive-paths"
LC_ALL=C tar --quoting-style=escape -tvzf "$temporary_root/$archive_name" > "$temporary_root/archive-details"
while IFS= read -r archive_path; do
    [[ "$archive_path" != /* && "$archive_path" != *\\* && "$archive_path" != *//* ]] \
        || fail "release archive contains an unsafe path"
    normalized_path=${archive_path%/}
    [[ "$normalized_path" == "$archive_prefix" || "$normalized_path" == "$archive_prefix/"* ]] \
        || fail "release archive contains a path outside its version directory"
    case "/$normalized_path/" in
        */../*|*/./*) fail "release archive contains an unsafe path component" ;;
    esac
done < "$temporary_root/archive-paths"
[[ "$(grep -Fxc "$archive_prefix/" "$temporary_root/archive-paths")" == 1 ]] \
    || fail "release archive must contain exactly one version root directory"
LC_ALL=C sort "$temporary_root/archive-paths" | uniq -d > "$temporary_root/archive-duplicates"
[[ ! -s "$temporary_root/archive-duplicates" ]] || fail "release archive contains duplicate paths"
while IFS= read -r archive_detail; do
    archive_type=${archive_detail:0:1}
    [[ "$archive_type" == d || "$archive_type" == - ]] \
        || fail "release archive contains a symbolic link or special file"
done < "$temporary_root/archive-details"
LC_ALL=C awk '$1 ~ /^[-d]/ { total += $3 } END { exit total > 1073741824 }' \
    "$temporary_root/archive-details" \
    || fail "release archive expands beyond the 1 GiB safety limit"
extract_release_archive() {
    (umask 022; tar --no-same-owner --no-same-permissions --strip-components=1 \
        -xzf "$temporary_root/$archive_name" -C "$staging_directory")
}
run_compact "Release extraction" extract_release_archive
chmod 0755 -- "$staging_directory"

[[ -f "$staging_directory/VERSION" && "$(cat "$staging_directory/VERSION")" == "$version" ]] \
    || fail "release archive VERSION does not match the requested version"
python3 "$staging_directory/scripts/release.py" --tag "v$version" >>"$operation_log"

archive_digest=$(awk '{print $1}' "$temporary_root/verified.SHA256SUMS")
printf '%s\n' "$archive_digest" > "$staging_directory/.release.sha256"
if [[ -e "$release_directory" || -L "$release_directory" ]]; then
    [[ -d "$release_directory" && ! -L "$release_directory" ]] \
        || fail "the requested release path exists but is not a physical directory"
    ensure_root_directory "$release_directory"
    [[ -f "$release_directory/.release.sha256" && ! -L "$release_directory/.release.sha256" ]] \
        || fail "the requested release already exists without a verified installer marker"
    [[ "$(cat "$release_directory/.release.sha256")" == "$archive_digest" ]] \
        || fail "the requested release directory contains different content; it was preserved"
    rm -rf -- "$staging_directory"
    staging_directory=""
else
    mv -- "$staging_directory" "$release_directory"
    staging_directory=""
fi
fi

if [[ "$reuse_installed_release" == false ]]; then
    run_compact "Dependencies" prepare_release_dependencies "$release_directory" "$verbose"
else
    disabled_stages+=("Dependencies")
fi

current_stage="Configuration"
[[ "$progress_tty" != true ]] || draw_install_progress
[[ "$progress_tty" != true || "$verbose" != true ]] || printf '\n'
config_stage=$(mktemp "$CONFIG_ROOT/.config.yaml.XXXXXX")
install -o root -g root -m 0600 -- "$config_source" "$config_stage"
(
    cd "$release_directory"
    ANSIBLE_COLLECTIONS_PATH="$release_directory/ansible/collections" \
        uv run --project "$release_directory" --locked python scripts/validate-config.py --host-config "$config_stage" >>"$operation_log"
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

temporary_link="$INSTALL_ROOT/.current-${version}-$$"
provisioning_started=true
current_stage="Infrastructure provisioning"
disabled_components=$(uv run --project "$release_directory" --locked python \
    "$release_directory/scripts/validate-config.py" --disabled-optional "$CONFIG_PATH")
stage_plan=$(IFS=,; printf '%s' "${progress_plan[*]}")
completed_stage_csv=$(IFS=,; printf '%s' "${completed_stages[*]}")
disabled_stage_csv=$(IFS=,; printf '%s' "${disabled_stages[*]}")
completed_stage_csv=${completed_stage_csv#,}
disabled_stage_csv=${disabled_stage_csv#,}
[[ -z "$disabled_components" ]] || disabled_stage_csv="${disabled_stage_csv:+$disabled_stage_csv,}$disabled_components"
[[ -z "$disabled_components" ]] || stage_plan+=",$disabled_components"
export ANSIBLE_COLLECTIONS_PATH="$release_directory/ansible/collections"
stage_runner="$release_directory/scripts/run-stage.sh"
if [[ "$reuse_installed_release" == true && -f "${BASH_SOURCE[0]:-}" ]]; then
    source_runner="$(dirname -- "${BASH_SOURCE[0]}")/scripts/run-stage.sh"
    [[ ! -x "$source_runner" ]] || stage_runner=$source_runner
fi
runner_started=true
"$stage_runner" "$operation_display v$version" "$verbose" "$release_directory/ansible" \
    --plan "$stage_plan" --completed "$completed_stage_csv" \
    --disabled "$disabled_stage_csv" --log-file "$operation_log" --continuation \
    --run Bootstrap -- uv run --project "$release_directory" --locked ansible-playbook playbooks/bootstrap.yaml \
    --run Readiness -- uv run --project "$release_directory" --locked ansible-playbook playbooks/deploy.yaml \
    --run Activation -- bash -c "ln -s -- \"\$1\" \"\$2\" && mv -Tf -- \"\$2\" \"\$3\"" _ \
        "$release_directory" "$temporary_link" "$CURRENT_LINK" &
active_stage_pid=$!
stage_status=0
wait "$active_stage_pid" || stage_status=$?
active_stage_pid=""
((stage_status == 0)) || exit "$stage_status"
temporary_link=""
cleanup_resources
trap - EXIT HUP INT TERM
