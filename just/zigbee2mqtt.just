
# Display Zigbee2MQTT status
[group('zigbee2mqtt')]
zigbee-status:
    printf '\n{{ cyan }}HOME PI INFRA · ZIGBEE2MQTT STATUS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    {{ compose_command }} --profile zigbee ps --all zigbee2mqtt
    printf '%s\n\n' '{{ separator }}'

# Display Zigbee2MQTT logs
[group('zigbee2mqtt')]
zigbee-logs lines="100":
    printf '\n{{ cyan }}HOME PI INFRA · ZIGBEE2MQTT LOGS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    {{ compose_command }} --profile zigbee logs --tail {{ quote(lines) }} zigbee2mqtt
    printf '%s\n\n' '{{ separator }}'

# Follow Zigbee2MQTT logs
[group('zigbee2mqtt')]
zigbee-follow:
    {{ compose_command }} --profile zigbee logs --follow --tail 100 zigbee2mqtt

# Restart Zigbee2MQTT
[group('zigbee2mqtt')]
zigbee-restart:
    test "$(uname -s)" = "Linux" || { printf '{{ red }}Zigbee2MQTT restart requires Linux{{ reset }}\n' >&2; exit 1; }
    {{ compose_command }} --profile zigbee restart zigbee2mqtt

# Display available serial devices
[group('zigbee2mqtt')]
zigbee-devices:
    test "$(uname -s)" = "Linux" || { printf '{{ red }}Serial device detection requires Linux{{ reset }}\n' >&2; exit 1; }
    printf '\n{{ cyan }}HOME PI INFRA · ZIGBEE DEVICES{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    if test -d /dev/serial/by-id; then ls -l /dev/serial/by-id/; else printf 'No persistent serial devices found.\n'; fi
    printf '%s\n\n' '{{ separator }}'
