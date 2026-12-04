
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
