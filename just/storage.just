
# Configure Samba user password
[group('storage')]
samba-password username="home-storage":
    test "$(uname -s)" = "Linux" || { printf '{{ red }}Samba configuration requires Linux{{ reset }}\n' >&2; exit 1; }
    printf '\n{{ cyan }}{{ project_banner }} · SAMBA PASSWORD{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    elevate=(); [[ "$EUID" == 0 ]] || elevate=(sudo); "${elevate[@]}" smbpasswd -a {{ quote(username) }}
    printf '{{ green }}✓ Samba password configured{{ reset }}\n\n'

# Display Samba service status
[group('storage')]
samba-status:
    printf '\n{{ cyan }}{{ project_banner }} · SAMBA STATUS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    systemctl status smbd.service --no-pager
    printf '%s\n\n' '{{ separator }}'

# Display active Samba connections
[group('storage')]
samba-connections:
    printf '\n{{ cyan }}{{ project_banner }} · SAMBA CONNECTIONS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    elevate=(); [[ "$EUID" == 0 ]] || elevate=(sudo); "${elevate[@]}" smbstatus
    printf '%s\n\n' '{{ separator }}'

# Validate Samba server configuration
[group('storage')]
samba-check:
    printf '\n{{ cyan }}{{ project_banner }} · SAMBA CONFIGURATION{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    testparm -s
    printf '{{ green }}✓ Samba configuration is valid{{ reset }}\n\n'
