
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
