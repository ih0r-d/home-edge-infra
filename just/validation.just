# Display Ansible inventory
[group('validation')]
inventory:
    printf '\n{{ cyan }}{{ project_banner }} · INVENTORY{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ ansible_dir }}" && uv run --locked ansible-inventory --graph
    printf '%s\n\n' '{{ separator }}'

# Display tasks for an infrastructure role
[group('validation')]
tasks role:
    printf '\n{{ cyan }}{{ project_banner }} · ROLE TASKS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ ansible_dir }}" && uv run --locked ansible-playbook playbooks/bootstrap.yaml --tags "{{ role }}" --list-tasks | awk '/TAGS: \[/ && !/play #/ { sub(/^[ \t]+/, ""); sub(/[ \t]+TAGS:.*/, ""); sub(/^[^:]+ : /, ""); printf "  %02d. %s\n", ++n, $0 }'
    printf '%s\n\n' '{{ separator }}'

# Validate Ansible playbook syntax
[group('validation')]
check:
    printf '\n{{ cyan }}{{ project_banner }} · SYNTAX CHECK{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ ansible_dir }}" && uv run --locked ansible-playbook playbooks/bootstrap.yaml --syntax-check
    cd "{{ ansible_dir }}" && uv run --locked ansible-playbook playbooks/deploy.yaml --syntax-check
    printf '{{ green }}✓ Playbook syntax is valid{{ reset }}\n\n'

# Validate active implementation YAML
[group('validation')]
lint-yaml:
    printf '\n{{ cyan }}{{ project_banner }} · YAML LINT{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    uv run --locked yamllint --strict -c .yamllint.yaml ansible config tests/fixtures .github .ansible-lint .yamllint.yaml .sops.yaml
    printf '{{ green }}✓ YAML validation passed{{ reset }}\n\n'

# Report historical audit YAML diagnostics separately
[group('audit')]
lint-audit-yaml:
    printf '\n{{ cyan }}{{ project_banner }} · HISTORICAL AUDIT YAML LINT{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    uv run --locked yamllint --strict -c .yamllint.yaml docs/audit

# Validate Ansible code
[group('validation')]
lint-ansible:
    printf '\n{{ cyan }}{{ project_banner }} · ANSIBLE LINT{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ ansible_dir }}" && uv run --locked ansible-lint --offline -c ../.ansible-lint
    printf '{{ green }}✓ Ansible validation passed{{ reset }}\n\n'

# Validate modular configuration
[group('validation')]
config-check:
    printf '\n{{ cyan }}{{ project_banner }} · CONFIGURATION VALIDATION{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    uv run --locked python "{{ justfile_directory() }}/scripts/validate-config.py"
    printf '{{ green }}✓ Configuration validation passed{{ reset }}\n\n'

# Run all infrastructure validations
[group('validation')]
test:
    uv run --locked python -m unittest discover -s tests -v

# Run all infrastructure validations and isolated CLI regressions
[group('validation')]
validate:
    just test
    just check
    just lint-yaml
    just lint-ansible
    just config-check

# Normalize YAML formatting
[group('validation')]
format-yaml:
    printf '\n{{ cyan }}{{ project_banner }} · YAML FORMAT{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ justfile_directory() }}" && uv run --locked python scripts/format-yaml.py
    printf '{{ green }}✓ YAML formatting completed{{ reset }}\n\n'

# Format Ansible YAML files
[group('validation')]
format-ansible:
    just format-yaml
    printf '\n{{ cyan }}{{ project_banner }} · ANSIBLE FORMAT{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ ansible_dir }}" && uv run --locked ansible-lint -c ../.ansible-lint --fix=none
    printf '{{ green }}✓ Ansible formatting completed{{ reset }}\n\n'

# Automatically fix Ansible lint violations
[group('validation')]
fix-ansible:
    just format-yaml
    printf '\n{{ cyan }}{{ project_banner }} · ANSIBLE FIX{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ ansible_dir }}" && uv run --locked ansible-lint -c ../.ansible-lint --fix
    printf '{{ green }}✓ Ansible automatic fixes completed{{ reset }}\n\n'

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
