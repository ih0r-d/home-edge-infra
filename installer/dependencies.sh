# shellcheck shell=bash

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

prepare_release_dependencies() {
    cd "$1"
    # Use the target release's recipe without starting a second operation log.
    ANSIBLE_COLLECTIONS_PATH="$1/ansible/collections" HOME_EDGE_INFRA_PARENT_LOG="$operation_log" \
        /usr/local/bin/just dependencies "$2"
}
