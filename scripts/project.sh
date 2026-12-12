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

hei_deployment_details() (
    # Reuse the standalone installer's validator without altering the caller.
    # shellcheck source=install.sh
    source "${BASH_SOURCE[0]%/*}/../install.sh" || return 1
    hei_installed_deployment "$1"
)

hei_deployment_identity() {
    local details
    details=$(hei_deployment_details "$1") || return 1
    printf '%s\n' "${details%% *}"
}
