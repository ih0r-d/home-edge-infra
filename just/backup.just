backup_unit := shell("source \"$1/scripts/project.sh\"; if [[ -L \"$PROJECT_CONFIG_ROOT\" ]]; then printf home-pi-backup; else printf %s \"$PROJECT_BACKUP_UNIT\"; fi", justfile_directory())

# Run infrastructure backup
[group('backup')]
backup-run:
    printf '\n{{ cyan }}{{ project_banner }} · BACKUP{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    elevate=(); [[ "$EUID" == 0 ]] || elevate=(sudo); "${elevate[@]}" systemctl start "{{ backup_unit }}.service"
    printf '{{ green }}✓ Backup completed{{ reset }}\n\n'

# Display backup service status
[group('backup')]
backup-status:
    printf '\n{{ cyan }}{{ project_banner }} · BACKUP STATUS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    systemctl show "{{ backup_unit }}.service" \
        --property=ActiveState,SubState,Result,ExecMainStatus
    printf '%s\n\n' '{{ separator }}'

# Display backup schedule
[group('backup')]
backup-schedule:
    printf '\n{{ cyan }}{{ project_banner }} · BACKUP SCHEDULE{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    systemctl list-timers "{{ backup_unit }}.timer" --all --no-pager
    printf '%s\n\n' '{{ separator }}'

# Display backup logs
[group('backup')]
backup-logs lines="100":
    printf '\n{{ cyan }}{{ project_banner }} · BACKUP LOGS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    elevate=(); if [[ -z "${HOME_EDGE_INFRA_CLI:-}" && "$EUID" != 0 ]]; then elevate=(sudo); fi; "${elevate[@]}" journalctl -u "{{ backup_unit }}.service" -n {{ quote(lines) }} --no-pager
    printf '%s\n\n' '{{ separator }}'
