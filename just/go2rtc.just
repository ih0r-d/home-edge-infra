
# Display go2rtc status
[group('cameras')]
go2rtc-status:
    printf '\n{{ cyan }}HOME PI INFRA · GO2RTC STATUS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    {{ compose_command }} --profile cameras ps --all go2rtc
    printf '%s\n\n' '{{ separator }}'

# Display go2rtc logs
[group('cameras')]
go2rtc-logs lines="100":
    printf '\n{{ cyan }}HOME PI INFRA · GO2RTC LOGS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    {{ compose_command }} --profile cameras logs --tail {{ quote(lines) }} go2rtc
    printf '%s\n\n' '{{ separator }}'

# Follow go2rtc logs
[group('cameras')]
go2rtc-follow:
    {{ compose_command }} --profile cameras logs --follow --tail 100 go2rtc

# Restart go2rtc
[group('cameras')]
go2rtc-restart:
    test "$(uname -s)" = "Linux" || { printf '{{ red }}go2rtc restart requires Linux{{ reset }}\n' >&2; exit 1; }
    {{ compose_command }} --profile cameras restart go2rtc

# Display configured camera stream names
[group('cameras')]
go2rtc-streams:
    printf '\n{{ cyan }}HOME PI INFRA · GO2RTC STREAMS{{ reset }}\n'
    printf '%s\n' '{{ separator }}'
    curl --fail --silent --show-error http://127.0.0.1:1984/api/streams | jq 'keys'
    printf '%s\n\n' '{{ separator }}'
