#!/bin/sh
# Installs one pinned swamp release into the directory given as $1, after
# checking the binary's SHA-256. Nothing downloaded is run before the check
# passes, and no installer script is fetched (ADR 0001).
#
#   SWAMP_VERSION=v20261218.014708.0-sha.c66f0828 \
#   SWAMP_SHA256=23baae4f... sh scripts/install_swamp.sh "$HOME/.local/bin"
#
# SWAMP_VERSION is a tag from github.com/swamp-club/swamp/releases and
# SWAMP_SHA256 the swamp-linux-x86_64 line of that release's checksums.txt.
# On GitHub Actions the directory is added to GITHUB_PATH.
set -eu

die() { echo "install_swamp: $*" >&2; exit 1; }
dest=${1:-}
[ -n "$dest" ] || die "give the directory to install into"
version=${SWAMP_VERSION:-}
sha=${SWAMP_SHA256:-}
printf '%s\n' "$version" | grep -Eq '^v[0-9]{8}\.[0-9]{6}\.[0-9]+-sha\.[0-9a-f]{8}$' ||
  die "SWAMP_VERSION must be a release tag such as v20261218.014708.0-sha.c66f0828"
printf '%s\n' "$sha" | grep -Eq '^[0-9a-f]{64}$' ||
  die "SWAMP_SHA256 must be 64 lowercase hex characters"
[ "$(uname -s) $(uname -m)" = "Linux x86_64" ] ||
  die "only Linux x86_64 is supported, not $(uname -s) $(uname -m)"

base=https://github.com/swamp-club/swamp/releases/download
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --proto '=https' --tlsv1.2 -o "$tmp/swamp" \
  "$base/$version/swamp-linux-x86_64"
(cd "$tmp" && printf '%s  swamp\n' "$sha" | sha256sum -c - >/dev/null) ||
  die "swamp-linux-x86_64 for $version does not match SWAMP_SHA256; nothing was installed"

mkdir -p "$dest"
install -m 0755 "$tmp/swamp" "$dest/swamp"
[ -z "${GITHUB_PATH:-}" ] || echo "$dest" >>"$GITHUB_PATH"
"$dest/swamp" version
