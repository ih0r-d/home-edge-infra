
export ANSIBLE_COLLECTIONS_PATH := env_var_or_default("ANSIBLE_COLLECTIONS_PATH", justfile_directory() / "ansible" / "collections")

# Synchronize project dependencies
[group('setup')]
dependencies verbose="false":
    "{{ runner }}" dependencies "{{ verbose }}" "{{ justfile_directory() }}" --plan Python,Collections --run Python -- uv sync --locked --run Collections -- bash -c 'cd ansible && SSL_CERT_FILE="${SSL_CERT_FILE:-$(uv run --locked python -m certifi)}" uv run --locked ansible-galaxy collection install -r requirements.yaml'
