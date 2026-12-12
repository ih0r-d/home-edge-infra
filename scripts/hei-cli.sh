# shellcheck shell=bash

# Command, purpose, selectors, and options shared by help, parsing and completion.
hei_commands() {
    cat <<'COMMANDS'
apply|Apply infrastructure configuration|all docker cockpit tailscale samba backup security|--verbose
doctor|Verify infrastructure health|samba|--verbose
status|Display component status|cockpit tailscale samba backup|--details
logs|View component logs|cockpit backup|--lines
update|Update infrastructure release|VERSION|--verbose
rollback|Activate a verified rollback target|VERSION|--verbose
login|Authenticate integrations|tailscale samba|--username
backup|Manage infrastructure backups|run|
COMMANDS
}

hei_legacy() {
    cat <<'ALIASES'
bootstrap|apply|all|
version|version||
deploy|deploy||
cockpit-status|status|cockpit|
cockpit-listen|status|cockpit|--details
cockpit-logs|logs|cockpit|
tailscale-status|status|tailscale|
tailscale-ip|status|tailscale|--details
tailscale-login|login|tailscale|
samba-status|status|samba|
samba-connections|status|samba|--details
samba-password|login|samba|
samba-check|doctor|samba|
backup-status|status|backup|
backup-schedule|status|backup|--details
backup-logs|logs|backup|
backup-run|backup|run|
ALIASES
}

hei_error() {
    printf '[ERROR] %s\n' "$1" >&2
    exit 2
}

hei_version() {
    printf '%s\n' "${deployment%% *}"
}

hei_root_help() {
    local command description rest
    printf '%s\nDeclarative infrastructure for personal edge servers.\n\n' "$PROJECT_NAME"
    printf 'Version: %s\n\nUsage:\n  %s COMMAND [ARGUMENTS] [OPTIONS]\n\nCommands:\n' "$(hei_version)" "$PROJECT_CLI"
    while IFS='|' read -r command description rest; do
        printf '  %-11s %s\n' "$command" "$description"
    done < <(hei_commands)
    printf '\nOptions:\n  --help      Show help\n  --version   Show version\n\nUse TAB for contextual command completion.\n\nBuilt in Ukraine\n'
}

hei_metadata() {
    local entry
    while IFS= read -r entry; do
        if [[ ${entry%%|*} == "$1" ]]; then
            IFS='|' read -r _ description selectors options <<< "$entry"
            return 0
        fi
    done < <(hei_commands)
    return 1
}

hei_options() {
    case "$1:$2" in
        doctor:samba|status:|login:tailscale|login:|logs:|backup:) ;;
        *) printf '%s\n' "$options" ;;
    esac
}

hei_context_help() {
    local command=$1 option example argument privilege
    printf '%s\n\n' "$description"
    case "$command" in
        update) argument=' VERSION'; example='0.1.7' ;;
        rollback) argument=' VERSION'; example='VERSION' ;;
        doctor) argument=' [samba]'; example='' ;;
        deploy) argument=''; example='' ;;
        *) argument=" {${selectors// /|}}"; example=${selectors%% *} ;;
    esac
    printf 'Usage: %s %s%s [OPTIONS]\n\n' "$PROJECT_CLI" "$command" "$argument"
    for option in $options; do
        case "$option" in
            --verbose) printf '  --verbose       Show native execution diagnostics%s\n' "$([[ "$command" == doctor ]] && printf ' for the complete check' || true)" ;;
            --details) printf '  --details       Show component-specific details\n' ;;
            --lines) printf '  --lines N       Journal lines or all (default: 100)\n' ;;
            --username) printf '  --username USER Samba account (default: home-storage)\n' ;;
        esac
    done
    printf '  --help          Show this help\n\n'
    privilege=''
    case "$command" in
        doctor) printf 'Privileges: root for the complete check; Samba uses caller permissions.\n'; privilege='sudo ' ;;
        status) printf 'Privileges: caller permissions; Samba details require root.\n' ;;
        logs) printf 'Privileges: caller must have access to the system journal.\n' ;;
        *) printf 'Privileges: root.\n'; privilege='sudo ' ;;
    esac
    if [[ "$command" == rollback ]]; then
        printf 'Only explicitly verified, previously installed targets are eligible.\n'
    fi
    printf 'Example: %s%s %s%s\n' "$privilege" "$PROJECT_CLI" "$command" "${example:+ $example}"
}

