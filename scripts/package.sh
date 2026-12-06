#!/usr/bin/env bash
# The release builds of musicbrainz-mirror, which are also the binaries of the two images: one linked against glibc
# (it needs glibc 2.28 or later: RHEL/Alma/Rocky 8, Debian 10, Ubuntu 18.10), for the default image, which carries
# glibc's loader and libraries, and a static (musl) one for the -musl image. The musl build has mimalloc in place of
# musl's allocator, which is slow and keeps the memory the program frees. The binaries are in
# target/<arch>-unknown-linux-<gnu|musl>/release/musicbrainz-mirror; the release files, in out/, are an archive of
# each: musicbrainz-mirror-<arch>-linux-gnu.tar.gz and musicbrainz-mirror-<arch>-linux-musl.tar.gz, flat
# (`tar xz musicbrainz-mirror` extracts the binary), with the binary, the README, the changelog and the licenses. Each
# binary carries the list of crates it was built from (cargo-auditable's .dep-v0 section), which `cargo audit bin`,
# Syft, Trivy and Grype read; next to each archive is its SBOM, <archive>.spdx.json, Syft's reading of it.
#
#   scripts/package.sh [x86_64|aarch64]
#
# Needs zig, cargo-zigbuild, cargo-auditable and syft (mise installs them), and jq.
set -euo pipefail
arch=${1:-x86_64}
case "${arch}" in
  x86_64 | aarch64) ;;
  *) echo "unknown architecture: ${arch}" >&2 && exit 2 ;;
esac
cd "$(dirname "$0")/.."
glibc=2.28
musl=${arch}-unknown-linux-musl
gnu=${arch}-unknown-linux-gnu
rustup target add "${musl}" "${gnu}" >/dev/null
# cargo auditable runs `cargo zigbuild` with itself as rustc's wrapper for this workspace's crates, which embeds the
# dependency list in the binary.
cargo auditable zigbuild --locked --release --target "${musl}"
# The suffix sets the oldest glibc the binary runs with.
cargo auditable zigbuild --locked --release --target "${gnu}.${glibc}"

version=$(cargo pkgid | sed 's/.*[#@]//')${MUSICBRAINZ_MIRROR_VERSION_SUFFIX:-}
# Only this arch's files are replaced: the other arch's stay.
mkdir -p out
rm -f out/musicbrainz-mirror-"${arch}"-linux-*
for libc in gnu musl; do
  binary=target/${arch}-unknown-linux-${libc}/release/musicbrainz-mirror
  if [[ "${arch}" == "$(uname -m)" ]]; then
    reported=$("${binary}" --version | awk '{print $2}')
    [[ "${reported}" == "${version}" ]] || { echo "${binary} is ${reported}, expected ${version}" >&2; exit 1; }
  fi
  # Stripping keeps the section.
  readelf -S -W "${binary}" | grep -q ' \.dep-v0 ' || { echo "${binary} has no dependency list" >&2; exit 1; }
  name=musicbrainz-mirror-${arch}-linux-${libc}
  stage=target/package/${name}
  rm -rf "${stage}"
  mkdir -p "${stage}"
  install -m 0755 "${binary}" "${stage}/musicbrainz-mirror"
  install -m 0644 README.md CHANGELOG.md LICENSE-MIT LICENSE-APACHE "${stage}/"
  # The same files give the same archive: no owner, times or order of the machine it was made on.
  tar -C "${stage}" --owner=0 --group=0 --numeric-owner --sort=name --mtime=@0 -c musicbrainz-mirror README.md \
    CHANGELOG.md LICENSE-MIT LICENSE-APACHE | gzip -n > "out/${name}.tar.gz"
  sbom=out/${name}.tar.gz.spdx.json
  SYFT_CHECK_FOR_APP_UPDATE=false syft scan -q "out/${name}.tar.gz" -o "spdx-json=${sbom}"
  jq -e '[.packages[] | select(.name == "musicbrainz-mirror")] | length == 1' "${sbom}" > /dev/null \
    || { echo "${sbom} doesn't list the musicbrainz-mirror crate" >&2; exit 1; }
done
echo "${version}:" out/musicbrainz-mirror-"${arch}"-linux-*
