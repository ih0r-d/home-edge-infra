
# Display Ansible inventory
[group('validation')]
inventory:
    printf '\n{{ cyan }}HOME PI INFRA · INVENTORY{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ ansible_dir }}" && uv run --locked ansible-inventory --graph
    printf '%s\n\n' '{{ separator }}'

# List provisioning tasks by role
[group('validation')]
tasks role:
    printf '\n{{ cyan }}HOME PI INFRA · {{ uppercase(role) }}{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ ansible_dir }}" && uv run --locked ansible-playbook \
        playbooks/bootstrap.yaml \
        --tags "{{ role }}" \
        --list-tasks | awk '/TAGS: \[/ && !/play #/ { sub(/^[ \t]+/, ""); sub(/[ \t]+TAGS:.*/, ""); sub(/^[^:]+ : /, ""); printf "  %02d. %s\n", ++n, $0 }'
    printf '%s\n\n' '{{ separator }}'

# Validate Ansible playbooks
[group('validation')]
check:
    printf '{{ blue }}→ Checking Ansible syntax{{ reset }}\n'
    cd "{{ ansible_dir }}" && uv run --locked ansible-playbook playbooks/bootstrap.yaml --syntax-check
    printf '{{ green }}  ✓ Bootstrap playbook{{ reset }}\n'
    cd "{{ ansible_dir }}" && uv run --locked ansible-playbook playbooks/deploy.yaml --syntax-check
    printf '{{ green }}  ✓ Deploy playbook{{ reset }}\n\n'

# Validate YAML files
[group('validation')]
lint-yaml:
    printf '{{ blue }}→ Checking YAML{{ reset }}\n'
    uv run --locked yamllint .
    printf '{{ green }}  ✓ YAML validation passed{{ reset }}\n\n'

# Validate Ansible configuration
[group('validation')]
lint-ansible:
    printf '{{ blue }}→ Checking Ansible quality{{ reset }}\n'
    cd "{{ ansible_dir }}" && uv run --locked ansible-lint -c ../.ansible-lint
    printf '{{ green }}  ✓ Ansible production profile passed{{ reset }}\n\n'

# Run all validation tasks
[group('validation')]
validate:
    printf '\n{{ cyan }}HOME PI INFRA · VALIDATION{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    just check
    just lint-yaml
    just lint-ansible
    printf '%s\n' '{{ separator }}'
    printf '{{ green }}✓ All validation checks passed{{ reset }}\n\n'