hei_semver() {
    local pattern='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?(\+[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$'
    local identifier suffix
    local -a identifiers
    [[ "$1" =~ $pattern ]] || return 1
    suffix=${1%%+*}
    if [[ "$suffix" == *-* ]]; then
        IFS=. read -r -a identifiers <<< "${suffix#*-}"
        for identifier in "${identifiers[@]}"; do
            [[ ! "$identifier" =~ ^0[0-9]+$ ]] || return 1
        done
    fi
}

hei_complete() {
    local prefix=${1-} command=${2-} argument=${3-} candidate available path active_version
    shift "$(($# < 3 ? $# : 3))"
    local -a words
    if [[ -z "$command" ]]; then
        if [[ "$prefix" == -* ]]; then
            printf '%s\n' --help --version
        else
            hei_commands | cut -d '|' -f 1
        fi
        return
    fi
    hei_metadata "$command" || return 0
    local previous=${!#}
    if [[ "$argument" == --lines || "$argument" == --username || "$previous" == --lines || "$previous" == --username ]]; then return 0; fi
    if [[ "$argument" == -* ]]; then set -- "$argument" "$@"; argument=''; fi
    if [[ "$prefix" != -* && -z "$argument" ]]; then
        case "$command" in
            update) return 0 ;;
            rollback)
                hei_trusted_path "$release/installer/lifecycle.sh" file || return 0
                # shellcheck source=installer/lifecycle.sh
                source "$release/installer/lifecycle.sh"
                active_version=$(hei_version)
                for path in "$releases"/*; do
                    [[ -d "$path" && ! -L "$path" ]] || continue
                    candidate=${path##*/}
                    hei_semver "$candidate" || continue
                    hei_rollback_target_supported "$active_version" "$candidate" || continue
                    if hei_trusted_path "$path/VERSION" file && hei_trusted_path "$path/.release.sha256" file &&
                        [[ "$(<"$path/VERSION")" == "$candidate" && "$(<"$path/.release.sha256")" =~ ^[0-9a-fA-F]{64}$ ]]; then
                        printf '%s\n' "$candidate"
                    fi
                done
                return 0 ;;
            *) read -r -a words <<< "$selectors"; printf '%s\n' "${words[@]}" ;;
        esac
    fi
    if [[ "$prefix" == -* || -n "$argument" ]]; then
        available=$(hei_options "$command" "$argument")
        for candidate in --help $available; do
            case " $* " in *" $candidate "*) ;; *) printf '%s\n' "$candidate" ;; esac
        done
    fi
}

