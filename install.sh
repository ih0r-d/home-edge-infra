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
provisioning_started=false
temporary_root=""
staging_directory=""
config_stage=""
temporary_link=""
temporary_key_created=false
temporary_key_directory_created=false

usage() {
    cat <<'EOF'
Usage: install.sh --version VERSION --config PATH [--tailscale-auth-key-file PATH]
EOF
}

fail() {
    printf 'Home Pi Infra installation failed: %s\n' "$1" >&2
    exit 1
}

cleanup_resources() {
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

on_exit() {
    local status=$?
    trap - EXIT HUP INT TERM
    cleanup_resources || status=1
    if (( status != 0 )); then
        printf 'Home Pi Infra installation failed. Temporary credentials were cleaned up where possible.\n' >&2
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

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install --yes --no-install-recommends ca-certificates curl python3 python3-venv util-linux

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
else
temporary_root=$(mktemp -d /tmp/home-pi-infra-install.XXXXXX)
archive_name="home-pi-infra-${version}.tar.gz"
release_url="https://github.com/${REPOSITORY}/releases/download/v${version}"
curl --fail --silent --show-error --location --retry 3 \
    "$release_url/$archive_name" --output "$temporary_root/$archive_name"
curl --fail --silent --show-error --location --retry 3 \
    "$release_url/SHA256SUMS" --output "$temporary_root/SHA256SUMS"

[[ "$(awk 'END { print NR }' "$temporary_root/SHA256SUMS")" == 1 ]] \
    || fail "release checksum manifest must contain exactly one entry"
read -r archive_digest listed_archive extra_checksum_field < "$temporary_root/SHA256SUMS"
[[ "$archive_digest" =~ ^[0-9a-fA-F]{64}$ && "$listed_archive" == "$archive_name" && -z "${extra_checksum_field:-}" ]] \
    || fail "release checksum manifest does not match the requested archive"
printf '%s  %s\n' "$archive_digest" "$archive_name" > "$temporary_root/verified.SHA256SUMS"
(cd "$temporary_root" && sha256sum --check --strict verified.SHA256SUMS)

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
(umask 022; tar --no-same-owner --no-same-permissions --strip-components=1 -xzf "$temporary_root/$archive_name" -C "$staging_directory")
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
(
        cd "$release_directory"
        just dependencies
    )
fi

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

provisioning_started=true
(
    cd "$release_directory/ansible"
    ANSIBLE_COLLECTIONS_PATH="$release_directory/ansible/collections" \
        uv run --project "$release_directory" --locked ansible-playbook playbooks/bootstrap.yaml
)
(
    cd "$release_directory/ansible"
    ANSIBLE_COLLECTIONS_PATH="$release_directory/ansible/collections" \
        uv run --project "$release_directory" --locked ansible-playbook playbooks/deploy.yaml
)

cleanup_resources
temporary_link="$INSTALL_ROOT/.current-${version}-$$"
ln -s -- "$release_directory" "$temporary_link"
mv -Tf -- "$temporary_link" "$CURRENT_LINK"
temporary_link=""

cleanup_resources
trap - EXIT HUP INT TERM
case "$lifecycle_operation" in
    install) printf 'Home Pi Infra %s installed and verified successfully.\n' "$version" ;;
    update) printf 'Home Pi Infra updated to %s and verified successfully.\n' "$version" ;;
    rollback) printf 'Home Pi Infra rolled back to %s and verified successfully.\n' "$version" ;;
esac
