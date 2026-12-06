# syntax=docker/dockerfile:1
# Builds the image from source. CI publishes the same images from binaries it has built already (Dockerfile.ci).
#
# VARIANT=gnu (the default): the binary linked against glibc, with glibc's loader and the libraries it needs, and CA
# certificates. VARIANT=musl: a static musl binary and CA certificates, with mimalloc in place of musl's allocator
# (which is slow and keeps the memory the program frees).
ARG VARIANT=gnu

# A static musl binary.
FROM rust:1.100.1-alpine AS build-musl
RUN apk add --no-cache musl-dev gcc ca-certificates
WORKDIR /src
COPY Cargo.toml Cargo.lock build.rs ./
COPY .cargo .cargo
COPY src src
# Cargo.toml names the examples, so the manifest doesn't parse without them.
COPY examples examples
# Appended to the version (`--version`), e.g. -dev.205+abc1234 for a build of main (commits up to it, and the commit).
ARG MUSICBRAINZ_MIRROR_VERSION_SUFFIX=""
RUN --mount=type=cache,target=/usr/local/cargo/registry \
    --mount=type=cache,target=/src/target,id=target-musl \
    set -eux; \
    cargo build --locked --release; \
    mkdir -p /rootfs/etc/ssl/certs; \
    cp target/release/musicbrainz-mirror /rootfs/musicbrainz-mirror; \
    cp /etc/ssl/certs/ca-certificates.crt /rootfs/etc/ssl/certs/; \
    # A new named volume mounted here copies this mode, so it is writable whichever user the container runs as.
    mkdir -m 1777 /rootfs/data

# Linked against Debian's glibc; the libraries it needs go along, at the paths its loader looks in.
FROM rust:1.100.1-slim-trixie AS build-gnu
RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev ca-certificates \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY Cargo.toml Cargo.lock build.rs ./
COPY .cargo .cargo
COPY src src
COPY examples examples
ARG MUSICBRAINZ_MIRROR_VERSION_SUFFIX=""
RUN --mount=type=cache,target=/usr/local/cargo/registry \
    --mount=type=cache,target=/src/target,id=target-gnu \
    set -eux; \
    cargo build --locked --release; \
    mkdir -p /rootfs/etc/ssl/certs; \
    cp target/release/musicbrainz-mirror /rootfs/musicbrainz-mirror; \
    cp /etc/ssl/certs/ca-certificates.crt /rootfs/etc/ssl/certs/; \
    mkdir -m 1777 /rootfs/data; \
    for lib in $(ldd /rootfs/musicbrainz-mirror | awk '$2 == "=>" {print $3} $1 ~ /^\// {print $1}'); do \
      cp -L --parents "$lib" /rootfs/; \
    done; \
    chroot /rootfs /musicbrainz-mirror --version

# Copying the directory's contents keeps the mode of /data, which copying the directory itself would not.
FROM scratch AS musl
COPY --from=build-musl /rootfs/ /

FROM scratch AS gnu
COPY --from=build-gnu /rootfs/ /

FROM ${VARIANT}
LABEL org.opencontainers.image.source="https://github.com/nikarh/musicbrainz-mirror" \
      org.opencontainers.image.description="MusicBrainz's web service (read-only) on a local copy of its database dumps" \
      org.opencontainers.image.licenses="MIT OR Apache-2.0"
# nobody:nogroup. Any other uid:gid works too (`user:` in compose).
USER 65534:65534
EXPOSE 5000
VOLUME /data
HEALTHCHECK --interval=30s --timeout=5s CMD ["/musicbrainz-mirror", "healthcheck"]
ENTRYPOINT ["/musicbrainz-mirror"]
