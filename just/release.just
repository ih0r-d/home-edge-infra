# Validate release metadata against its SemVer Git tag
[group('release')]
release-check tag:
    @test "$(git rev-parse --verify {{ quote(tag) }}^{commit})" = "$(git rev-parse HEAD)"
    uv run --locked python scripts/release.py --tag {{ quote(tag) }}

# Build a source archive and checksum manifest without replacing existing assets
[group('release')]
release-build tag:
    just release-check {{ quote(tag) }}
    @bash -eu -o pipefail -c ' \
      tag=$1; \
      version=$(cat VERSION); \
      archive_name="home-pi-infra-${version}.tar.gz"; \
      archive_path="dist/${archive_name}"; \
      checksum_path="dist/SHA256SUMS"; \
      mkdir -p dist; \
      test ! -e "$archive_path" && test ! -e "$checksum_path" || { printf "Release artifacts already exist; refusing to overwrite them.\\n" >&2; exit 1; }; \
      temporary_directory=$(mktemp -d dist/.release-build.XXXXXX); \
      archive_created=0; checksum_created=0; \
      cleanup() { status=$?; rm -rf -- "$temporary_directory" || status=1; if (( status != 0 )); then if (( archive_created )); then rm -f -- "$archive_path" || status=1; fi; if (( checksum_created )); then rm -f -- "$checksum_path" || status=1; fi; fi; return "$status"; }; \
      trap cleanup EXIT; \
      git archive --format=tar --prefix="home-pi-infra-${version}/" "$tag" | gzip --no-name > "$temporary_directory/$archive_name"; \
      sha256sum "$temporary_directory/$archive_name" | sed "s|  .*|  $archive_name|" > "$temporary_directory/SHA256SUMS"; \
      ln -- "$temporary_directory/$archive_name" "$archive_path"; archive_created=1; \
      ln -- "$temporary_directory/SHA256SUMS" "$checksum_path"; checksum_created=1; \
      rm -rf -- "$temporary_directory"; trap - EXIT; \
      printf "%s\\n%s\\n" "$archive_path" "$checksum_path" \
    ' -- {{ quote(tag) }}

# Publish the existing artifacts as a new, never-clobbered GitHub release
[group('release')]
release-publish tag:
    just release-check {{ quote(tag) }}
    @bash -eu -o pipefail -c ' \
      tag=$1; \
      version=$(cat VERSION); \
      archive_name="home-pi-infra-${version}.tar.gz"; \
      test -f "dist/$archive_name" && test -f dist/SHA256SUMS; \
      (cd dist && sha256sum --check --strict SHA256SUMS); \
      gh release create "$tag" "dist/$archive_name" dist/SHA256SUMS --verify-tag --generate-notes \
    ' -- {{ quote(tag) }}
