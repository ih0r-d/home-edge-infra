#!/usr/bin/env bash

set -uo pipefail
umask 077

# shellcheck source=scripts/project.sh
source "${BASH_SOURCE[0]%/*}/project.sh"

failures=0

if [[ "$EUID" != 0 ]]; then
    printf '[ERROR] Complete diagnostics require root privileges. Run sudo hei doctor.\n' >&2
    exit 1
fi

pass() {
    if [[ "$verbose" == true ]]; then printf '[OK] %s\n' "$1"; fi
    printf 'PASS %s\n' "$1" >>"${HOME_EDGE_INFRA_LOG_PATH:?Run doctor using the Just recipe}"
}

warn() {
    printf '[WARN] %s\n' "$1"
}

fail() {
    printf '[FAIL] %s\n' "$1"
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
source_root=$(cd -- "$source_root" 2>/dev/null && pwd -P) || source_root=""
release_root=""
config_valid=false

if [[ -L "$PROJECT_CURRENT_LINK" ]]; then
    active_root=$(readlink -f -- "$PROJECT_CURRENT_LINK" 2>/dev/null || true)
    release_parent=$(readlink -f -- "$PROJECT_RELEASES_ROOT" 2>/dev/null || true)
    if [[ -n "$active_root" && -n "$release_parent" && "$active_root" == "$release_parent/"* && -d "$active_root" \
        && -f "$active_root/VERSION" && ! -L "$active_root/VERSION" ]]; then
        if active_identity=$(hei_deployment_identity "$active_root"); then
            release_root=$active_root
            printf '[OK] Active release: %s\n' "$active_identity"
        else
            fail "the active release has invalid or unsafe deployment metadata"
        fi
    else
        fail "active release pointer is invalid"
    fi
elif [[ -e "$PROJECT_CURRENT_LINK" ]]; then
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

before=$failures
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

if (( failures == before )); then printf '[OK] System and dependencies\n'; fi

if [[ -n "$project_python" ]]; then
    if config_result=$("$project_python" "$release_root/scripts/validate-config.py" \
        --resolve-host-config "$PROJECT_CONFIG_PATH"); then
        if [[ "$config_result" == absent ]]; then
            fail "host configuration is missing"
        elif [[ "$config_result" != /* ]]; then
            fail "host configuration validator returned an invalid path"
        else
            printf '[OK] Configuration\n'
            config_valid=true
        fi
    else
        fail "host configuration validation failed"
    fi
else
    fail "host configuration could not be checked without the installed Python environment"
fi

if [[ "$config_valid" == true && -n "$release_root" \
    && -x "$release_root/.venv/bin/ansible-playbook" ]]; then
    if (
        cd -- "$release_root/ansible" &&
            ANSIBLE_COLLECTIONS_PATH="$release_root/ansible/collections" \
                "$release_root/.venv/bin/ansible-playbook" playbooks/deploy.yaml
    ); then
        printf '[OK] SSD and container runtime\n'
    else
        fail "SSD, Docker or containerd readiness check failed"
    fi
else
    fail "read-only platform readiness check could not run"
fi

before=$failures
if [[ "$config_valid" == true && -n "$project_python" ]]; then
    if enabled_services=$("$project_python" - "$release_root/config/defaults" "$config_result" <<'PY'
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
            if [[ "$enabled" != true ]]; then
                printf '[SKIP] %s disabled in configuration\n' "${service%_enabled}"
                continue
            fi
            if [[ "$service" == backup_timer_enabled ]] && ! grep -qx 'backup_enabled=true' <<< "$enabled_services"; then
                printf '[SKIP] backup_timer inapplicable while backup is disabled\n'
                continue
            fi
            case "$service" in
                tailscale_enabled) unit="tailscaled.service" ;;
                samba_enabled) unit="smbd.service" ;;
                cockpit_enabled) unit="cockpit.socket" ;;
                backup_timer_enabled)
                    if [[ -L "$PROJECT_CONFIG_ROOT" ]]; then unit="home-pi-backup.timer"
                    else unit="$PROJECT_BACKUP_UNIT.timer"; fi ;;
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

if [[ "$config_valid" == true ]] && (( failures == before )); then
    printf '[OK] Enabled services\n'
fi
if (( failures > 0 )); then
    printf '[FAIL] Doctor found %d critical issue(s).\n' "$failures"
    exit 1
fi
