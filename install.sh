#!/bin/bash -p

# Can be sourced by the platform preflight and stage runner without starting installation.
platform_error() {
    printf '[ERROR] %s\n' "$1" >&2
}

detect_platform() {
    local LC_ALL=C
    local release_file="/etc/os-release" pi_issue="/etc/rpi-issue"
    local line key value seen=" " os_id="" os_version="" os_codename=""
    local pi_stage="" pi_record pi_header kernel_arch package_arch expected_codename tool
    local uname_tool=/usr/bin/uname
    local pi_pattern='^Raspberry Pi reference [0-9]{4}-[0-9]{2}-[0-9]{2}$'
    local stage_pattern='^Generated using pi-gen, https://github\.com/RPi-Distro/pi-gen, [[:xdigit:]]{40}, (stage[0-9]+)$'

    [[ -f "$release_file" && -r "$release_file" ]] ||
        { platform_error "Cannot read /etc/os-release."; return 1; }
    while IFS= read -r line || [[ -n "$line" ]]; do
        key=${line%%=*}
        case "$key" in ID|VERSION_ID|VERSION_CODENAME) ;; *) continue ;; esac
        if [[ "$seen" == *" $key "* || "$line" != *=* ]]; then
            platform_error "Ambiguous /etc/os-release identity ($key)."
            return 1
        fi
        seen+="$key "
        value=${line#*=}
        case "$value" in
            \"*\") value=${value:1:${#value}-2} ;;
            \'*\') value=${value:1:${#value}-2} ;;
        esac
        [[ "$value" =~ ^[a-z0-9][a-z0-9._-]*$ ]] ||
            { platform_error "Invalid /etc/os-release identity ($key)."; return 1; }
        case "$key" in
            ID) os_id=$value ;;
            VERSION_ID) os_version=$value ;;
            VERSION_CODENAME) os_codename=$value ;;
        esac
    done < "$release_file"
    [[ -n "$os_id" && -n "$os_version" ]] ||
        { platform_error "Missing ID or VERSION_ID in /etc/os-release."; return 1; }

    # Official 64-bit Raspberry Pi OS images expose Debian's os-release.
    # Use pi-gen build metadata to distinguish Lite from the desktop images.
    if [[ -e "$pi_issue" || -L "$pi_issue" ]]; then
        if [[ "$os_id" != debian || ! -f "$pi_issue" || ! -r "$pi_issue" ]]; then
            platform_error "Cannot reconcile Raspberry Pi OS metadata with /etc/os-release."
            return 1
        fi
        pi_record=$(< "$pi_issue") || return 1
        pi_header=${pi_record%%$'\n'*}
        if [[ "$pi_header" =~ $pi_pattern && "${pi_record#*$'\n'}" =~ $stage_pattern ]]; then
            pi_stage=${BASH_REMATCH[1]}
            os_id=raspberry-pi-os
        else
            platform_error "Unrecognized Raspberry Pi OS build metadata in /etc/rpi-issue."
            return 1
        fi
    fi

    case "$os_id:$os_version:$pi_stage" in
        ubuntu:24.04:) expected_codename=noble ;;
        ubuntu:26.04:) expected_codename=resolute ;;
        debian:13:|raspberry-pi-os:13:stage2) expected_codename=trixie ;;
        *)
            platform_error "Unsupported operating system: $os_id $os_version${pi_stage:+ ($pi_stage)}."
            return 1
            ;;
    esac
    if [[ -n "$os_codename" || -n "$pi_stage" ]] && [[ "$os_codename" != "$expected_codename" ]]; then
        platform_error "Cannot reconcile the release codename with $os_id $os_version."
        return 1
    fi

    # Resolute uses a symlink for the packaged uutils command. Use its fixed
    # executable path so privileged probes keep the existing path checks.
    if [[ "$os_id:$os_version" == ubuntu:26.04 && -L "$uname_tool" ]]; then
        uname_tool=/usr/lib/cargo/bin/coreutils/uname
    fi
    if [[ "${1:-}" == --trusted-tools ]]; then
        for tool in /usr/bin/dpkg "$uname_tool"; do
            if ! installer_tool_is_trusted "$tool"; then
                platform_error "unsafe installer executable: $tool"
                return 1
            fi
        done
    fi
    if [[ "$("$uname_tool" -s)" != Linux ]] ||
        ! kernel_arch=$("$uname_tool" -m) ||
        ! package_arch=$(/usr/bin/dpkg --print-architecture); then
        platform_error "Cannot determine Linux kernel and package architecture."
        return 1
    fi
    case "$package_arch:$kernel_arch" in
        arm64:aarch64|amd64:x86_64) ;;
        *)
            platform_error "Unsupported or inconsistent architecture for $os_id $os_version: packages=$package_arch, kernel=$kernel_arch."
            return 1
            ;;
    esac
    if [[ "$os_id" == raspberry-pi-os && "$package_arch" != arm64 ]]; then
        platform_error "Unsupported platform: $os_id $os_version $package_arch."
        return 1
    fi
    printf '%s %s %s\n' "$os_id" "$os_version" "$package_arch"
}

