#!/usr/bin/env bash
# The release binaries, in out/: musicbrainz-mirror linked against glibc (it needs glibc 2.31 or later: Debian 11,
# Ubuntu 20.04), for the default image, which carries glibc's loader and libraries, and a static (musl) one for the
# -musl image. The musl build has mimalloc in place of musl's allocator, which is slow and keeps the memory the
# program frees.
#
#   scripts/package.sh [x86_64|aarch64]
#
# Needs zig and cargo-zigbuild (mise run package installs them).
set -euo pipefail
arch=${1:-x86_64}
case "${arch}" in
  x86_64 | aarch64) ;;
  *) echo "unknown architecture: ${arch}" >&2 && exit 2 ;;
esac
cd "$(dirname "$0")/.."
glibc=2.31
musl=${arch}-unknown-linux-musl
gnu=${arch}-unknown-linux-gnu
rustup target add "${musl}" "${gnu}" >/dev/null
cargo zigbuild --locked --release --target "${musl}"
# The suffix sets the oldest glibc the binary runs with.
cargo zigbuild --locked --release --target "${gnu}.${glibc}"

version=$(cargo pkgid | sed 's/.*[#@]//')${MUSICBRAINZ_MIRROR_VERSION_SUFFIX:-}
mkdir -p out
for libc in gnu musl; do
  binary=target/${arch}-unknown-linux-${libc}/release/musicbrainz-mirror
  if [[ "${arch}" == "$(uname -m)" ]]; then
    reported=$("${binary}" --version | awk '{print $2}')
    [[ "${reported}" == "${version}" ]] || { echo "${binary} is ${reported}, expected ${version}" >&2; exit 1; }
  fi
  cp "${binary}" "out/musicbrainz-mirror-${arch}-linux-${libc}"
done
echo "out/musicbrainz-mirror-${arch}-linux-gnu, out/musicbrainz-mirror-${arch}-linux-musl (${version})"
