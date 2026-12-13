# shellcheck shell=bash

# Reuse the standalone bootstrap's trusted path check.
if ! declare -F trusted_installer_path >/dev/null; then
    # shellcheck source=install.sh
    source "${BASH_SOURCE[0]%/*}/../install.sh"
fi
