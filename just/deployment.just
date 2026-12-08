
# Display platform readiness tasks
[group('deployment')]
deploy-tasks role="all":
    printf '\n{{ cyan }}{{ project_banner }} · PLATFORM READINESS TASKS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    cd "{{ ansible_dir }}" && uv run --locked ansible-playbook playbooks/deploy.yaml --tags {{ quote(role) }} --list-tasks | awk '/TAGS: \[/ && !/play #/ { sub(/^[ \t]+/, ""); sub(/[ \t]+TAGS:.*/, ""); sub(/^[^:]+ : /, ""); printf "  %02d. %s\n", ++n, $0 }'
    printf '%s\n\n' '{{ separator }}'
