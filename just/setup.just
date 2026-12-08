
export ANSIBLE_COLLECTIONS_PATH := env_var_or_default("ANSIBLE_COLLECTIONS_PATH", justfile_directory() / "ansible" / "collections")

# Synchronize project dependencies
[group('setup')]
dependencies verbose="false":
    export ANSIBLE_COLLECTIONS_PATH="{{ justfile_directory() }}/ansible/collections"; \
    if [[ -n "${HOME_EDGE_INFRA_PARENT_LOG:-}" ]]; then \
        uv sync --locked; \
        cd ansible; \
        SSL_CERT_FILE="${SSL_CERT_FILE:-$(uv run --no-sync --locked python -m certifi)}" uv run --no-sync --locked ansible-galaxy collection install -r requirements.yaml; \
    else \
        "{{ runner }}" dependencies {{ quote(verbose) }} "{{ justfile_directory() }}" --plan Python,Collections --run Python -- uv sync --locked --run Collections -- bash -c 'cd ansible && SSL_CERT_FILE="${SSL_CERT_FILE:-$(uv run --no-sync --locked python -m certifi)}" uv run --no-sync --locked ansible-galaxy collection install -r requirements.yaml'; \
    fi
