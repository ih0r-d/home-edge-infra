
# Authenticate Tailscale device
[group('network')]
tailscale-login:
    test "$(uname -s)" = "Linux" || { printf '[FAIL] Tailscale login requires Linux\n' >&2; exit 1; }; \
    [[ "$EUID" == 0 ]] || { printf '[FAIL] Run sudo hei tailscale-login\n' >&2; exit 1; }; \
    printf '%s | Tailscale login\n' '{{ project_name }}'; \
    if tailscale up --hostname="$(hostname -s)"; then printf '[OK] Tailscale is up\n'; \
    else status=$?; printf '[FAIL] Tailscale login failed (exit %d)\n' "$status" >&2; exit "$status"; fi

# Display Tailscale network status
[group('network')]
tailscale-status:
    printf '\n{{ cyan }}{{ project_banner }} · TAILSCALE STATUS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    tailscale status
    printf '%s\n\n' '{{ separator }}'

# Display Tailscale IP addresses
[group('network')]
tailscale-ip:
    printf '\n{{ cyan }}{{ project_banner }} · TAILSCALE IP{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    tailscale ip
    printf '%s\n\n' '{{ separator }}'
