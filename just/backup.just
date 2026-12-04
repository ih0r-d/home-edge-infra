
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
