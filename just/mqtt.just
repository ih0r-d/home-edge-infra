
# Display MQTT broker status
[group('mqtt')]
mqtt-status:
    printf '\n{{ cyan }}HOME PI INFRA · MQTT STATUS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    {{ compose_command }} ps --all mosquitto
    printf '%s\n\n' '{{ separator }}'

# Display MQTT broker logs
[group('mqtt')]
mqtt-logs lines="100":
    just services-logs mosquitto {{ quote(lines) }}

# Follow MQTT broker logs
[group('mqtt')]
mqtt-follow:
    just services-follow mosquitto

# Restart MQTT broker
[group('mqtt')]
mqtt-restart:
    just services-restart mosquitto

# Display MQTT broker metrics
[group('mqtt')]
mqtt-metrics:
    printf '\n{{ cyan }}HOME PI INFRA · MQTT METRICS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    {{ compose_command }} exec -T mosquitto sh -ec 'mosquitto_sub -h 127.0.0.1 -p 1883 -u healthcheck -P "$(cat /run/secrets/mqtt_healthcheck_password)" -t "\$SYS/#" -W 5 -v || test "$?" -eq 27'
    printf '%s\n\n' '{{ separator }}'
