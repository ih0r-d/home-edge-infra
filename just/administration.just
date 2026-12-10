
# Display Cockpit socket status
[group('administration')]
cockpit-status:
    printf '\n{{ cyan }}{{ project_banner }} · COCKPIT STATUS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    systemctl status cockpit.socket --no-pager
    printf '%s\n\n' '{{ separator }}'

# Display Cockpit service logs
[group('administration')]
cockpit-logs lines="100":
    printf '\n{{ cyan }}{{ project_banner }} · COCKPIT LOGS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    elevate=(); if [[ -z "${HOME_EDGE_INFRA_CLI:-}" && "$EUID" != 0 ]]; then elevate=(sudo); fi; "${elevate[@]}" journalctl -u cockpit.socket -u cockpit.service -n {{ quote(lines) }} --no-pager
    printf '%s\n\n' '{{ separator }}'

# Display Cockpit listening configuration
[group('administration')]
cockpit-listen:
    printf '\n{{ cyan }}{{ project_banner }} · COCKPIT NETWORK{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    systemctl show cockpit.socket --property=Listen --value
    printf '%s\n\n' '{{ separator }}'
