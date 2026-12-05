
# Display Ansible inventory
[group('validation')]
inventory:
    printf '\n{{ cyan }}HOME PI INFRA · INVENTORY{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ ansible_dir }}" && uv run --locked ansible-inventory --graph
    printf '%s\n\n' '{{ separator }}'

# Display tasks for an infrastructure role
[group('validation')]
tasks role:
    printf '\n{{ cyan }}HOME PI INFRA · ROLE TASKS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ ansible_dir }}" && uv run --locked ansible-playbook playbooks/bootstrap.yaml --tags "{{ role }}" --list-tasks | awk '/TAGS: \[/ && !/play #/ { sub(/^[ \t]+/, ""); sub(/[ \t]+TAGS:.*/, ""); sub(/^[^:]+ : /, ""); printf "  %02d. %s\n", ++n, $0 }'
    printf '%s\n\n' '{{ separator }}'

# Validate Ansible playbook syntax
[group('validation')]
check:
    printf '\n{{ cyan }}HOME PI INFRA · SYNTAX CHECK{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ ansible_dir }}" && uv run --locked ansible-playbook playbooks/bootstrap.yaml --syntax-check
    cd "{{ ansible_dir }}" && uv run --locked ansible-playbook playbooks/deploy.yaml --syntax-check
    printf '{{ green }}✓ Playbook syntax is valid{{ reset }}\n\n'

# Validate YAML files
[group('validation')]
lint-yaml:
    printf '\n{{ cyan }}HOME PI INFRA · YAML LINT{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    uv run --locked yamllint .
    printf '{{ green }}✓ YAML validation passed{{ reset }}\n\n'

# Validate Ansible code
[group('validation')]
lint-ansible:
    printf '\n{{ cyan }}HOME PI INFRA · ANSIBLE LINT{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ ansible_dir }}" && uv run --locked ansible-lint -c ../.ansible-lint
    printf '{{ green }}✓ Ansible validation passed{{ reset }}\n\n'

# Validate modular configuration
[group('validation')]
config-check:
    printf '\n{{ cyan }}HOME PI INFRA · CONFIGURATION VALIDATION{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    uv run --locked python "{{ justfile_directory() }}/scripts/validate-config.py"
    printf '{{ green }}✓ Configuration validation passed{{ reset }}\n\n'

# Run all infrastructure validations
[group('validation')]
validate:
    just check
    just lint-yaml
    just lint-ansible
    just config-check

# Format Ansible YAML files
[group('validation')]
format-ansible:
    printf '\n{{ cyan }}HOME PI INFRA · ANSIBLE FORMAT{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ ansible_dir }}" && uv run --locked ansible-lint -c ../.ansible-lint --fix=none
    printf '%s\n\n' '{{ separator }}'

# Automatically fix Ansible lint violations
[group('validation')]
fix-ansible:
    printf '\n{{ cyan }}HOME PI INFRA · ANSIBLE FIX{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ ansible_dir }}" && uv run --locked ansible-lint -c ../.ansible-lint --fix
    printf '%s\n\n' '{{ separator }}'

# Format project files
[group('validation')]
format:
    just --fmt
    just format-ansible

# Automatically fix and validate project files
[group('validation')]
fix:
    just --fmt
    just fix-ansible
    just validate