hei_dispatch() {
    local release=$1 releases=$2
    shift 2
    local command=${1---help} argument='' description='' selectors='' options=''
    local alias name target arg option selector legacy=false verbose=false verbose_seen=false details=false value='' needs_root=false recipe=''
    local -a recipe_args=() invocation=("$@")
    if (($#)); then shift; fi
    case "$command" in
        --help|-h|--list) (($# == 0)) || hei_error 'Unexpected arguments.'; hei_root_help; return ;;
        --version) (($# == 0)) || hei_error 'Unexpected arguments.'; hei_version; return ;;
        __complete) hei_complete "$@"; return ;;
    esac
    while IFS='|' read -r alias name target option; do
        if [[ "$alias" == "$command" ]]; then
            command=$name argument=$target legacy=true
            [[ "$option" != --details ]] || details=true
            break
        fi
    done < <(hei_legacy)
    case "$command" in
        version)
            if (($#)); then hei_error 'Unexpected arguments.'; fi
            printf 'Source version: %s\nActive installed version: %s\n' "$(cat -- "$release/VERSION")" "$(hei_version)"
            if [[ "$deployment" == *' '* ]]; then
                printf 'Snapshot commit: %s\n' "${deployment#* }"
            fi
            return ;;
        deploy) description='Verify platform readiness'; options=--verbose ;;
        *) hei_metadata "$command" || hei_error 'Unknown command. Run hei --help.' ;;
    esac
    if [[ ${1:-} == --help || ${1:-} == -h ]]; then
        (($# == 1)) || hei_error 'Unexpected arguments.'
        hei_context_help "$command"; return
    fi
    if [[ -z "$argument" && $# -gt 0 && ${1:0:1} != - ]]; then
        [[ -n "$1" ]] || hei_error 'Unexpected empty argument.'
        case "$command:$1" in
            doctor:verbose=*|doctor:true|doctor:false|deploy:*) ;;
            *) argument=$1; shift ;;
        esac
    fi
    case "$command" in
        update|rollback)
            [[ -n "$argument" ]] || { hei_context_help "$command"; return 2; }
            hei_semver "$argument" || hei_error 'Invalid release version.' ;;
        deploy) ;;
        *)
            if [[ -z "$argument" ]]; then
                case "$command" in doctor) ;; *) hei_context_help "$command"; return 2 ;; esac
            else
                for selector in $selectors; do
                    [[ "$selector" != "$argument" ]] || break
                done
                [[ "$selector" == "$argument" ]] || hei_error 'Unsupported command argument. Use contextual --help.'
            fi ;;
    esac
    if [[ ${1:-} == --help || ${1:-} == -h ]]; then
        (($# == 1)) || hei_error 'Unexpected arguments.'
        hei_context_help "$command"; return
    fi
    local allowed
    allowed=$(hei_options "$command" "$argument")
    while (($#)); do
        arg=$1; shift
        case "$arg" in
            --verbose|verbose=true|verbose=false|true|false)
                [[ "$verbose_seen" == false && " $allowed " == *' --verbose '* ]] || hei_error 'Unsupported or duplicate option.'
                verbose_seen=true
                case "$arg" in verbose=false|false) verbose=false ;; *) verbose=true ;; esac ;;
            --details)
                [[ "$legacy" == false && " $allowed " == *' --details '* && "$details" == false ]] || hei_error 'Unsupported option for this operation.'
                details=true ;;
            --lines|--username)
                [[ " $allowed " == *" $arg "* && -z "$value" && $# -gt 0 ]] || hei_error 'Unsupported option or missing argument.'
                value=$1; shift
                [[ -n "$value" ]] || hei_error 'Required option value is empty.' ;;
            *)
                if [[ "$legacy" == true && -z "$value" && -n "$arg" && "$arg" != -* && ( "$command" == logs || "$command:$argument" == login:samba ) ]]; then
                    value=$arg
                else
                    hei_error 'Unsupported argument or option. Use contextual --help.'
                fi ;;
        esac
    done
    case "$command:$argument" in
        apply:*) recipe=apply-component; recipe_args=("$argument" "$verbose"); needs_root=true ;;
        doctor:) recipe=doctor; recipe_args=("$verbose"); needs_root=true ;;
        doctor:samba) recipe=samba-check ;;
        deploy:) recipe=deploy; recipe_args=("$verbose"); needs_root=true ;;
        update:*|rollback:*) recipe=$command; recipe_args=("$argument" "$verbose"); needs_root=true ;;
        status:*)
            recipe="$argument-status"
            if [[ "$details" == true ]]; then
                case "$argument" in
                    cockpit) recipe=cockpit-listen ;;
                    tailscale) recipe=tailscale-ip ;;
                    samba) recipe=samba-connections; needs_root=true ;;
                    backup) recipe=backup-schedule ;;
                esac
            fi ;;
        logs:*)
            value=${value:-100}
            [[ "$value" == all || "$value" =~ ^[0-9]{1,10}$ ]] || hei_error 'Log line count must be a non-negative integer or all.'
            recipe="$argument-logs"; recipe_args=("$value") ;;
        login:tailscale) recipe=tailscale-login; needs_root=true ;;
        login:samba)
            value=${value:-home-storage}
            [[ "$value" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.@-]*\$?$ ]] || hei_error 'Invalid Samba username.'
            recipe=samba-password; recipe_args=("$value"); needs_root=true ;;
        backup:run) recipe=backup-run; needs_root=true ;;
        *) hei_error 'Unsupported operation.' ;;
    esac
    if [[ "$needs_root" == true && "$EUID" -ne 0 ]]; then
        printf '[ERROR] This operation requires root privileges.\n\nRun:\n  sudo %s' "$PROJECT_CLI" >&2
        printf ' %q' "${invocation[@]}" >&2
        printf '\n' >&2
        return 1
    fi
    hei_execute "$recipe" ${recipe_args[@]+"${recipe_args[@]}"}
}
