#!/usr/bin/env bash

set -uo pipefail
umask 077

readonly INSTALL_ROOT="/opt/home-pi-infra"
readonly RELEASES_ROOT="$INSTALL_ROOT/releases"
readonly CURRENT_LINK="$INSTALL_ROOT/current"
readonly CONFIG_PATH="/etc/home-pi-infra/config.yaml"

failures=0
readiness_log=""

pass() {
    printf 'PASS %s\n' "$1"
}

warn() {
    printf 'WARN %s\n' "$1"
}

fail() {
    printf 'FAIL %s\n' "$1"
    failures=$((failures + 1))
}

source_root=${1:-"$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"}
verbose=${2:-false}
[[ "$verbose" == verbose=true ]] && verbose=true
[[ "$verbose" == verbose=false ]] && verbose=false
if [[ "$verbose" != true && "$verbose" != false ]]; then
    printf 'Usage: doctor.sh [SOURCE_ROOT] [true|false]\n' >&2
    exit 2
fi
log_root=/var/log/home-pi-infra
if [[ -L "$log_root" ]]; then
    printf 'FAIL operation log directory cannot be a symbolic link\n'
    exit 1
fi
if [[ "$EUID" -eq 0 ]]; then
    install -d -o root -g root -m 0711 "$log_root"
    chmod 0711 "$log_root"
else
    sudo install -d -o root -g root -m 0711 "$log_root"
    sudo chmod 0711 "$log_root"
fi
if [[ "$EUID" -eq 0 ]]; then
    log_owner=$(stat -c '%u' "$log_root")
    log_mode=$(stat -c '%a' "$log_root")
else
    log_owner=$(sudo stat -c '%u' "$log_root")
    log_mode=$(sudo stat -c '%a' "$log_root")
