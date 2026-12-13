
# Provision the host
[group('infrastructure')]
bootstrap verbose="false":
    become_prompt=(); if [[ -z "${HOME_EDGE_INFRA_CLI:-}" && "$EUID" != 0 ]]; then become_prompt=(--ask-become-pass); fi; \
    "{{ runner }}" bootstrap {{ quote(verbose) }} "{{ ansible_dir }}" --plan Bootstrap --run Bootstrap -- uv run --no-sync --locked ansible-playbook playbooks/bootstrap.yaml ${become_prompt[@]+"${become_prompt[@]}"}

# Verify platform readiness after bootstrap
[group('infrastructure')]
deploy verbose="false":
    become_prompt=(); if [[ -z "${HOME_EDGE_INFRA_CLI:-}" && "$EUID" != 0 ]]; then become_prompt=(--ask-become-pass); fi; \
    "{{ runner }}" deploy {{ quote(verbose) }} "{{ ansible_dir }}" --plan Readiness --run Readiness -- uv run --no-sync --locked ansible-playbook playbooks/deploy.yaml ${become_prompt[@]+"${become_prompt[@]}"}

# Install and provision a specific infrastructure release
[group('infrastructure')]
update version verbose="false":
    exec bash "{{ justfile_directory() }}/scripts/update.sh" update {{ quote(version) }} {{ quote(verbose) }}

# Reuse and provision a previously installed infrastructure release
[group('infrastructure')]
rollback version verbose="false":
    exec bash "{{ justfile_directory() }}/scripts/update.sh" rollback {{ quote(version) }} {{ quote(verbose) }}

# Display source and active installed versions
[group('infrastructure')]
version:
    @source_root="{{ justfile_directory() }}"; \
    source "$source_root/scripts/project.sh"; \
    source_version=$(cat "$source_root/VERSION" 2>/dev/null || printf 'unknown'); \
    printf 'Source version: %s\n' "$source_version"; \
    if [[ -L "$PROJECT_CURRENT_LINK" ]]; then \
        active_root=$(readlink -f -- "$PROJECT_CURRENT_LINK") || active_root=''; \
        case "$active_root" in \
            "$(readlink -f -- "$PROJECT_RELEASES_ROOT")"/*) \
                if [[ -d "$active_root" && -f "$active_root/VERSION" ]]; then \
                    active_identity=$(hei_deployment_identity "$active_root") || { \
                        printf '[ERROR] The active release has invalid or unsafe deployment metadata.\n' >&2; exit 1; }; \
                    printf 'Active installed version: %s\n' "$active_identity"; \
                else \
                    printf 'Active installed version: invalid current release\n'; \
                fi ;; \
            *) printf 'Active installed version: invalid current release\n' ;; \
        esac; \
    else \
        printf 'Active installed version: not installed\n'; \
    fi

# Run read-only infrastructure diagnostics
[group('infrastructure')]
doctor verbose="false":
    "{{ runner }}" doctor {{ quote(verbose) }} "{{ justfile_directory() }}" --plan Diagnostics --run Diagnostics -- \
      bash "{{ justfile_directory() }}/scripts/doctor.sh" "{{ justfile_directory() }}" {{ quote(verbose) }}

# Apply a fixed component from the installed operator interface.
[private]
apply-component component verbose="false":
    #!/usr/bin/env bash
    set -euo pipefail
    component={{ quote(component) }}
    verbose={{ quote(verbose) }}
    export UV_NO_PYTHON_DOWNLOADS=1
    provision=(uv run --no-sync --locked ansible-playbook playbooks/bootstrap.yaml)
    readiness=(uv run --no-sync --locked ansible-playbook playbooks/deploy.yaml)
    case "$component" in
        all)
            exec "{{ runner }}" apply-all "$verbose" "{{ ansible_dir }}" --plan Bootstrap,Readiness --lifecycle \
                --run Bootstrap -- "${provision[@]}" --run Readiness -- "${readiness[@]}" ;;
        docker|cockpit|tailscale|samba|backup|security)
            exec "{{ runner }}" "apply-$component" "$verbose" "{{ ansible_dir }}" --plan Bootstrap --lifecycle \
                --run Bootstrap -- "${provision[@]}" --tags "$component" ;;
        *) printf '[ERROR] Unsupported component.\n' >&2; exit 2 ;;
    esac
