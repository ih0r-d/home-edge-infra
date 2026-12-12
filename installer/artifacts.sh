# shellcheck shell=bash

stage_release_artifacts() {
    local source_version archive_digest candidate_commit status
    if [[ "$reuse_installed_release" == true ]]; then
        disabled_stages+=("Release download" "Release extraction")
        completed_stages+=("Release integrity")
        return
    fi

    if [[ -z "$payload" ]]; then
        prepare_archive_workspace
        run_compact "$release_input_stage" fetch_archive
        run_compact "Release integrity" verify_archive
        mark_stage_complete "Release extraction"
    else
        mark_stage_complete "$release_input_stage"
        mark_stage_complete "Release integrity"
        mark_stage_complete "Release extraction"
    fi

    # Stage beside the final release so publishing remains atomic across filesystems.
    staging_directory=$(mktemp -d "$RELEASES_ROOT/.staging-${version}.XXXXXX")
    cp -a -- "$payload/." "$staging_directory"
    source_version=$(cat -- "$staging_directory/VERSION") || fail "release archive lacks VERSION"
    if [[ -n "$snapshot_target" ]]; then
        candidate_commit=$(hei_snapshot_commit "$staging_directory" "$version" "$active_commit") || {
            status=$?
            [[ "$status" != 2 ]] || fail "snapshot commit is not a descendant of the active snapshot"
            fail "snapshot archive metadata does not match the requested deployment identity"
        }
    fi

    archive_digest=$(awk '{print $1}' "$temporary_root/verified.SHA256SUMS")
    printf '%s\n' "$archive_digest" > "$staging_directory/.release.sha256"
    if [[ -n "$snapshot_target" ]]; then
        # Allow unprivileged HEI version queries to validate the public checksum.
        chmod 0644 -- "$staging_directory/.release.sha256"
    fi
    if [[ -e "$release_directory" || -L "$release_directory" ]]; then
        [[ -d "$release_directory" && ! -L "$release_directory" ]] \
            || fail "the requested release path exists but is not a physical directory"
        ensure_root_directory "$release_directory"
        [[ -f "$release_directory/.release.sha256" && ! -L "$release_directory/.release.sha256" ]] \
            || fail "the requested release already exists without a verified installer marker"
        [[ "$(cat "$release_directory/.release.sha256")" == "$archive_digest" ]] \
            || fail "the requested release directory contains different content; it was preserved"
        if [[ -n "$snapshot_target" ]]; then
            [[ "$(hei_installed_deployment "$release_directory")" == "$version $candidate_commit" ]] &&
                cmp -s -- "$staging_directory/.hei-snapshot" "$release_directory/.hei-snapshot" &&
                cmp -s -- "$staging_directory/VERSION" "$release_directory/VERSION" ||
                fail "the existing snapshot metadata differs; it was preserved"
        fi
    fi
    if [[ -n "$artifact_directory" ]]; then
        prepare_system_tools
    fi
    python3 "$staging_directory/scripts/release.py" --tag "v$source_version" >>"$operation_log"
    if [[ -n "$snapshot_target" ]]; then
        printf 'Snapshot deployment v%s (commit %s)\n' "$version" "$candidate_commit" >>"$operation_log"
    fi
    if [[ -d "$release_directory" ]]; then
        rm -rf -- "$staging_directory"
        staging_directory=""
    else
        mv -- "$staging_directory" "$release_directory"
        staging_directory=""
    fi
}
