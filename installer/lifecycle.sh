# shellcheck shell=bash

hei_rollback_target_supported() {
    # Each release lists only verified source and target pairs.
    case "$1:$2" in
        *) return 1 ;;
    esac
}

hei_version_precedes() {
    local left=${1%%+*} right=${2%%+*} a b index
    local LC_ALL=C
    local -a left_parts right_parts
    IFS=. read -r -a left_parts <<<"${left%%-*}"
    IFS=. read -r -a right_parts <<<"${right%%-*}"
    for index in 0 1 2; do
        a=${left_parts[index]}
        b=${right_parts[index]}
        [[ "$a" == "$b" ]] && continue
        (( ${#a} < ${#b} )) || { (( ${#a} == ${#b} )) && [[ "$a" < "$b" ]]; }
        return "$?"
    done
    [[ "$left" == *-* ]] || return 1
    [[ "$right" == *-* ]] || return 0
    IFS=. read -r -a left_parts <<<"${left#*-}"
    IFS=. read -r -a right_parts <<<"${right#*-}"
    for index in "${!left_parts[@]}"; do
        a=${left_parts[index]}
        b=${right_parts[index]:-}
        [[ -n "$b" ]] || return 1
        [[ "$a" == "$b" ]] && continue
        if [[ "$a" =~ ^[0-9]+$ ]]; then
            [[ ! "$b" =~ ^[0-9]+$ ]] || (( ${#a} < ${#b} )) ||
                { (( ${#a} == ${#b} )) && [[ "$a" < "$b" ]]; }
        else
            [[ ! "$b" =~ ^[0-9]+$ && "$a" < "$b" ]]
        fi
        return "$?"
    done
    (( ${#left_parts[@]} < ${#right_parts[@]} ))
}
