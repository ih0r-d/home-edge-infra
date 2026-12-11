#!/usr/bin/env bash
set -euo pipefail

coverage=$1
expected_os=$2
expected_version=$3
expected_arch=$4

case "$expected_arch" in
    amd64) expected_machine=x86_64 ;;
    arm64) expected_machine=aarch64 ;;
    *) printf 'Unknown expected architecture: %s\n' "$expected_arch" >&2; exit 1 ;;
esac

# shellcheck disable=SC1091
. /etc/os-release
actual_machine=$(uname -m)
actual_arch=$(dpkg --print-architecture)
printf 'Coverage: %s\n' "$coverage"
printf 'Actual environment: OS=%s version=%s kernel=%s packages=%s\n' \
    "${ID:-unknown}" "${VERSION_ID:-unknown}" "$actual_machine" "$actual_arch"

if [[ "${ID:-}" != "$expected_os" || "${VERSION_ID:-}" != "$expected_version" ||
      "$actual_machine" != "$expected_machine" || "$actual_arch" != "$expected_arch" ]]; then
    printf 'Expected environment: OS=%s version=%s kernel=%s packages=%s\n' \
        "$expected_os" "$expected_version" "$expected_machine" "$expected_arch" >&2
    exit 1
fi
