compose_command := 'docker compose --project-directory "' + services_dir + '" --file "' + services_dir + '/docker-compose.yaml"'

# Validate Docker Compose configuration
[group('services')]
services-check:
    printf '\n{{ cyan }}HOME PI INFRA · COMPOSE VALIDATION{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    {{ compose_command }} config --quiet
    printf '{{ green }}✓ Compose configuration is valid{{ reset }}\n\n'

# Display available services
[group('services')]
services-list:
    printf '\n{{ cyan }}HOME PI INFRA · SERVICES{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    {{ compose_command }} --profile "*" config --services
    printf '%s\n\n' '{{ separator }}'

# Display service status
[group('services')]
services-status:
    printf '\n{{ cyan }}HOME PI INFRA · SERVICE STATUS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    {{ compose_command }} ps --all
    printf '%s\n\n' '{{ separator }}'

# Display service logs
[group('services')]
services-logs service lines="100":
    printf '\n{{ cyan }}HOME PI INFRA · SERVICE LOGS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    {{ compose_command }} logs --tail {{ quote(lines) }} -- {{ quote(service) }}
    printf '%s\n\n' '{{ separator }}'

# Follow service logs
[group('services')]
services-follow service:
    printf '\n{{ cyan }}HOME PI INFRA · LIVE SERVICE LOGS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    {{ compose_command }} logs --follow --tail 100 -- {{ quote(service) }}

# Restart a service
[group('services')]
services-restart service:
    test "$(uname -s)" = "Linux" || { printf '{{ red }}Service management requires Linux{{ reset }}\n' >&2; exit 1; }
    printf '\n{{ cyan }}HOME PI INFRA · SERVICE RESTART{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    {{ compose_command }} restart -- {{ quote(service) }}
    printf '{{ green }}✓ Service restarted{{ reset }}\n\n'

# Display container resource usage
[group('services')]
services-stats:
    printf '\n{{ cyan }}HOME PI INFRA · RESOURCE USAGE{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    {{ compose_command }} stats --no-stream
    printf '%s\n\n' '{{ separator }}'