fi
if [[ "$log_owner" != 0 ]] || (( (8#$log_mode & 0022) != 0 )); then
    printf 'FAIL operation log directory must be root-owned and not group/world writable\n'
    exit 1
fi
readiness_log="$log_root/doctor-$(date -u +%Y%m%dT%H%M%SZ)-$$.log"
if [[ "$EUID" -eq 0 ]]; then
    install -o root -g root -m 0600 /dev/null "$readiness_log"
else
    sudo install -o "$(id -u)" -g "$(id -g)" -m 0600 /dev/null "$readiness_log"
fi
if [[ "$EUID" -eq 0 ]]; then
    find "$log_root" -maxdepth 1 -type f -name '*.log' -mtime +30 -delete 2>/dev/null || true
else
    sudo find "$log_root" -maxdepth 1 -type f -name '*.log' -mtime +30 -delete 2>/dev/null || true
fi
printf 'Home Pi Infra · Doctor\n'
source_root=$(cd -- "$source_root" 2>/dev/null && pwd -P) || source_root=""
release_root=""
config_valid=false

if [[ -L "$CURRENT_LINK" ]]; then
    active_root=$(readlink -f -- "$CURRENT_LINK" 2>/dev/null || true)
    if [[ -n "$active_root" && "$active_root" == "$RELEASES_ROOT/"* && -d "$active_root" \
        && -f "$active_root/VERSION" && ! -L "$active_root/VERSION" ]]; then
        release_root=$active_root
        pass "active release $(cat "$active_root/VERSION")"
    else
        fail "active release pointer is invalid"
    fi
elif [[ -e "$CURRENT_LINK" ]]; then
    fail "active release path is not a symbolic link"
else
    warn "no installed active release; checking the supplied source checkout"
fi

if [[ -z "$release_root" && -n "$source_root" && -f "$source_root/VERSION" \
    && -f "$source_root/ansible/playbooks/deploy.yaml" ]]; then
    release_root=$source_root
fi
if [[ -z "$release_root" ]]; then
    fail "no usable installed release or source checkout"
fi

if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    if [[ "${ID:-}" == ubuntu && "${VERSION_ID:-}" == 24.04 \
        && "$(dpkg --print-architecture 2>/dev/null || true)" == arm64 \
        && "$(uname -m 2>/dev/null || true)" == aarch64 ]]; then
        pass "Ubuntu 24.04 ARM64"
    else
        fail "requires Ubuntu 24.04 ARM64"
    fi
else
    fail "cannot identify operating system"
fi

for tool in uv just python3 systemctl findmnt docker; do
    if command -v "$tool" >/dev/null 2>&1; then
        pass "tool $tool available"
    else
        fail "required tool $tool is unavailable"
    fi
done

project_python=""
if [[ -n "$release_root" && -x "$release_root/.venv/bin/python" ]]; then
    project_python="$release_root/.venv/bin/python"
    pass "project Python environment available"
else
    fail "project Python environment is unavailable"
fi

if [[ -n "$release_root" && -e "$CONFIG_PATH" && -r "$CONFIG_PATH" \
    && -f "$CONFIG_PATH" && ! -L "$CONFIG_PATH" ]]; then
    if [[ -n "$project_python" ]] \
        && config_result=$("$project_python" "$release_root/scripts/validate-config.py" \
            --host-config "$CONFIG_PATH" 2>/dev/null) \
        && [[ "$config_result" == present ]]; then
        pass "host configuration is trusted and valid"
        config_valid=true
    else
        fail "host configuration validation failed"
    fi
else
    fail "host configuration is missing or unsafe"
fi

if [[ "$config_valid" == true && -n "$release_root" \
    && -x "$release_root/.venv/bin/ansible-playbook" && -x "$(command -v uv 2>/dev/null || true)" ]]; then
    if [[ "$verbose" == true ]]; then
        if (
        cd -- "$release_root/ansible" \
            && ANSIBLE_COLLECTIONS_PATH="$release_root/ansible/collections" \
                HOME_PI_INFRA_VERBOSE="$verbose" \
                uv run --no-sync --project "$release_root" --locked \
                ansible-playbook playbooks/deploy.yaml
        ) 2>&1 | tee -a "$readiness_log"; then
            pass "SSD UUID, Docker and containerd readiness"
        else
            fail "SSD UUID, Docker or containerd readiness check failed; details: $readiness_log"
        fi
    elif (
        cd -- "$release_root/ansible" \
            && ANSIBLE_COLLECTIONS_PATH="$release_root/ansible/collections" \
                HOME_PI_INFRA_VERBOSE="$verbose" \
                uv run --no-sync --project "$release_root" --locked \
                ansible-playbook playbooks/deploy.yaml
    ) >>"$readiness_log" 2>&1; then
        pass "SSD UUID, Docker and containerd readiness"
    else
        fail "SSD UUID, Docker or containerd readiness check failed; details: $readiness_log"
    fi
else
    fail "read-only platform readiness check could not run"
fi

if [[ "$config_valid" == true && -n "$project_python" ]]; then
    if enabled_services=$("$project_python" - "$release_root/config/defaults" "$CONFIG_PATH" <<'PY'
import sys
from pathlib import Path

import yaml

configuration = {}
for path in sorted(Path(sys.argv[1]).glob("*.yaml")):
    configuration.update(yaml.safe_load(path.read_text(encoding="utf-8")) or {})
configuration.update(yaml.safe_load(Path(sys.argv[2]).read_text(encoding="utf-8")) or {})
for key in ("tailscale_enabled", "samba_enabled", "cockpit_enabled", "backup_enabled", "backup_timer_enabled"):
    print(f"{key}={str(configuration.get(key, False)).lower()}")
PY
    ); then
        while IFS='=' read -r service enabled; do
            [[ "$enabled" == true ]] || continue
            case "$service" in
                tailscale_enabled) unit="tailscaled.service" ;;
                samba_enabled) unit="smbd.service" ;;
                cockpit_enabled) unit="cockpit.socket" ;;
                backup_timer_enabled) unit="home-pi-backup.timer" ;;
                backup_enabled) continue ;;
            esac
            if systemctl is-active --quiet "$unit"; then
                pass "enabled optional service $unit is active"
            else
                fail "enabled optional service $unit is not active"
            fi
        done <<< "$enabled_services"
        if grep -qx 'backup_enabled=true' <<< "$enabled_services" \
            && ! grep -qx 'backup_timer_enabled=true' <<< "$enabled_services"; then
            if command -v restic >/dev/null 2>&1; then
                pass "enabled backup tooling available; no backup timer configured"
            else
                fail "backup is enabled but restic is unavailable"
            fi
        fi
    else
        fail "optional service settings could not be read"
    fi
fi

if [[ "$EUID" -ne 0 ]]; then
    sudo chown root:root "$readiness_log" 2>/dev/null || true
    sudo chmod 0600 "$readiness_log" 2>/dev/null || true
fi
if (( failures > 0 )); then
    printf 'Doctor found %d critical issue(s). Log: %s\n' "$failures" "$readiness_log"
    exit 1
fi

printf 'Doctor checks passed. No changes were made. Log: %s\n' "$readiness_log"