require_provisioning_platform() {
    local platform trust_mode=${1:-}
    if [[ "$EUID" == 0 ]]; then
        trust_mode=--trusted-tools
    fi
    platform=$(detect_platform "$trust_mode") || return 1
    if [[ "$platform" != "ubuntu 24.04 arm64" ]]; then
        platform_error "Detected target platform $platform. Provisioning is enabled only for ubuntu 24.04 arm64."
        return 1
    fi
    if [[ -n "${2:-}" ]]; then
        printf -v "$2" '%s' "$platform"
    fi
    printf '[OK] Detected platform %s\n' "$platform"
}

acquire_lifecycle_lock() {
    local lock_path=$1 lock_parent=${1%/*} lock_parent_mode lock_mode
    [[ -d "$lock_parent" && ! -L "$lock_parent" && "$(stat -c '%u' -- "$lock_parent")" == 0 ]] \
        || fail "the lifecycle lock directory must be a root-owned physical directory"
    lock_parent_mode=$(stat -c '%a' -- "$lock_parent")
    (( (8#$lock_parent_mode & 0022) == 0 || (8#$lock_parent_mode & 01000) != 0 )) \
        || fail "a writable lifecycle lock directory must have the sticky bit set"
    if [[ ! -e "$lock_path" && ! -L "$lock_path" ]]; then
        lock_stage=$(mktemp "$lock_parent/.$PROJECT_SLUG-lock.XXXXXX")
        # Link the private file exclusively. A concurrent invocation may win.
        if ! ln -T -- "$lock_stage" "$lock_path"; then
            [[ -e "$lock_path" || -L "$lock_path" ]] || fail "cannot create the lifecycle lock"
        fi
        rm -f -- "$lock_stage"
        lock_stage=""
    fi
    [[ -f "$lock_path" && ! -L "$lock_path" && "$(stat -c '%u' -- "$lock_path")" == 0 ]] \
        || fail "the lifecycle lock must be a root-owned regular file"
    lock_mode=$(stat -c '%a' -- "$lock_path")
    (( (8#$lock_mode & 0022) == 0 )) || fail "the lifecycle lock cannot be group/world writable"
    exec 9<"$lock_path"
    [[ /proc/$$/fd/9 -ef "$lock_path" ]] || fail "the lifecycle lock changed while opening"
    /usr/bin/flock -n 9 || fail "another $PROJECT_NAME lifecycle operation is running"
}

trusted_installer_path() {
    local path=$1 kind=$2 metadata owner mode
    while :; do
        [[ ! -L "$path" ]] || return 1
        if [[ "$kind" == directory ]]; then [[ -d "$path" ]] || return 1
        else [[ -f "$path" ]] || return 1; fi
        metadata=$(/usr/bin/stat -c '%u %a' -- "$path") || return 1
        read -r owner mode <<< "$metadata"
        [[ "$owner" == 0 ]] && (( (8#$mode & 0022) == 0 )) || return 1
        [[ "$path" != / ]] || return 0
        path=${path%/*}
        path=${path:-/}
        kind=directory
    done
}

installer_tool_is_trusted() {
    [[ -x "$1" ]] && trusted_installer_path "$1" file
}

require_installer_tool() {
    installer_tool_is_trusted "$1" || fail "unsafe installer executable: $1"
}

recover_pending_activation() {
    local root=$1 record="$1/.hei-activation" helper=${2:-} pending
    if [[ -e "$record" || -L "$record" ]]; then
        helper="$record/recover.py"
        trusted_installer_path "$helper" file &&
            [[ "$(/usr/bin/stat -c '%a' -- "$record")" == 700 && "$(/usr/bin/stat -c '%a' -- "$helper")" == 600 ]] \
            || fail "unsafe or unavailable activation recovery record: $record"
    elif [[ ! -e "$record.preparing" && ! -L "$record.preparing" && ! -e "$record.cleared" && ! -L "$record.cleared" ]]; then
        return 0
    else
        if [[ -z "$helper" ]]; then
            local active
            if active=$(readlink -f -- "$root/current") && [[ "${active%/*}" == "$root/releases" ]]; then
                helper="$active/scripts/hei-activation.py"
            fi
        fi
        [[ -n "$helper" ]] && trusted_installer_path "$helper" file ||
            fail "activation cleanup is pending under $root; run --recover from a verified installed release"
    fi
    /usr/bin/python3 -I "$helper" recover "$root" || fail "activation recovery failed: $record"
    for pending in "$record" "$record.preparing" "$record.cleared"; do
        [[ ! -e "$pending" && ! -L "$pending" ]] || fail "activation cleanup is still pending: $pending"
    done
}

hei_rollback_target_supported() {
    # Each release lists only verified source and target pairs.
    case "$1:$2" in
        *) return 1 ;;
    esac
}

hei_version_precedes() {
    local left=${1%%+*} right=${2%%+*} a b index
    local LC_ALL=C
    local -a left_parts right_parts
    IFS=. read -r -a left_parts <<<"${left%%-*}"
    IFS=. read -r -a right_parts <<<"${right%%-*}"
    for index in 0 1 2; do
        a=${left_parts[index]}
        b=${right_parts[index]}
        [[ "$a" == "$b" ]] && continue
        (( ${#a} < ${#b} )) || { (( ${#a} == ${#b} )) && [[ "$a" < "$b" ]]; }
        return "$?"
    done
    [[ "$left" == *-* ]] || return 1
    [[ "$right" == *-* ]] || return 0
    IFS=. read -r -a left_parts <<<"${left#*-}"
    IFS=. read -r -a right_parts <<<"${right#*-}"
    for index in "${!left_parts[@]}"; do
        a=${left_parts[index]}
        b=${right_parts[index]:-}
        [[ -n "$b" ]] || return 1
        [[ "$a" == "$b" ]] && continue
        if [[ "$a" =~ ^[0-9]+$ ]]; then
            [[ ! "$b" =~ ^[0-9]+$ ]] || (( ${#a} < ${#b} )) ||
                { (( ${#a} == ${#b} )) && [[ "$a" < "$b" ]]; }
        else
            [[ ! "$b" =~ ^[0-9]+$ && "$a" < "$b" ]]
        fi
        return "$?"
    done
    (( ${#left_parts[@]} < ${#right_parts[@]} ))
}

hei_is_snapshot() {
    local pattern='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)-snapshot\.g[0-9a-f]{12}$'
    [[ "$1" =~ $pattern ]]
}

hei_snapshot_commit() {
    local directory=$1 identity=$2 required_ancestor=${3:-}
    local target=${identity%-snapshot.*} source_version prerelease
    local version_pattern='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?(\+[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$'
    hei_is_snapshot "$identity" && hei_version_precedes 0.1.7 "$target" || return 1
    [[ -f "$directory/VERSION" && ! -L "$directory/VERSION" &&
        -f "$directory/.hei-snapshot" && ! -L "$directory/.hei-snapshot" ]] || return 1
    source_version=$(cat -- "$directory/VERSION") || return 1
    [[ "$source_version" =~ $version_pattern ]] &&
        ! hei_version_precedes "$target" "$source_version" || return 1
    prerelease=${source_version%%+*}
    if [[ "$prerelease" == *-* ]]; then
        prerelease=${prerelease#*-}
        [[ "$prerelease" != snapshot && "$prerelease" != snapshot.* &&
            ! "$prerelease" =~ (^|\.)0[0-9]+(\.|$) ]] || return 1
    fi
    LC_ALL=C awk -v identity="$identity" -v target="$target" \
        -v source_version="$source_version" -v ancestor="$required_ancestor" '
        function sha(value) { return length(value) == 40 && value ~ /^[0-9a-f]+$/ }
        function invalid() { malformed = 1; exit }
        NR == 1 { if ($0 != "1") invalid() }
        NR == 2 { if ($0 != target) invalid() }
        NR == 3 { if ($0 != source_version) invalid() }
        NR == 4 {
            commit = $0
            if (!sha(commit) || identity != target "-snapshot.g" substr(commit, 1, 12)) invalid()
        }
        # Prefix hashes so even an all-numeric SHA compares as a string.
        NR > 4 { if (!sha($0) || "g" $0 == "g" commit || seen["g" $0]++) invalid() }
        END {
            if (malformed || NR < 4) exit 1
            if (ancestor != "" && "g" commit != "g" ancestor && !(("g" ancestor) in seen)) exit 2
            print commit
        }
    ' "$directory/.hei-snapshot"
}

hei_installed_deployment() {
    local directory=$1 identity=${1##*/} commit digest
    if hei_is_snapshot "$identity"; then
        trusted_installer_path "$directory/VERSION" file &&
            trusted_installer_path "$directory/.hei-snapshot" file &&
            trusted_installer_path "$directory/.release.sha256" file || return 1
        digest=$(cat -- "$directory/.release.sha256") || return 1
        [[ "$digest" =~ ^[0-9a-fA-F]{64}$ ]] || return 1
        commit=$(hei_snapshot_commit "$directory" "$identity") || return 1
        printf '%s %s\n' "$identity" "$commit"
    else
        cat -- "$directory/VERSION"
    fi
}

