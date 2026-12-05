
# Display Home Assistant status
[group('homeassistant')]
ha-status:
    printf '\n{{ cyan }}HOME PI INFRA · HOME ASSISTANT STATUS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    {{ compose_command }} ps --all homeassistant
    printf '%s\n\n' '{{ separator }}'

# Display Home Assistant logs
[group('homeassistant')]
ha-logs lines="100":
    just services-logs homeassistant {{ quote(lines) }}

# Follow Home Assistant logs
[group('homeassistant')]
ha-follow:
    just services-follow homeassistant

# Restart Home Assistant
[group('homeassistant')]
ha-restart:
    just services-restart homeassistant

# Validate Home Assistant configuration
[group('homeassistant')]
ha-check:
    printf '\n{{ cyan }}HOME PI INFRA · HOME ASSISTANT VALIDATION{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    {{ compose_command }} exec -T homeassistant python3 -m homeassistant --script check_config --config /config
    printf '{{ green }}✓ Home Assistant configuration is valid{{ reset }}\n\n'

# Display Home Assistant version
[group('homeassistant')]
ha-version:
    printf '\n{{ cyan }}HOME PI INFRA · HOME ASSISTANT VERSION{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    {{ compose_command }} exec -T homeassistant python3 -m homeassistant --version
    printf '%s\n\n' '{{ separator }}'
