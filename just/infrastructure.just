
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