active_deployment() {
    local path releases details
    path=$(readlink -f -- "$1") || return 1
    releases=$(readlink -f -- "${1%/*}/releases") || return 1
    [[ -L "$1" && "${path%/*}" == "$releases" ]] &&
        trusted_installer_path "$path/VERSION" file || return 1
    details=$(hei_installed_deployment "$path") || return 1
    if hei_is_snapshot "${path##*/}"; then
        [[ "${details%% *}" == "${path##*/}" ]] || return 1
    else
        [[ "$details" == "${path##*/}" ]] || return 1
    fi
    printf '%s\n' "$details"
}

if [[ -n "${BASH_SOURCE[0]:-}" && "${BASH_SOURCE[0]}" != "$0" ]]; then return 0; fi

set -Eeuo pipefail
umask 077
# Keep only settings needed for terminal output. Bash -p also protects input
# streamed through the documented sudo invocation before this code runs.
for inherited_setting in $(compgen -e); do
    export -n "${inherited_setting:?}"
done
unset BASH_ENV ENV CDPATH GLOBIGNORE TMPDIR
export PATH="/usr/sbin:/usr/bin:/sbin:/bin:/usr/local/sbin:/usr/local/bin"
export HOME=/root TERM="${TERM:-dumb}" LANG="${LANG:-C.UTF-8}" LC_ALL="${LC_ALL:-}" NO_COLOR="${NO_COLOR:-}"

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
artifact_directory=""
snapshot_target=""
config_source=""
tailscale_key_source=""
lifecycle_operation="install"
reuse_installed_release=false
recovery_only=false
verbose=false
provisioning_started=false
runner_started=false
temporary_root=""
staging_directory=""
config_stage=""
lock_stage=""
temporary_key_created=false
temporary_key_directory_created=false
active_stage_pid=""
active_reader_pid=""
active_stage_group=false
stage_output_directory=""
operation_log=""
temporary_link=""
release_input_stage="Release download"
completed_stages=("")
disabled_stages=("")
current_stage=""

