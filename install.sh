#!/usr/bin/env bash

set -Eeuo pipefail
umask 077

readonly REPOSITORY="ih0r-d/home-pi-infra"
readonly RELEASES_ROOT="/opt/home-pi-infra/releases"
readonly INSTALL_ROOT="/opt/home-pi-infra"
readonly CURRENT_LINK="/opt/home-pi-infra/current"
readonly CONFIG_ROOT="/etc/home-pi-infra"
readonly CONFIG_PATH="/etc/home-pi-infra/config.yaml"
readonly TAILSCALE_RUNTIME_ROOT="/run/home-pi-infra"
readonly TAILSCALE_KEY_PATH="/run/home-pi-infra/tailscale.auth-key"
readonly LOCK_PATH="/run/lock/home-pi-infra-install.lock"
readonly UV_VERSION="0.11.6"
readonly JUST_VERSION="1.59.0"

version=""
config_source=""
tailscale_key_source=""
lifecycle_operation="install"
reuse_installed_release=false
verbose=false
provisioning_started=false
temporary_root=""
staging_directory=""
config_stage=""
temporary_link=""
temporary_key_created=false
temporary_key_directory_created=false
active_stage_pid=""
active_reader_pid=""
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
    printf 'Home Pi Infra installation failed: %s\n' "$1" >&2
    exit 1
}

cleanup_resources() {
    if [[ "$terminal_progress_active" == true ]]; then
        printf '\r\033[K' >&2
        terminal_progress_active=false
    fi
    if [[ -n "$active_stage_pid" ]]; then
        kill -TERM "$active_stage_pid" 2>/dev/null || true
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
        printf '\r\033[K  ✓ %s completed [%d/%d]\n' "$stage" "$progress_done" "$progress_total"
    else
        local done_count=0 total_count=0 item
        for item in "${progress_plan[@]}"; do
            if [[ " ${disabled_stages[*]} " != *" $item "* ]]; then
                ((total_count += 1))
                if [[ " ${completed_stages[*]} " == *" $item "* ]]; then ((done_count += 1)); fi
            fi
        done
        printf '  ✓ %s [%d/%d]\n' "$stage" "$done_count" "$total_count"
    fi
}

