#!/bin/bash -p

# These primitives are also used by the release when it already has trusted code.
trusted_installer_path() {
    local path=$1 kind=$2 root=${3:-/} metadata owner mode
    [[ "$path" == /* ]] || return 1
    while :; do
        [[ ! -L "$path" ]] || return 1
        if [[ "$kind" == directory ]]; then [[ -d "$path" ]] || return 1
        else [[ -f "$path" ]] || return 1; fi
        metadata=$(/usr/bin/stat -c '%u %a' -- "$path") || return 1
        read -r owner mode <<< "$metadata"
        [[ "$owner" == 0 ]] && (( (8#$mode & 0022) == 0 )) || return 1
        [[ "$path" != "$root" ]] || return 0
        [[ "$path" != / ]] || return 1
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

acquire_lifecycle_lock() {
    local lock_path=$1 lock_parent=${1%/*} lock_parent_mode lock_mode
    require_installer_tool /usr/bin/flock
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

recover_pending_activation() {
    local root=$1 record="$1/.hei-activation" helper pending release
    if [[ -e "$record" || -L "$record" ]]; then
        helper="$record/recover.py"
        trusted_installer_path "$helper" file &&
            [[ "$(/usr/bin/stat -c '%a' -- "$record")" == 700 && "$(/usr/bin/stat -c '%a' -- "$helper")" == 600 ]] ||
            fail "unsafe or unavailable activation recovery record: $record"
    elif [[ -e "$record.preparing" || -L "$record.preparing" || -e "$record.cleared" || -L "$record.cleared" ]]; then
        # A partial record can precede the journal's own recovery program.
        for release in "$root/releases"/*; do
            helper="$release/scripts/hei-activation.py"
            if trusted_installer_path "$release/.release.sha256" file &&
                [[ "$(<"$release/.release.sha256")" =~ ^[[:xdigit:]]{64}$ ]] &&
                trusted_installer_path "$helper" file; then
                break
            fi
            helper=""
        done
        [[ -n "${helper:-}" ]] ||
            fail "activation cleanup is pending under $root; run --recover from a verified installed release"
    else
        return 0
    fi
    /usr/bin/python3 -I "$helper" recover "$root" || fail "activation recovery failed: $record"
    for pending in "$record" "$record.preparing" "$record.cleared"; do
        [[ ! -e "$pending" && ! -L "$pending" ]] || fail "activation cleanup is still pending: $pending"
    done
}

valid_release_version() {
    local pattern='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?(\+[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$'
    local version=${1%%+*}
    [[ "$1" =~ $pattern ]] &&
        { [[ "$version" != *-* ]] || [[ ! "${version#*-}" =~ (^|\.)0[0-9]+(\.|$) ]]; }
}

hei_is_snapshot() {
    local pattern='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)-snapshot\.g[0-9a-f]{12}$'
    [[ "$1" =~ $pattern ]]
}

hei_snapshot_commit() {
    local directory=$1 identity=$2 required_ancestor=${3:-}
    local target=${identity%-snapshot.*} source_version
    hei_is_snapshot "$identity" && [[ "$target" != 0.1.7 ]] &&
        printf '%s\n' 0.1.7 "$target" | LC_ALL=C sort -V -C || return 1
    [[ -f "$directory/VERSION" && ! -L "$directory/VERSION" &&
        -f "$directory/.hei-snapshot" && ! -L "$directory/.hei-snapshot" ]] || return 1
    source_version=$(<"$directory/VERSION")
    valid_release_version "$source_version" &&
        [[ ! "${source_version#"${source_version%%[-+]*}"}" =~ ^-snapshot([.+]|$) ]] &&
        printf '%s\n' "${source_version%%[-+]*}" "$target" | LC_ALL=C sort -V -C || return 1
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

# Bootstrap identity is checked by scripts/release.py.
readonly PROJECT_NAME="Home Edge Infra"
readonly PROJECT_SLUG="home-edge-infra"
readonly PROJECT_OWNER="ih0r-d"
readonly REPOSITORY="$PROJECT_OWNER/$PROJECT_SLUG"

usage() {
    cat <<'EOF'
Usage: install.sh --version VERSION --config PATH [--release-dir PATH] [--tailscale-auth-key-file PATH] [--verbose]
       install.sh --recover
EOF
}

fail() { printf '%s installation failed: %s\n' "$PROJECT_NAME" "$1" >&2; exit 1; }

arguments=("$@")
version="" config_source="" artifact_directory="" tailscale_key_source=""
snapshot_target="" lifecycle_operation=install reuse_installed_release=false recovery_only=false verbose=false
while (($#)); do
    case "$1" in
        --version|--config|--tailscale-auth-key-file|--lifecycle-operation|--release-dir)
            (($# >= 2)) || { usage >&2; exit 2; }
            case "$1" in
                --version) version=$2 ;;
                --config) config_source=$2 ;;
                --tailscale-auth-key-file) tailscale_key_source=$2 ;;
                --lifecycle-operation) lifecycle_operation=$2 ;;
                --release-dir)
                    [[ -n "$2" && -z "$artifact_directory" ]] || { usage >&2; exit 2; }
                    artifact_directory=$2 ;;
            esac
            shift 2 ;;
        --recover)
            [[ $# == 1 && -z "$version$config_source$tailscale_key_source$artifact_directory" &&
                "$lifecycle_operation" == install && "$reuse_installed_release" == false &&
                "$verbose" == false ]] || { usage >&2; exit 2; }
            recovery_only=true; shift ;;
        --reuse-installed-release) reuse_installed_release=true; shift ;;
        --verbose) verbose=true; shift ;;
        --help|-h) usage; exit 0 ;;
        *) usage >&2; fail "unknown argument: $1" ;;
    esac
done

if [[ "$recovery_only" == false ]]; then
    [[ -n "$version" ]] || { usage >&2; fail "--version is required"; }
    [[ -n "$config_source" ]] || { usage >&2; fail "--config is required"; }
    valid_release_version "$version" || fail "invalid release version"
    case "${version#"${version%%[-+]*}"}" in
        -snapshot|-snapshot.*|-snapshot+*)
            [[ -n "$artifact_directory" ]] || fail "snapshots require --release-dir"
            snapshot_target=${version%-snapshot.*} ;;
    esac
fi

[[ "$EUID" -eq 0 ]] || fail "run the installer through sudo as root"

INSTALL_ROOT="/opt/$PROJECT_SLUG"
LEGACY_INSTALL_ROOT=/opt/home-pi-infra
LEGACY_LOCK_PATH=/run/lock/home-pi-infra-install.lock
recovery_root=$INSTALL_ROOT
LOCK_PATH="/run/lock/$PROJECT_SLUG-install.lock"
if [[ -e "$LEGACY_INSTALL_ROOT/current" || -L "$LEGACY_INSTALL_ROOT/current" ]]; then
    recovery_root=$LEGACY_INSTALL_ROOT
    LOCK_PATH=$LEGACY_LOCK_PATH
fi
active_release=$(readlink -f -- "$recovery_root/current" 2>/dev/null) || active_release=""
temporary_root="" payload="" lock_stage="" bootstrap_pid=""
bootstrap_cleanup() {
    if [[ -n "$bootstrap_pid" ]]; then
        # The cold path tracks curl directly. Release stages own their groups.
        kill -KILL "$bootstrap_pid" 2>/dev/null || true
        wait "$bootstrap_pid" 2>/dev/null || true
    fi
    [[ -z "$lock_stage" ]] || rm -f -- "$lock_stage"
    [[ -z "$temporary_root" ]] || rm -rf -- "$temporary_root"
}
trap bootstrap_cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

lock_selected_lifecycle() {
    local locked_root=$INSTALL_ROOT locked_active
    acquire_lifecycle_lock "$LOCK_PATH"
    [[ ! -e "$LEGACY_INSTALL_ROOT/current" && ! -L "$LEGACY_INSTALL_ROOT/current" ]] || locked_root=$LEGACY_INSTALL_ROOT
    locked_active=$(readlink -f -- "$recovery_root/current" 2>/dev/null) || locked_active=""
    [[ "$locked_root" == "$recovery_root" && "$locked_active" == "$active_release" ]] ||
        fail "the active release changed; retry this operation"
}

if [[ "$recovery_only" == true ]]; then
    lock_selected_lifecycle
    recover_pending_activation "$recovery_root"
    if [[ -e "$recovery_root/current" || -L "$recovery_root/current" ]]; then
        deployment=$(active_deployment "$recovery_root/current") ||
            fail "the active release has invalid or untrusted deployment metadata"
        printf 'Active version: %s\n' "${deployment%% *}"
    fi
    printf '[OK] No pending operator interface recovery\n'
    exit 0
fi

runtime_root=""
if [[ -L "$recovery_root/current" && "${active_release%/*}" == "$recovery_root/releases" &&
    ( -e "$active_release/installer" || -L "$active_release/installer" ) ]]; then
    active_installer="$active_release/install.sh"
    trusted_installer_path "$active_installer" file || fail "the active release installer is unsafe"
    if [[ -z "${BASH_SOURCE[0]:-}" || ! "${BASH_SOURCE[0]}" -ef "$active_installer" ]]; then
        exec /bin/bash -p "$active_installer" "${arguments[@]}"
    fi
    runtime_root=$active_release
fi

archive_name="$PROJECT_SLUG-${version}.tar.gz"
manifest_name=SHA256SUMS
archive_prefix="$PROJECT_SLUG-${version}"
if [[ "$version" == 0.1.6 ]]; then
    manifest_name=SHA256SUMS.edge
    archive_prefix="home-pi-infra-${version}"
fi
release_input_stage="Release download"
if [[ -n "$artifact_directory" ]]; then
    release_input_stage="Local release artifacts"
    artifact_directory=${artifact_directory%/}
    [[ "$artifact_directory" == /* && "$artifact_directory" == "$(readlink -f -- "$artifact_directory")" ]] &&
        trusted_installer_path "$artifact_directory/$archive_name" file &&
        trusted_installer_path "$artifact_directory/$manifest_name" file ||
        fail "local artifacts must use a physical, root-owned path without group or world write access"
fi

prepare_archive_workspace() {
    temporary_root=$(mktemp -d "/tmp/$PROJECT_SLUG-install.XXXXXX")
    payload="$temporary_root/release"
}

download_artifact() {
    local status=0
    local -a request=(/usr/bin/curl -q --proto '=https' --proto-redir '=https' --fail --silent --show-error
        --location --retry 3 "$1" --output "$2")
    if [[ -n "$runtime_root" ]]; then
        # The release stage already owns the process group.
        "${request[@]}"
        return
    fi
    "${request[@]}" &
    bootstrap_pid=$!
    wait "$bootstrap_pid" || status=$?
    bootstrap_pid=""
    return "$status"
}

fetch_archive() {
    local release_url="https://github.com/${REPOSITORY}/releases/download/v${version}"
    if [[ -n "$artifact_directory" ]]; then
        cp -- "$artifact_directory/$archive_name" "$temporary_root/$archive_name"
        cp -- "$artifact_directory/$manifest_name" "$temporary_root/SHA256SUMS"
    else
        require_installer_tool /usr/bin/curl
        download_artifact "$release_url/$archive_name" "$temporary_root/$archive_name"
        download_artifact "$release_url/$manifest_name" "$temporary_root/SHA256SUMS"
    fi
}

verify_archive() {
    local archive_digest listed_archive extra_checksum_field archive_error
    [[ "$(awk 'END { print NR }' "$temporary_root/SHA256SUMS")" == 1 ]] \
        || fail "release checksum manifest must contain exactly one entry"
    read -r archive_digest listed_archive extra_checksum_field < "$temporary_root/SHA256SUMS"
    [[ "$archive_digest" =~ ^[0-9a-fA-F]{64}$ && "$listed_archive" == "$archive_name" && -z "${extra_checksum_field:-}" ]] \
        || fail "release checksum manifest does not match the requested archive"
    printf '%s  %s\n' "$archive_digest" "$archive_name" > "$temporary_root/verified.SHA256SUMS"
    (cd "$temporary_root" && sha256sum --check --strict verified.SHA256SUMS) || fail "release checksum verification failed"

    mkdir -- "$payload"
    LC_ALL=C tar --quoting-style=escape -tzf "$temporary_root/$archive_name" > "$temporary_root/archive-paths"
    LC_ALL=C tar --quoting-style=escape -tvzf "$temporary_root/$archive_name" > "$temporary_root/archive-details"
    archive_error=$(LC_ALL=C awk -v prefix="$archive_prefix" '
        function error(message) { print "release archive " message; failed=1; exit }
        FILENAME == ARGV[1] {
            if ($0 ~ /^\// || index($0, "\\") || index($0, "//")) error("contains an unsafe path")
            roots += ($0 == prefix "/")
            path = $0
            sub(/\/$/, "", path)
            if (path != prefix && index(path, prefix "/") != 1) error("contains a path outside its version directory")
            if (("/" path "/") ~ /\/\.\.?\//) error("contains an unsafe path component")
            if (seen[path]++) error("contains duplicate paths")
            next
        }
        $1 !~ /^[-d]/ { error("contains a symbolic link or special file") }
        { size += $3 }
        END {
            if (failed) exit
            if (roots != 1) print "release archive must contain exactly one version root directory"
            else if (size > 1073741824) print "release archive expands beyond the 1 GiB safety limit"
        }
    ' "$temporary_root/archive-paths" "$temporary_root/archive-details")
    [[ -z "$archive_error" ]] || fail "$archive_error"
    (umask 022; tar --no-same-owner --no-same-permissions --strip-components=1 \
        -xzf "$temporary_root/$archive_name" -C "$payload")
    chmod 0755 -- "$payload"
    [[ -f "$payload/installer/main.sh" ]] ||
        fail "this archive requires its corresponding historical installer"
    [[ -s "$payload/VERSION" ]] || fail "release archive lacks VERSION"
    if [[ -z "$snapshot_target" ]]; then
        [[ "$(<"$payload/VERSION")" == "$version" && ! -e "$payload/.hei-snapshot" ]] ||
            fail "release archive VERSION does not match the requested version or contains snapshot metadata"
    else
        [[ ! -e "$payload/.release.sha256" ]] &&
            grep -Fxq 'readonly PROJECT_SNAPSHOT_FORMAT=1' "$payload/scripts/project.sh" ||
            fail "snapshot archive has incompatible source version or installer metadata"
        hei_snapshot_commit "$payload" "$version" >/dev/null ||
            fail "snapshot archive metadata does not match the requested deployment identity"
    fi
}

if [[ -z "$runtime_root" ]]; then
    [[ "$reuse_installed_release" == false ]] || fail "rollback requires the active release installer"
    prepare_archive_workspace
    fetch_archive
    verify_archive
    runtime_root=$payload
fi

# shellcheck source=installer/main.sh
trusted_installer_path "$runtime_root/installer/main.sh" file "$temporary_root" ||
    fail "unsafe release installer module: $runtime_root/installer/main.sh"
source "$runtime_root/installer/main.sh"
