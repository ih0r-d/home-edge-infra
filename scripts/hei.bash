# Managed by Home Edge Infra
_hei_complete() {
    local start=1 current candidate
    COMPREPLY=()
    if [[ ${COMP_WORDS[0]##*/} == sudo ]]; then
        while ((start < COMP_CWORD)) && [[ ${COMP_WORDS[start]##*/} != hei ]]; do
            start=$((start + 1))
        done
        [[ ${COMP_WORDS[start]##*/} == hei ]] || return 0
        start=$((start + 1))
    fi
    [[ -r /opt/home-edge-infra/current/scripts/hei-cli.sh ]] || return 0
    current=${COMP_WORDS[COMP_CWORD]}
    local -a context=("${COMP_WORDS[@]:start:COMP_CWORD-start}")
    while IFS= read -r candidate; do
        [[ "$candidate" == "$current"* ]] && COMPREPLY+=("$candidate")
    done < <(command /usr/local/bin/hei __complete "$current" "${context[@]}")
}
complete -F _hei_complete hei
