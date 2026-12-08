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
