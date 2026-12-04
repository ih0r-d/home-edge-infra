set quiet := true
set shell := ["bash", "-eu", "-o", "pipefail", "-c"]

ansible_dir := justfile_directory() / "ansible"

default:
    @just --list

# Synchronize project dependencies
[group('setup')]
dependencies:
    uv sync --locked
    cd "{{ ansible_dir }}" && SSL_CERT_FILE="${SSL_CERT_FILE:-$(uv run --locked python -m certifi)}" uv run --locked ansible-galaxy collection install -r requirements.yaml
# Display Ansible inventory
[group('validation')]
inventory:
    cd "{{ ansible_dir }}" && uv run --locked ansible-inventory --graph

# Validate Ansible playbooks
[group('validation')]
check:
    cd "{{ ansible_dir }}" && uv run --locked ansible-playbook playbooks/bootstrap.yaml --syntax-check
    cd "{{ ansible_dir }}" && uv run --locked ansible-playbook playbooks/deploy.yaml --syntax-check

# Validate YAML files
[group('validation')]
lint-yaml:
    uv run --locked yamllint .

# Validate Ansible configuration
[group('validation')]
lint-ansible:
    cd "{{ ansible_dir }}" && uv run --locked ansible-lint -c ../.ansible-lint

# Run all validation tasks
[group('validation')]
validate: check lint-yaml lint-ansible

# Provision the host
[group('infrastructure')]
bootstrap:
    @test "$(uname -s)" = "Linux" || { echo "Bootstrap requires Linux"; exit 1; }
    cd "{{ ansible_dir }}" && uv run --locked ansible-playbook playbooks/bootstrap.yaml --ask-become-pass

# Deploy infrastructure services
[group('infrastructure')]
deploy:
    @test "$(uname -s)" = "Linux" || { echo "Deployment requires Linux"; exit 1; }
    cd "{{ ansible_dir }}" && uv run --locked ansible-playbook playbooks/deploy.yaml --ask-become-pass
