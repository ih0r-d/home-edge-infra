# shellcheck shell=bash
# Internal identity and paths. Source only from the verified release or source tree.
readonly PROJECT_NAME="Home Edge Infra"
readonly PROJECT_SLUG="home-edge-infra"
readonly PROJECT_CLI="hei"
readonly PROJECT_OWNER="ih0r-d"
readonly PROJECT_DEFAULT_HOSTNAME="home-edge"

readonly PROJECT_INSTALL_ROOT="/opt/$PROJECT_SLUG"
readonly PROJECT_CONFIG_ROOT="/etc/$PROJECT_SLUG"
readonly PROJECT_LOG_ROOT="/var/log/$PROJECT_SLUG"
readonly PROJECT_CONFIG_PATH="$PROJECT_CONFIG_ROOT/config.yaml"
readonly PROJECT_RELEASES_ROOT="$PROJECT_INSTALL_ROOT/releases"
readonly PROJECT_CURRENT_LINK="$PROJECT_INSTALL_ROOT/current"
readonly PROJECT_BACKUP_UNIT="${PROJECT_SLUG%-infra}-backup"
readonly PROJECT_SNAPSHOT_FORMAT=1

# A native caller has no launcher to verify the first library it sources.
hei_installer_library_is_trusted() {
    local path=$1 metadata owner mode
    if declare -F hei_trusted_path >/dev/null; then
        hei_trusted_path "$path" file
        return
    fi
    [[ -f "$path" ]] || return 1
    while :; do
        [[ ! -L "$path" ]] || return 1
        metadata=$(/usr/bin/stat -c '%u %a' -- "$path") || return 1
        read -r owner mode <<< "$metadata"
        [[ "$owner" == 0 ]] && (( (8#$mode & 0022) == 0 )) || return 1
        [[ "$path" != / ]] || return 0
        path=${path%/*}
        path=${path:-/}
    done
}

hei_load_installer_modules() {
    local source_path=${BASH_SOURCE[0]} root installed=false module
    local legacy_root=/opt/home-pi-infra
    [[ "$source_path" == /* ]] || source_path=$PWD/$source_path
    root=$(cd -- "${source_path%/*}/.." && pwd -P) || return 1
    case "$source_path" in
        "$PROJECT_INSTALL_ROOT/"*|"$legacy_root/"*)
            [[ "${root%/*}" == "$PROJECT_RELEASES_ROOT" || "${root%/*}" == "$legacy_root/releases" ]] ||
                return 1 ;;
    esac
    if [[ "${root%/*}" == "$PROJECT_RELEASES_ROOT" || "${root%/*}" == "$legacy_root/releases" ]] ||
        declare -F hei_trusted_path >/dev/null; then
        installed=true
        hei_installer_library_is_trusted "$root/install.sh" || return 1
    else
        [[ -f "$root/install.sh" && ! -L "$root/install.sh" ]] || return 1
    fi
    # shellcheck source=install.sh
    source "$root/install.sh" || return 1
    for module in "$@"; do
        module="$root/installer/$module.sh"
        if [[ "$installed" == true ]]; then
            trusted_installer_path "$module" file || return 1
        else
            [[ ! -L "$root/installer" && -f "$module" && ! -L "$module" ]] || return 1
        fi
        source "$module" || return 1
    done
}

hei_check_platform() {
    if ! hei_load_installer_modules platform; then
        printf '[ERROR] The release has invalid or unsafe installer modules.\n' >&2
        return 1
    fi
    require_provisioning_platform
}

hei_deployment_details() (
    hei_load_installer_modules || return 1
    hei_installed_deployment "$1"
)

hei_deployment_identity() {
    local details
    details=$(hei_deployment_details "$1") || return 1
    printf '%s\n' "${details%% *}"
}
