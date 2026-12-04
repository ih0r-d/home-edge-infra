
set quiet
set shell := ["bash", "-eu", "-o", "pipefail", "-c"]

ansible_dir := justfile_directory() / "ansible"

# Terminal colors
cyan := '\033[1;36m'
blue := '\033[1;34m'
green := '\033[32m'
red := '\033[31m'
reset := '\033[0m'

separator := "────────────────────────────────────────"

default:
    just --list

# Synchronize project dependencies
[group('setup')]
dependencies:
    printf '\n{{ cyan }}HOME PI INFRA · DEPENDENCIES{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    printf '{{ blue }}→ Synchronizing Python dependencies{{ reset }}\n'
    uv sync --locked
    printf '{{ green }}  ✓ Python dependencies synchronized{{ reset }}\n\n'
    printf '{{ blue }}→ Installing Ansible collections{{ reset }}\n'
    cd "{{ ansible_dir }}" && SSL_CERT_FILE="${SSL_CERT_FILE:-$(uv run --locked python -m certifi)}" uv run --locked ansible-galaxy collection install -r requirements.yaml
    printf '{{ green }}  ✓ Ansible collections installed{{ reset }}\n'
    printf '%s\n\n' '{{ separator }}'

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

# Provision the host
[group('infrastructure')]
bootstrap:
    test "$(uname -s)" = "Linux" || { printf '{{ red }}Bootstrap requires Linux{{ reset }}\n' >&2; exit 1; }
    printf '\n{{ cyan }}HOME PI INFRA · BOOTSTRAP{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ ansible_dir }}" && uv run --locked ansible-playbook playbooks/bootstrap.yaml --ask-become-pass
    printf '{{ green }}✓ Bootstrap completed{{ reset }}\n\n'

# Deploy infrastructure services
[group('infrastructure')]
deploy:
    test "$(uname -s)" = "Linux" || { printf '{{ red }}Deployment requires Linux{{ reset }}\n' >&2; exit 1; }
    printf '\n{{ cyan }}HOME PI INFRA · DEPLOYMENT{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ ansible_dir }}" && uv run --locked ansible-playbook playbooks/deploy.yaml --ask-become-pass
    printf '{{ green }}✓ Deployment completed{{ reset }}\n\n'

# Authenticate Tailscale device
[group('network')]
tailscale-login:
    test "$(uname -s)" = "Linux" || { printf '{{ red }}Tailscale login requires Linux{{ reset }}\n' >&2; exit 1; }
    printf '\n{{ cyan }}HOME PI INFRA · TAILSCALE LOGIN{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    sudo tailscale up --hostname="$(hostname -s)"
    printf '{{ green }}✓ Tailscale authentication completed{{ reset }}\n\n'

# Display Tailscale network status
[group('network')]
tailscale-status:
    printf '\n{{ cyan }}HOME PI INFRA · TAILSCALE STATUS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    tailscale status
    printf '%s\n\n' '{{ separator }}'

# Display Tailscale IP addresses
[group('network')]
tailscale-ip:
    printf '\n{{ cyan }}HOME PI INFRA · TAILSCALE IP{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    tailscale ip
    printf '%s\n\n' '{{ separator }}'

# Configure Samba user password
[group('storage')]
samba-password username="home-storage":
    test "$(uname -s)" = "Linux" || { printf '{{ red }}Samba configuration requires Linux{{ reset }}\n' >&2; exit 1; }
    printf '\n{{ cyan }}HOME PI INFRA · SAMBA PASSWORD{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    sudo smbpasswd -a "{{ username }}"
    printf '{{ green }}✓ Samba password configured{{ reset }}\n\n'

# Display Samba service status
[group('storage')]
samba-status:
    printf '\n{{ cyan }}HOME PI INFRA · SAMBA STATUS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    systemctl status smbd.service --no-pager
    printf '%s\n\n' '{{ separator }}'

# Display active Samba connections
[group('storage')]
samba-connections:
    printf '\n{{ cyan }}HOME PI INFRA · SAMBA CONNECTIONS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    sudo smbstatus
    printf '%s\n\n' '{{ separator }}'

# Validate Samba server configuration
[group('storage')]
samba-check:
    printf '\n{{ cyan }}HOME PI INFRA · SAMBA CONFIGURATION{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    testparm -s
    printf '{{ green }}✓ Samba configuration is valid{{ reset }}\n\n'

# Display Cockpit socket status
[group('administration')]
cockpit-status:
    printf '\n{{ cyan }}HOME PI INFRA · COCKPIT STATUS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    systemctl status cockpit.socket --no-pager
    printf '%s\n\n' '{{ separator }}'

# Display Cockpit service logs
[group('administration')]
cockpit-logs lines="100":
    printf '\n{{ cyan }}HOME PI INFRA · COCKPIT LOGS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    sudo journalctl -u cockpit.socket -u cockpit.service -n "{{ lines }}" --no-pager
    printf '%s\n\n' '{{ separator }}'

# Display Cockpit listening configuration
[group('administration')]
cockpit-listen:
    printf '\n{{ cyan }}HOME PI INFRA · COCKPIT NETWORK{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    systemctl show cockpit.socket --property=Listen --value
    printf '%s\n\n' '{{ separator }}'

# Run infrastructure backup
[group('backup')]
backup-run:
    printf '\n{{ cyan }}HOME PI INFRA · BACKUP{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    sudo systemctl start home-pi-backup.service
    printf '{{ green }}✓ Backup completed{{ reset }}\n\n'

# Display backup service status
[group('backup')]
backup-status:
    printf '\n{{ cyan }}HOME PI INFRA · BACKUP STATUS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    systemctl show home-pi-backup.service \
        --property=ActiveState,SubState,Result,ExecMainStatus
    printf '%s\n\n' '{{ separator }}'

# Display backup schedule
[group('backup')]
backup-schedule:
    printf '\n{{ cyan }}HOME PI INFRA · BACKUP SCHEDULE{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    systemctl list-timers home-pi-backup.timer --all --no-pager
    printf '%s\n\n' '{{ separator }}'

# Display backup logs
[group('backup')]
backup-logs lines="100":
    printf '\n{{ cyan }}HOME PI INFRA · BACKUP LOGS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    sudo journalctl -u home-pi-backup.service -n "{{ lines }}" --no-pager
    printf '%s\n\n' '{{ separator }}'