usage() {
    cat <<'EOF'
Usage: install.sh --version VERSION --config PATH [--release-dir PATH] [--tailscale-auth-key-file PATH] [--verbose]
       install.sh --recover
EOF
}

fail() {
    printf '%s installation failed: %s\n' "$PROJECT_NAME" "$1" >&2
    exit 1
}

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
        --release-dir)
            (($# >= 2)) && [[ -n "$2" && -z "$artifact_directory" ]] || { usage >&2; exit 2; }
            artifact_directory=$2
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
        --recover)
            [[ $# == 1 && -z "$version$config_source$tailscale_key_source$artifact_directory"
                && "$lifecycle_operation" == install && "$reuse_installed_release" == false
                && "$verbose" == false && "$recovery_only" == false ]] || { usage >&2; exit 2; }
            recovery_only=true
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
if [[ "$lifecycle_operation" == rollback ]]; then
    [[ "$reuse_installed_release" == true ]] || fail "rollback requires a previously installed release"
    [[ -z "$artifact_directory" ]] || fail "rollback cannot use a local artifact"
else
    [[ "$reuse_installed_release" == false ]] || fail "installed release reuse is only valid for rollback"
fi

if [[ "$recovery_only" == false ]]; then
    [[ -n "$version" ]] || { usage >&2; fail "--version is required"; }
    [[ -n "$config_source" ]] || { usage >&2; fail "--config is required"; }
    semver_pattern='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?(\+[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$'
    [[ "$version" =~ $semver_pattern ]] || fail "invalid release version"
    version_core=${version%%[-+]*}
    version_suffix=${version#"$version_core"}
    case "$version_suffix" in
        -snapshot|-snapshot.*|-snapshot+*)
            hei_is_snapshot "$version" || fail "invalid snapshot deployment identity"
            [[ -n "$artifact_directory" ]] || fail "snapshots require --release-dir"
            snapshot_target=$version_core
            hei_version_precedes 0.1.7 "$snapshot_target" || fail "snapshot target must be newer than v0.1.7"
            ;;
    esac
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
fi

[[ "$EUID" -eq 0 ]] || fail "run the installer through sudo as root"
if [[ "$recovery_only" == false ]]; then
    [[ -r "$config_source" && -f "$config_source" && ! -L "$config_source" ]] \
        || fail "the supplied configuration must be a readable regular file, not a symbolic link"
    if [[ -n "$tailscale_key_source" ]]; then
        [[ -r "$tailscale_key_source" && -s "$tailscale_key_source" && -f "$tailscale_key_source" && ! -L "$tailscale_key_source" ]] \
            || fail "the Tailscale key must be a readable regular file, not a symbolic link"
    fi
fi

validated_platform=""
require_provisioning_platform --trusted-tools validated_platform
require_installer_tool /usr/bin/flock

legacy_layout=false
if [[ -e "$LEGACY_INSTALL_ROOT/current" || -L "$LEGACY_INSTALL_ROOT/current" ]]; then
    legacy_layout=true
    LOCK_PATH=$LEGACY_LOCK_PATH
fi
acquire_lifecycle_lock "$LOCK_PATH"
recovery_root=$INSTALL_ROOT
[[ "$legacy_layout" != true ]] || recovery_root=$LEGACY_INSTALL_ROOT
recovery_helper=""
if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]%/*}/scripts/hei-activation.py" ]]; then
    recovery_helper="$(cd -- "${BASH_SOURCE[0]%/*}" && pwd -P)/scripts/hei-activation.py"
fi
if [[ "$recovery_only" == true ]]; then
    recover_pending_activation "$recovery_root" "$recovery_helper"
    if [[ -e "$recovery_root/current" || -L "$recovery_root/current" ]]; then
        recovered_deployment=$(active_deployment "$recovery_root/current") ||
            fail "the active release has invalid or untrusted deployment metadata"
        printf 'Active version: %s\n' "${recovered_deployment%% *}"
    fi
    printf '[OK] No pending operator interface recovery\n'
    exit 0
fi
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

active_version=none
active_commit=""
if [[ -e "$CURRENT_LINK" || -L "$CURRENT_LINK" ]]; then
    [[ ! -L "$RELEASES_ROOT" ]] && details=$(active_deployment "$CURRENT_LINK") ||
        fail "the current release must point to a trusted version under $RELEASES_ROOT with valid deployment metadata"
    read -r active_version active_commit <<< "$details"
    [[ "$active_version" =~ $semver_pattern ]] || fail "the active release version is invalid"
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
archive_name="$PROJECT_SLUG-${version}.tar.gz"
manifest_name=SHA256SUMS
[[ "$version" != 0.1.6 ]] || manifest_name=SHA256SUMS.edge
if [[ -n "$artifact_directory" ]]; then
    release_input_stage="Local release artifacts"
    artifact_directory=${artifact_directory%/}
    [[ "$artifact_directory" == /* && "$artifact_directory" == "$(readlink -f -- "$artifact_directory")" ]] &&
        trusted_installer_path "$artifact_directory/$archive_name" file &&
        trusted_installer_path "$artifact_directory/$manifest_name" file ||
        fail "local artifacts must use a physical, root-owned path without group or world write access"
fi
progress_plan=("System requirements" "Base tools" "Toolchain" "$release_input_stage" "Release integrity" "Release extraction" "Dependencies" "Configuration" "Bootstrap" "Readiness" "Activation")
recover_pending_activation "$recovery_root" "$recovery_helper"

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
case "$lifecycle_operation" in
    install) operation_display=Install; printf '%s | Installing v%s\n' "$PROJECT_NAME" "$version" ;;
    update) operation_display=Update; printf '%s | Updating v%s -> v%s\n' "$PROJECT_NAME" "$active_version" "$version" ;;
    rollback) operation_display=Rollback; printf '%s | Rolling back v%s -> v%s\n' "$PROJECT_NAME" "$active_version" "$version" ;;
esac
export DEBIAN_FRONTEND=noninteractive
mark_stage_complete "System requirements"
apt_failure_is_transient() {
    local line found=false pending=false
    local transient='File has unexpected size|Mirror sync in progress|Temporary failure resolving|Could not resolve|Connection timed out|Connection failed|Could not connect| (500|502|503|504) (Internal Server Error|Bad Gateway|Service Unavailable|Gateway Timeout)'
    local permanent='NO_PUBKEY|EXPKEYSIG|BADSIG|not signed|invalid signature|signatures could not be verified|[Cc]ertificate verification failed|Hash Sum mismatch|does not have a Release file|Malformed entry|Conflicting values|Sub-process .* returned an error code'
    while IFS= read -r line; do
        [[ ! "$line" =~ $permanent ]] || return 1
        case "$line" in
            'E: Some index files failed to download.'*|'E: Unable to fetch some archives,'*) continue ;;
        esac
        if [[ "$line" =~ $transient ]]; then
            found=true
            pending=false
        elif [[ "$line" == Err:* && "$pending" == false ]]; then
            # APT prints the cause on the following indented line.
            pending=true
        elif [[ "$line" == E:* || "$line" == W:* || "$line" == Err:* || "$line" == dpkg:* || "$line" == [Ee]rror:* || "$pending" == true ]]; then
            return 1
        fi
    done <<< "$1"
    [[ "$found" == true && "$pending" == false ]]
}

retry_apt() {
    local attempt status output
    for attempt in 1 2 3; do
        status=0
        output=$(LC_ALL=C "$@" 2>&1) || status=$?
        [[ -z "$output" ]] || printf '%s\n' "$output"
        ((status != 0)) || return 0
        if ((status != 100 || attempt == 3)) || ! apt_failure_is_transient "$output"; then
            return "$status"
        fi
        printf '[WARN] Temporary package repository failure. Retrying (%d/3)...\n' "$((attempt + 1))"
        sleep "$attempt"
    done
}
prepare_base_tools() {
    local -a packages=(ca-certificates curl python3 python3-venv util-linux)
    local package
    for package in "${packages[@]}"; do
        if [[ "$(dpkg-query -W -f='${Status}' "$package" 2>/dev/null)" != 'install ok installed' ]]; then
            retry_apt apt-get update -o APT::Update::Error-Mode=any || return "$?"
            retry_apt apt-get install --yes --no-install-recommends "${packages[@]}"
            return "$?"
        fi
    done
}
prepare_toolchain() {
    local package_arch=$1 uv_path just_target
    uv_path=$(type -P uv) || uv_path=
    if [[ -n "$uv_path" ]]; then
        require_installer_tool "$uv_path"
    fi
    if [[ -z "$uv_path" || "$("$uv_path" --version | awk '{print $2}')" != "$UV_VERSION" ]]; then
        [[ "$reuse_installed_release" == false ]] || fail "the required uv version is unavailable"
        curl --fail --silent --show-error --location "https://astral.sh/uv/${UV_VERSION}/install.sh" \
            | env UV_INSTALL_DIR=/usr/local/bin UV_NO_MODIFY_PATH=1 sh
        uv_path=/usr/local/bin/uv
    fi
    require_installer_tool "$uv_path"
    if [[ ! -e /usr/local/bin/just && ! -L /usr/local/bin/just ]]; then
        [[ "$reuse_installed_release" == false ]] || fail "native Just is unavailable"
        case "$package_arch" in
            arm64) just_target=aarch64-unknown-linux-musl ;;
            amd64) just_target=x86_64-unknown-linux-musl ;;
            *) fail "no native Just build is configured for $package_arch" ;;
        esac
        curl --fail --silent --show-error --location https://just.systems/install.sh \
            | bash -s -- --tag "$JUST_VERSION" --target "$just_target" --to /usr/local/bin
    fi
    [[ "$("$uv_path" --version | awk '{print $2}')" == "$UV_VERSION" ]] || fail "could not install the required uv version"
    require_installer_tool /usr/local/bin/just
    [[ "$(/usr/local/bin/just --version | awk '{print $2}')" == "$JUST_VERSION" ]] \
        || fail "the existing Just command has a different version and was preserved"
}

prepare_system_tools() {
    if [[ "$reuse_installed_release" == true ]]; then
        disabled_stages+=("Base tools")
    else
        run_compact "Base tools" prepare_base_tools
    fi
    run_compact "Toolchain" prepare_toolchain "${validated_platform##* }"
}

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

prepare_release_dependencies() {
    cd "$1"
    # Use the target release's recipe without starting a second operation log.
    ANSIBLE_COLLECTIONS_PATH="$1/ansible/collections" HOME_EDGE_INFRA_PARENT_LOG="$operation_log" \
        /usr/local/bin/just dependencies "$2"
}

ensure_root_directory /opt
ensure_root_directory "$INSTALL_ROOT"
ensure_root_directory "$RELEASES_ROOT"
ensure_root_directory /etc
ensure_root_directory "$CONFIG_ROOT"

if [[ "$reuse_installed_release" == true ]]; then
    disabled_stages+=("Release download" "Release extraction")
    completed_stages+=("Release integrity")
else
temporary_root=$(mktemp -d "/tmp/$PROJECT_SLUG-install.XXXXXX")
release_url="https://github.com/${REPOSITORY}/releases/download/v${version}"
download_release() {
    curl --fail --silent --show-error --location --retry 3 \
        "$release_url/$archive_name" --output "$temporary_root/$archive_name"
    curl --fail --silent --show-error --location --retry 3 \
        "$release_url/$manifest_name" --output "$temporary_root/SHA256SUMS"
}
copy_local_release() {
    cp -- "$artifact_directory/$archive_name" "$temporary_root/$archive_name"
    cp -- "$artifact_directory/$manifest_name" "$temporary_root/SHA256SUMS"
}
if [[ -n "$artifact_directory" ]]; then
    run_compact "$release_input_stage" copy_local_release
else
    run_compact "$release_input_stage" download_release
fi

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

source_version=$(cat -- "$staging_directory/VERSION") || fail "release archive lacks VERSION"
if [[ -n "$snapshot_target" ]]; then
    [[ ! -e "$staging_directory/.release.sha256" ]] &&
        grep -Fxq 'readonly PROJECT_SNAPSHOT_FORMAT=1' "$staging_directory/scripts/project.sh" ||
        fail "snapshot archive has incompatible source version or installer metadata"
    candidate_commit=$(hei_snapshot_commit "$staging_directory" "$version" "$active_commit") || {
        status=$?
        [[ "$status" != 2 ]] || fail "snapshot commit is not a descendant of the active snapshot"
        fail "snapshot archive metadata does not match the requested deployment identity"
    }
else
    [[ "$source_version" == "$version" && ! -e "$staging_directory/.hei-snapshot" ]] ||
        fail "release archive VERSION does not match the requested version or contains snapshot metadata"
fi

archive_digest=$(awk '{print $1}' "$temporary_root/verified.SHA256SUMS")
printf '%s\n' "$archive_digest" > "$staging_directory/.release.sha256"
if [[ -n "$snapshot_target" ]]; then
    # Allow unprivileged HEI version queries to validate the public checksum.
    chmod 0644 -- "$staging_directory/.release.sha256"
fi
if [[ -e "$release_directory" || -L "$release_directory" ]]; then
    [[ -d "$release_directory" && ! -L "$release_directory" ]] \
        || fail "the requested release path exists but is not a physical directory"
    ensure_root_directory "$release_directory"
    [[ -f "$release_directory/.release.sha256" && ! -L "$release_directory/.release.sha256" ]] \
        || fail "the requested release already exists without a verified installer marker"
    [[ "$(cat "$release_directory/.release.sha256")" == "$archive_digest" ]] \
        || fail "the requested release directory contains different content; it was preserved"
    if [[ -n "$snapshot_target" ]]; then
        [[ "$(hei_installed_deployment "$release_directory")" == "$version $candidate_commit" ]] &&
            cmp -s -- "$staging_directory/.hei-snapshot" "$release_directory/.hei-snapshot" &&
            cmp -s -- "$staging_directory/VERSION" "$release_directory/VERSION" ||
            fail "the existing snapshot metadata differs; it was preserved"
    fi
fi
if [[ -n "$artifact_directory" ]]; then
    prepare_system_tools
fi
python3 "$staging_directory/scripts/release.py" --tag "v$source_version" >>"$operation_log"
if [[ -n "$snapshot_target" ]]; then
    printf 'Snapshot deployment v%s (commit %s)\n' "$version" "$candidate_commit" >>"$operation_log"
fi
if [[ -d "$release_directory" ]]; then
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