on_exit() {
    local status=$?
    trap - EXIT HUP INT TERM
    cleanup_resources || status=1
    if (( status != 0 )); then
        printf 'Home Pi Infra installation failed. Temporary credentials were cleaned up where possible.\n' >&2
        if [[ -n "$operation_log" && -f "$operation_log" ]]; then
            printf 'Diagnostics: %s\n' "$operation_log" >&2
        fi
        if [[ "$provisioning_started" == true ]]; then
            printf 'Provisioning may have partially changed system state; the active release pointer was not switched. Review the failure before retrying.\n' >&2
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
exec 9>"$LOCK_PATH"
flock -n 9 || fail "another Home Pi Infra installation is running"

[[ ! -L /var/log/home-pi-infra ]] || fail "the operation log directory cannot be a symbolic link"
install -d -o root -g root -m 0711 /var/log/home-pi-infra
chmod 0711 /var/log/home-pi-infra
[[ -d /var/log/home-pi-infra && "$(stat -c '%u' /var/log/home-pi-infra)" == 0 ]] \
    || fail "the operation log directory must be a root-owned directory"
log_directory_mode=$(stat -c '%a' /var/log/home-pi-infra)
(( (8#$log_directory_mode & 0022) == 0 )) || fail "the operation log directory cannot be group/world writable"
find /var/log/home-pi-infra -maxdepth 1 -type f -name '*.log' -mtime +30 -delete 2>/dev/null || true
operation_log="/var/log/home-pi-infra/install-$(date -u +%Y%m%dT%H%M%SZ)-$$.log"
install -o root -g root -m 0600 /dev/null "$operation_log"
run_compact() {
    local label=$1
    local status=0
    shift
    current_stage=$label
    if [[ "$progress_tty" == true ]]; then
        draw_install_progress
        if [[ "$verbose" == true ]]; then printf '\n'; fi
    else
        install_progress_counts
        printf '  · %s running [%d/%d]\n' "$label" "$progress_done" "$progress_total"
    fi
    stage_output_directory=$(mktemp -d /tmp/home-pi-infra-stage.XXXXXX)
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
    "$@" >"$stage_output_fifo" 2>&1 &
    active_stage_pid=$!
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
        current_stage=""
        [[ "$progress_tty" != true ]] || { draw_install_progress >&2; printf '\n' >&2; }
        printf '  ✗ %s failed (exit %d); details: %s\n' "$label" "$status" "$operation_log" >&2
        return "$status"
    fi
}
active_version=none
if [[ -L "$CURRENT_LINK" ]]; then
    active_path=$(readlink -f -- "$CURRENT_LINK" 2>/dev/null || true)
    [[ -f "$active_path/VERSION" ]] && active_version=$(cat "$active_path/VERSION")
fi
case "$lifecycle_operation" in
    install) operation_display=Install; printf 'Home Pi Infra · Installing v%s\n' "$version" ;;
    update) operation_display=Update; printf 'Home Pi Infra · Updating v%s → v%s\n' "$active_version" "$version" ;;
    rollback) operation_display=Rollback; printf 'Home Pi Infra · Rolling back v%s → v%s\n' "$active_version" "$version" ;;
esac
progress_frames=( '|' '/' '-' )
progress_frame=0
progress_tty=false
if [[ -t 1 && -t 2 && -z "${CI:-}" && "${TERM:-dumb}" != dumb ]]; then progress_tty=true; fi
initial_stage_rows=()
for initial_stage in "${progress_plan[@]}"; do
    initial_stage_rows+=("·$(stage_token "$initial_stage") pending")
done
printf '  Stages: %s\n' "${initial_stage_rows[*]}"

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export DEBIAN_FRONTEND=noninteractive
run_compact "System requirements" apt-get update
run_compact "Base tools" apt-get install --yes --no-install-recommends ca-certificates curl python3 python3-venv util-linux

prepare_toolchain() {
    if ! command -v uv >/dev/null 2>&1 || [[ "$(uv --version | awk '{print $2}')" != "$UV_VERSION" ]]; then
        curl --fail --silent --show-error --location "https://astral.sh/uv/${UV_VERSION}/install.sh" \
            | env UV_INSTALL_DIR=/usr/local/bin UV_NO_MODIFY_PATH=1 sh
    fi
    if [[ ! -x /usr/local/bin/just ]] || [[ "$(/usr/local/bin/just --version | awk '{print $2}')" != "$JUST_VERSION" ]]; then
        curl --fail --silent --show-error --location https://just.systems/install.sh \
            | bash -s -- --tag "$JUST_VERSION" --to /usr/local/bin
    fi
    [[ "$(uv --version | awk '{print $2}')" == "$UV_VERSION" ]] || fail "could not install the required uv version"
    [[ "$(/usr/local/bin/just --version | awk '{print $2}')" == "$JUST_VERSION" ]] || fail "could not install the required Just version"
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
    just dependencies "$2"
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
    release_digest=$(cat "$release_directory/.release.sha256")
    [[ "$release_digest" =~ ^[0-9a-fA-F]{64}$ ]] || fail "installed release marker is invalid"
    disabled_stages+=("Release download" "Release extraction")
    completed_stages+=("Release integrity")
else
temporary_root=$(mktemp -d /tmp/home-pi-infra-install.XXXXXX)
archive_name="home-pi-infra-${version}.tar.gz"
release_url="https://github.com/${REPOSITORY}/releases/download/v${version}"
download_release() {
    curl --fail --silent --show-error --location --retry 3 \
        "$release_url/$archive_name" --output "$temporary_root/$archive_name"
    curl --fail --silent --show-error --location --retry 3 \
        "$release_url/SHA256SUMS" --output "$temporary_root/SHA256SUMS"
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
archive_prefix="home-pi-infra-${version}"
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
python3 "$staging_directory/scripts/release.py" --tag "v$version"

archive_digest=$(awk '{print $1}' "$temporary_root/verified.SHA256SUMS")
printf '%s\n' "$archive_digest" > "$staging_directory/.release.sha256"
if [[ -e "$release_directory" || -L "$release_directory" ]]; then
    [[ -d "$release_directory" && ! -L "$release_directory" ]] \
        || fail "the requested release path exists but is not a physical directory"
    [[ -f "$release_directory/.release.sha256" ]] \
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
    completed_stages+=("Dependencies")
fi

current_stage="Configuration"
[[ "$progress_tty" != true ]] || draw_install_progress
[[ "$progress_tty" != true || "$verbose" != true ]] || printf '\n'
config_stage=$(mktemp "$CONFIG_ROOT/.config.yaml.XXXXXX")
install -o root -g root -m 0600 -- "$config_source" "$config_stage"
(
    cd "$release_directory"
    ANSIBLE_COLLECTIONS_PATH="$release_directory/ansible/collections" \
        uv run --project "$release_directory" --locked python scripts/validate-config.py --host-config "$config_stage"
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
"$release_directory/scripts/run-stage.sh" "$operation_display v$version" "$verbose" "$release_directory/ansible" \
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
