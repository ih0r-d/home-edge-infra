
# Provision the host
[group('infrastructure')]
bootstrap verbose="false":
    become_prompt=(); [[ "$(id -u)" == 0 ]] || become_prompt=(--ask-become-pass); \
    "{{ runner }}" bootstrap "{{ verbose }}" "{{ ansible_dir }}" --plan Bootstrap --run Bootstrap -- uv run --locked ansible-playbook playbooks/bootstrap.yaml "${become_prompt[@]}"

# Verify platform readiness after bootstrap
[group('infrastructure')]
deploy verbose="false":
    become_prompt=(); [[ "$(id -u)" == 0 ]] || become_prompt=(--ask-become-pass); \
    "{{ runner }}" deploy "{{ verbose }}" "{{ ansible_dir }}" --plan Readiness --run Readiness -- uv run --locked ansible-playbook playbooks/deploy.yaml "${become_prompt[@]}"

# Install and provision a specific infrastructure release
[group('infrastructure')]
update version verbose="false":
    sudo bash "{{ justfile_directory() }}/scripts/update.sh" update {{ quote(version) }} {{ quote(verbose) }}

# Reuse and provision a previously installed infrastructure release
[group('infrastructure')]
rollback version verbose="false":
    sudo bash "{{ justfile_directory() }}/scripts/update.sh" rollback {{ quote(version) }} {{ quote(verbose) }}

# Display source and active installed versions
[group('infrastructure')]
version:
    @source_root="{{ justfile_directory() }}"; \
    source_version=$(cat "$source_root/VERSION" 2>/dev/null || printf 'unknown'); \
    printf 'Source version: %s\n' "$source_version"; \
    if [[ -L /opt/home-pi-infra/current ]]; then \
        active_root=$(readlink -f -- /opt/home-pi-infra/current) || active_root=''; \
        case "$active_root" in \
            /opt/home-pi-infra/releases/*) \
                if [[ -d "$active_root" && -f "$active_root/VERSION" ]]; then \
                    printf 'Active installed version: %s\n' "$(cat "$active_root/VERSION")"; \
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
    sudo bash "{{ justfile_directory() }}/scripts/doctor.sh" "{{ justfile_directory() }}" "{{ verbose }}"
