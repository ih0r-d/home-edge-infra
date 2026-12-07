
export ANSIBLE_COLLECTIONS_PATH := env_var_or_default("ANSIBLE_COLLECTIONS_PATH", justfile_directory() / "ansible" / "collections")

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
