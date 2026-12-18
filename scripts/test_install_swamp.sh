#!/bin/sh
# Tests scripts/install_swamp.sh offline, with a stub curl that serves a fake
# binary: it installs only when the binary matches SWAMP_SHA256, refuses a
# version or checksum that is not well formed before downloading, and runs
# nothing it downloaded before the check passes.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/stubs"
printf '#!/bin/sh\ntouch %s/ran\necho fake swamp\n' "$tmp" > "$tmp/payload"
good=$(sha256sum "$tmp/payload" | cut -d' ' -f1)
cat > "$tmp/stubs/curl" <<STUB
#!/bin/sh
echo "\$*" >> "$tmp/curl-calls"
while [ \$# -gt 1 ]; do [ "\$1" = -o ] && { cp "$tmp/payload" "\$2"; exit 0; }; shift; done
exit 1
STUB
chmod +x "$tmp/stubs/curl"
v=v20261218.014708.0-sha.c66f0828
fail=0
inst() { rm -rf "$tmp/bin" "$tmp/ran" "$tmp/curl-calls"; env PATH="$tmp/stubs:$PATH" GITHUB_PATH= "$@" sh "$root/scripts/install_swamp.sh" "$tmp/bin" >"$tmp/out" 2>&1; }

if [ "$(uname -s) $(uname -m)" != "Linux x86_64" ]; then
  echo "skip: install_swamp.sh supports Linux x86_64 only"; exit 0
fi
if ! inst SWAMP_VERSION=$v SWAMP_SHA256="$good"; then
  echo "FAIL: a matching binary was not installed"; cat "$tmp/out"; fail=1
elif [ ! -x "$tmp/bin/swamp" ] || ! grep -q "releases/download/$v/swamp-linux-x86_64" "$tmp/curl-calls"; then
  echo "FAIL: the pinned release was not installed"; fail=1
else
  echo "ok  installs a binary that matches SWAMP_SHA256 from the pinned release"
fi
bad=$(printf '0%.0s' $(seq 64))
if inst SWAMP_VERSION=$v SWAMP_SHA256="$bad"; then
  echo "FAIL: a binary with the wrong checksum was installed"; fail=1
elif [ -e "$tmp/bin/swamp" ] || [ -e "$tmp/ran" ] || ! grep -q "nothing was installed" "$tmp/out"; then
  echo "FAIL: a binary with the wrong checksum was kept or run"; cat "$tmp/out"; fail=1
else
  echo "ok  refuses a binary that does not match, without running it"
fi
for case in "SWAMP_VERSION=latest SWAMP_SHA256=$good" "SWAMP_VERSION=$v SWAMP_SHA256=abc" "SWAMP_VERSION=$v"; do
  # shellcheck disable=SC2086 # one setting per word
  if inst $case; then
    echo "FAIL: installed with $case"; fail=1
  elif [ -f "$tmp/curl-calls" ]; then
    echo "FAIL: downloaded before refusing $case"; fail=1
  else
    echo "ok  refuses $case before downloading"
  fi
done
exit "$fail"
