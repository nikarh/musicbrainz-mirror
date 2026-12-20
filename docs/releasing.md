# Releasing

## How a release happens

1. Run the **Create a release PR** workflow (Actions → Create a release PR → patch / minor / major). It bumps the
   version in `Cargo.toml`, regenerates `CHANGELOG.md` with git-cliff from the conventional commits, and opens a pull
   request titled `Release vX.Y.Z` with the release notes as its body.
2. Review and merge it. The **Release** workflow tags the merge commit, creates the GitHub release with the notes,
   and runs Publish.
3. The **Publish** workflow builds the x86_64 binary twice with cargo-zigbuild and cargo-auditable, which embeds the
   list of crates in each binary (`mise run package`): linked against glibc (2.28 or later) and static (musl, with
   mimalloc). It wraps each in a `FROM scratch` image (the glibc one with glibc's loader and libraries from Debian,
   and the `libc6` package's dpkg record for scanners), checks both run read-only without capabilities and that Syft
   sees the crates (and libc6) in them, pushes them to `ghcr.io/nikarh/musicbrainz-mirror` as `X.Y.Z`, `X.Y` and
   `latest` (glibc) and the same with `-musl`, with BuildKit's SBOM and provenance attestations, packs each binary in
   a `.tar.gz` with its SBOM next to it, signs GitHub attestations of the provenance and the SBOM of each image
   (pushed to the registry too) and each archive, writes `SHA256SUMS` and its GPG signature, and uploads everything to
   the release. It publishes only a tag whose commit is on `main`.

Every push to `main` also updates the `latest` pre-release (the **Latest** workflow): the tag moves to the new
commit, the notes list the unreleased changes, and Publish uploads the same files, signed the same way, with the
version marked as a build of main (`0.1.1-dev.205+abc1234`: the number of commits up to it, and the commit, from
`MUSICBRAINZ_MIRROR_VERSION_SUFFIX`), and pushes the images as `main`, `sha-<commit>` and `0.1.1-dev.205-abc1234` (and
the same with `-musl`). The pre-release is never marked as GitHub's latest release, so `releases/latest` keeps
pointing at the newest `vX.Y.Z`.

Asset names never change, so `https://github.com/nikarh/musicbrainz-mirror/releases/latest/download/<name>` always points at the
newest file:

| Asset | Contents |
| --- | --- |
| `musicbrainz-mirror-x86_64-linux-gnu.tar.gz` | The binary linked against glibc (2.28 or later) |
| `musicbrainz-mirror-x86_64-linux-musl.tar.gz` | The static binary (musl, with mimalloc in place of musl's allocator) |
| `musicbrainz-mirror-x86_64-linux-<gnu\|musl>.tar.gz.spdx.json` | The SBOM of each archive (SPDX 2.3 JSON, by Syft): the crates its binary is built from |
| `SHA256SUMS`, `SHA256SUMS.asc` | Checksums of all of the above and their detached GPG signature |

Each archive is flat: `musicbrainz-mirror` (mode 0755), `README.md`, `CHANGELOG.md`, `LICENSE-MIT` and
`LICENSE-APACHE`, so `curl -L <url> | tar xz musicbrainz-mirror` extracts the executable. There are no bare binaries
next to them; Publish deletes the files a release no longer has, so the `latest` pre-release loses the bare binaries
older builds had.

Dependabot proposes an update only once it is a week old, and its pull requests are merged by the **Auto-merge**
workflow once every required check is green, except updates of GitHub Actions, which are merged by hand.

### Credentials

The workflows act with their own `GITHUB_TOKEN`, which is good for one repository and one run: no credential outlives
a run or reaches another repository. Its events start no workflows, so each workflow starts the next itself: Release
and Latest call Publish, and Create a release PR approves the checks of the pull request it opens (GitHub holds them
for approval, as an outside contributor's).

Publish keeps the tools apart from the credentials, one per job: the build (cargo, zig, syft) and the image build and
checks run with a read-only token and no secrets; the attestations (GitHub's OIDC token), the image push
(`packages: write`, skopeo), the signing (the GPG key and no token at all, `scripts/sign-release.sh`) and the upload
(`contents: write`, gh) each get only what they need, and run nothing else. Upstream schema likewise compares with a
read-only token, and only its last job, which runs nothing but gh, may write issues.

## One-time setup

### The `release` environment

The `release` environment (Settings → Environments) only allows the `main` branch and `v*` tags, and holds the
signing key, used by Publish's sign job alone:

| Secret | Value |
| --- | --- |
| `GPG_PRIVATE_KEY` | ASCII armored private key that signs `SHA256SUMS` |
| `GPG_PASSPHRASE` | Its passphrase |

### GPG signing key

"musicbrainz-mirror releases" (`CDD60B735BD3CB6BC1A8C6AF9DDF0A471F709EEE`, ed25519, until 2029-11-06) is in the maintainer's GPG
keyring, its passphrase in the desktop keyring (`secret-tool lookup service musicbrainz-mirror-release-gpg`). The public key is
[`signing-key.asc`](signing-key.asc). To set the secrets again:

```sh
secret-tool lookup service musicbrainz-mirror-release-gpg | gh secret set GPG_PASSPHRASE --env release --repo nikarh/musicbrainz-mirror
secret-tool lookup service musicbrainz-mirror-release-gpg \
  | gpg --batch --pinentry-mode loopback --passphrase-fd 0 --armor \
    --export-secret-keys CDD60B735BD3CB6BC1A8C6AF9DDF0A471F709EEE \
  | gh secret set GPG_PRIVATE_KEY --env release --repo nikarh/musicbrainz-mirror
```
