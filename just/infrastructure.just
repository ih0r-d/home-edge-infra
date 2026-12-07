
# Provision the host
[group('infrastructure')]
bootstrap:
    test "$(uname -s)" = "Linux" || { printf '{{ red }}Bootstrap requires Linux{{ reset }}\n' >&2; exit 1; }
    printf '\n{{ cyan }}HOME PI INFRA · BOOTSTRAP{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ ansible_dir }}" && uv run --locked ansible-playbook playbooks/bootstrap.yaml --ask-become-pass
    printf '{{ green }}✓ Bootstrap completed{{ reset }}\n\n'

# Verify platform readiness after bootstrap
[group('infrastructure')]
deploy:
    test "$(uname -s)" = "Linux" || { printf '{{ red }}Platform readiness checks require Linux{{ reset }}\n' >&2; exit 1; }
    printf '\n{{ cyan }}HOME PI INFRA · PLATFORM READINESS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ ansible_dir }}" && uv run --locked ansible-playbook playbooks/deploy.yaml --ask-become-pass
    printf '{{ green }}✓ Platform readiness checks passed{{ reset }}\n\n'

# Install and provision a specific infrastructure release
[group('infrastructure')]
update version:
    sudo bash "{{ justfile_directory() }}/scripts/update.sh" update {{ quote(version) }}

# Reuse and provision a previously installed infrastructure release
[group('infrastructure')]
rollback version:
    sudo bash "{{ justfile_directory() }}/scripts/update.sh" rollback {{ quote(version) }}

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
doctor:
    sudo bash "{{ justfile_directory() }}/scripts/doctor.sh" "{{ justfile_directory() }}"
