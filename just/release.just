# Validate release metadata against its SemVer Git tag
[group('release')]
release-check tag:
    @test "$(git rev-parse --verify {{ quote(tag) }}^{commit})" = "$(git rev-parse HEAD)"
    uv run --locked python scripts/release.py --tag {{ quote(tag) }}
    uv run --locked python -m tooling.release_assets --tag {{ quote(tag) }}

# Build source archives and checksum manifests without replacing existing assets
[group('release')]
release-build tag:
    #!/usr/bin/env bash
    set -euo pipefail
    tag={{ quote(tag) }}
    just release-check "$tag"
    source scripts/project.sh
    version=$(cat VERSION)
    archive="$PROJECT_SLUG-$version.tar.gz"
    prefix="$PROJECT_SLUG-$version"
    manifest=SHA256SUMS
    assets=("$archive" "$manifest")
    if [[ "$version" == 0.1.6 ]]; then
        # The legacy installer requires both its original archive root and a
        # one-entry SHA256SUMS naming the legacy asset. Both archives use identical bytes.
        prefix="home-pi-infra-$version"
        legacy_archive="$prefix.tar.gz"
        manifest=SHA256SUMS.edge
        assets+=("$legacy_archive" "$manifest")
    fi
    mkdir -p dist
    for asset in "${assets[@]}"; do
        [[ ! -e "dist/$asset" && ! -L "dist/$asset" ]] || {
            printf 'Release asset already exists: dist/%s\n' "$asset" >&2
            exit 1
        }
    done
    temporary_directory=$(mktemp -d dist/.release-build.XXXXXX)
    created=()
    cleanup() {
        status=$?
        if (( status )); then
            for asset in "${created[@]}"; do rm -f -- "dist/$asset"; done
        fi
        rm -rf -- "$temporary_directory"
    }
    trap cleanup EXIT
    git archive --format=tar --prefix="$prefix/" "$tag" | gzip --no-name > "$temporary_directory/$archive"
    (cd "$temporary_directory" && sha256sum "$archive" > "$manifest")
    if [[ "$version" == 0.1.6 ]]; then
        ln -- "$temporary_directory/$archive" "$temporary_directory/$legacy_archive"
        (cd "$temporary_directory" && sha256sum "$legacy_archive" > SHA256SUMS)
    fi
    uv run --locked python -m tooling.release_assets --tag "$tag" --publish-assets "$temporary_directory"
    for asset in "${assets[@]}"; do
        ln -- "$temporary_directory/$asset" "dist/$asset"
        created+=("$asset")
        printf 'dist/%s\n' "$asset"
    done

# Build a local snapshot from the specified committed revision
[group('release')]
snapshot-build target revision="HEAD":
    uv run --locked --no-sync python -m tooling.release_assets --snapshot {{ quote(target) }} --revision {{ quote(revision) }}

# Publish a new GitHub release with the verified, immutable assets
[group('release')]
release-publish tag:
    #!/usr/bin/env bash
    set -euo pipefail
    tag={{ quote(tag) }}
    just release-check "$tag"
    source scripts/project.sh
    version=$(cat VERSION)
    archive="$PROJECT_SLUG-$version.tar.gz"
    assets=("dist/$archive" dist/SHA256SUMS)
    if [[ "$version" == 0.1.6 ]]; then
        legacy_archive="home-pi-infra-$version.tar.gz"
        (cd dist && sha256sum --check --strict SHA256SUMS.edge && cmp -- "$archive" "$legacy_archive")
        assets+=("dist/$legacy_archive" dist/SHA256SUMS.edge)
    fi
    (cd dist && sha256sum --check --strict SHA256SUMS)
    uv run --locked python -m tooling.release_assets --tag "$tag" --publish-assets dist
    gh release create "$tag" "${assets[@]}" --verify-tag --generate-notes
