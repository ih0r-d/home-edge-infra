# shellcheck shell=bash

platform_error() {
    printf '[ERROR] %s\n' "$1" >&2
}

# Set the caller's identity variables from data without evaluating shell code.
read_os_release() {
    local release_file=$1 line key value seen=" "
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
}

# Can be sourced by the platform preflight and stage runner without starting installation.
detect_platform() {
    local LC_ALL=C
    local release_file="/etc/os-release" pi_issue="/etc/rpi-issue"
    local os_id="" os_version="" os_codename=""
    local pi_stage="" pi_record pi_header kernel_arch package_arch expected_codename tool
    local uname_tool=/usr/bin/uname
    local pi_pattern='^Raspberry Pi reference [0-9]{4}-[0-9]{2}-[0-9]{2}$'
    local stage_pattern='^Generated using pi-gen, https://github\.com/RPi-Distro/pi-gen, [[:xdigit:]]{40}, (stage[0-9]+)$'

    read_os_release "$release_file" || return 1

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
