#!/bin/sh
# Tests `make publish` (from puddle.mk, running scripts/publish.sh) against a
# stubbed swamp:
# - it refuses a missing VISIBILITY and a VISIBILITY the manifest does not
#   declare, before running anything (a manifest with no visibility: line
#   declares public);
# - it stops when the tests fail or the dry run reports a review warning;
# - with DRY_RUN=1 it stops after a clean dry run, without pushing;
# - otherwise it pushes once, never with --yes, with the review reports read
#   from the repo root.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
make=${MAKE:-make}
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/stubs" "$tmp/repo"
cp "$root/puddle.mk" "$tmp/repo/"
printf 'include puddle.mk\ntest:\n\ttouch %s\n' "$tmp/tests-ran" > "$tmp/repo/Makefile"
cat > "$tmp/repo/manifest.yaml" <<'YAML'
manifestVersion: 1
name: "@mesgme/demo"
version: "2026.10.08.1"
visibility: public
models:
  - demo.ts
YAML
cat > "$tmp/stubs/swamp" <<STUB
#!/bin/sh
echo "\$* REVIEW_DIR=\${SWAMP_EXTENSION_REVIEW_DIR:-}" >> "$tmp/swamp-calls"
case "\$1 \$2" in
  "doctor extensions") echo '{"denoPath":"true"}' ;;
  "extension fmt") ;;
  "extension quality")
    if [ -f "$tmp/unverified-repo" ]; then
      echo '{"percentage":87,"earnedPoints":14,"maxClientEarnablePoints":16,"gateFailures":[],"factors":[{"id":"repository-verified","label":"Verified public repository","earnedPoints":0,"maxPoints":2,"status":"missing"}]}'
    elif [ -f "$tmp/unverified-and-readme" ]; then
      echo '{"percentage":75,"earnedPoints":12,"maxClientEarnablePoints":16,"gateFailures":[],"factors":[{"id":"has-readme","label":"Has README or module doc","earnedPoints":0,"maxPoints":2,"status":"missing"},{"id":"repository-verified","label":"Verified public repository","earnedPoints":0,"maxPoints":2,"status":"missing"}]}'
    elif [ -f "$tmp/uncounted-accepted" ]; then
      echo '{"percentage":75,"earnedPoints":12,"maxClientEarnablePoints":14,"gateFailures":[],"factors":[{"id":"has-readme","label":"Has README or module doc","earnedPoints":0,"maxPoints":2,"status":"missing"},{"id":"repository-verified","label":"Verified public repository","earnedPoints":0,"maxPoints":2,"status":"missing"}]}'
    elif [ -f "$tmp/missing-factor" ]; then
      echo '{"percentage":75,"earnedPoints":12,"maxClientEarnablePoints":14,"gateFailures":[],"factors":[{"id":"has-readme","label":"Has README or module doc","earnedPoints":0,"maxPoints":2,"status":"missing"},{"id":"repository-verified","label":"Verified public repository","earnedPoints":0,"maxPoints":2,"status":"provisional"}]}'
    else
      echo '{"percentage":87,"earnedPoints":14,"maxClientEarnablePoints":14,"gateFailures":[],"factors":[{"id":"repository-verified","label":"Verified public repository","earnedPoints":0,"maxPoints":2,"status":"provisional"}]}'
    fi ;;
  "extension push")
    case "\$*" in
      *--dry-run*)
        # swamp prints the dry-run JSON, the error on stderr, and exits 1 when
        # a registry check fails.
        if [ -f "$tmp/published" ] || [ -f "$tmp/not-member" ]; then
          if [ -f "$tmp/published" ]; then
            check='{"name":"version-exists","status":"failed","message":"Version 2026.10.08.1 already exists for @mesgme/demo."}'
          else
            check='{"name":"collective-membership","status":"failed","message":"You are not a member of @mesgme."}'
          fi
          echo "{\"status\":\"dry_run\",\"contentHash\":\"abc\",\"registryChecks\":[{\"name\":\"authentication\",\"status\":\"passed\"},\$check]}"
          echo '{"error":"a registry check failed"}' >&2
          exit 1
        elif [ -f "$tmp/warn-both" ]; then
          echo '{"status":"dry_run","contentHash":"abc","warnings":{"review":[{"ruleId":"deno-command","message":"Line 1 uses Deno.Command()","file":"/repo/x.ts"},{"ruleId":"adversarial-review-report","message":"No adversarial review recorded","file":"/repo/r.json"}]}}'
        elif [ -f "$tmp/warn-deno" ]; then
          echo '{"status":"dry_run","contentHash":"abc","warnings":{"review":[{"ruleId":"deno-command","message":"Line 1 uses Deno.Command()","file":"/repo/x.ts"}]}}'
        elif [ -f "$tmp/warn" ]; then
          echo '{"status":"dry_run","contentHash":"abc","warnings":{"review":[{"ruleId":"adversarial-review-report","message":"No adversarial review recorded","file":"/repo/swamp-extension-review/_mesgme_demo-abc.json"}],"versionDrift":[{"output":"first publish"}]}}'
        else
          echo '{"status":"dry_run","contentHash":"abc","warnings":{"versionDrift":[{"output":"first publish"}]}}'
        fi ;;
      *)
        # The real push reports no contentHash; a mismatch is only caught when
        # it does report one.
        if [ -f "$tmp/drift" ]; then
          echo '{"status":"pushed","contentHash":"zzz"}'
        else
          echo '{"status":"pushed"}'
        fi ;;
    esac ;;
esac
STUB
chmod +x "$tmp/stubs/swamp"

# A second repo whose manifest has no visibility: line. Drafts leave it out for
# public (puddleworks#184, puddleworks-apps#93).
mkdir -p "$tmp/repo-default"
cp "$tmp/repo/puddle.mk" "$tmp/repo/Makefile" "$tmp/repo-default/"
grep -v '^visibility:' "$tmp/repo/manifest.yaml" > "$tmp/repo-default/manifest.yaml"

fail=0
# run <make args...>: runs make publish in $repo with the stub swamp on PATH.
# MAKEFLAGS and the environment are cleaned so a parent `make publish` (which
# runs these tests) does not pass its own VISIBILITY and DRY_RUN down.
repo=$tmp/repo
run() {
  rm -f "$tmp/swamp-calls" "$tmp/tests-ran"
  env -u MAKEFLAGS -u MFLAGS -u MAKELEVEL -u VISIBILITY -u DRY_RUN PATH="$tmp/stubs:$PATH" $make -s -C "$repo" publish \
    PUDDLE_TOOLING_DIR="$root" DENO=true PUBLISH_TESTS="touch $tmp/tests-ran" "$@" >"$tmp/out" 2>&1
}
pushed() { grep -E '^extension push ' "$tmp/swamp-calls" 2>/dev/null | grep -qv -- --dry-run; }

# refuses <label> <expected text> <make args...>
refuses() {
  label=$1 want=$2; shift 2
  if run "$@"; then
    echo "FAIL: publish succeeded with $label"; cat "$tmp/out"; fail=1
  elif ! grep -q -- "$want" "$tmp/out"; then
    echo "FAIL: publish with $label did not say '$want'"; cat "$tmp/out"; fail=1
  elif [ -f "$tmp/tests-ran" ] || pushed; then
    echo "FAIL: publish with $label ran the tests or pushed"; fail=1
  else
    echo "ok  publish refuses $label"
  fi
}

refuses "no VISIBILITY" "set VISIBILITY"
refuses "a VISIBILITY the manifest does not declare" "declares visibility 'public'" \
  VISIBILITY=private

if run VISIBILITY=public PUBLISH_TESTS=false; then
  echo "FAIL: publish succeeded although the tests failed"; fail=1
elif pushed; then
  echo "FAIL: publish pushed although the tests failed"; fail=1
else
  echo "ok  publish stops when the tests fail"
fi

touch "$tmp/missing-factor"
if run VISIBILITY=public; then
  echo "FAIL: publish succeeded with a quality factor missing"; fail=1
elif pushed || grep -q -- '--dry-run' "$tmp/swamp-calls"; then
  echo "FAIL: publish went on to the dry run or push with a quality factor missing"; fail=1
elif ! grep -q "has-readme: Has README or module doc (0/2)" "$tmp/out" || ! grep -q "12/14 client points" "$tmp/out"; then
  echo "FAIL: publish did not name the missing factor"; cat "$tmp/out"; fail=1
else
  echo "ok  publish stops when a client quality factor is missing, and names it"
fi
rm "$tmp/missing-factor"

# A repo may accept named quality factors as unearned (ACCEPTED_FACTORS), such
# as repository-verified for a repository on a host the registry cannot verify.
touch "$tmp/unverified-repo"
if run VISIBILITY=public DRY_RUN=1; then
  echo "FAIL: publish passed an unverified repository nobody accepted"; fail=1
else
  echo "ok  publish still stops on an unaccepted missing factor"
fi
if ! run VISIBILITY=public DRY_RUN=1 ACCEPTED_FACTORS="repository-verified"; then
  echo "FAIL: publish stopped on a factor the repo accepted"; cat "$tmp/out"; fail=1
else
  echo "ok  publish passes a missing factor the repo accepted"
fi
rm "$tmp/unverified-repo"
touch "$tmp/unverified-and-readme"
if run VISIBILITY=public DRY_RUN=1 ACCEPTED_FACTORS="repository-verified"; then
  echo "FAIL: an accepted factor hid a second, unaccepted factor"; fail=1
elif ! grep -q "has-readme" "$tmp/out" || grep -q "  - repository-verified" "$tmp/out"; then
  echo "FAIL: publish did not list only the unaccepted factor"; cat "$tmp/out"; fail=1
else
  echo "ok  accepting one factor does not excuse another"
fi
rm "$tmp/unverified-and-readme"
# An accepted factor whose points are not counted in maxClientEarnablePoints
# must not stand in for a different missing factor.
touch "$tmp/uncounted-accepted"
if run VISIBILITY=public DRY_RUN=1 ACCEPTED_FACTORS="repository-verified"; then
  echo "FAIL: an uncounted accepted factor covered for another missing factor"; fail=1
elif ! grep -q "has-readme" "$tmp/out"; then
  echo "FAIL: publish did not name the unaccepted factor"; cat "$tmp/out"; fail=1
else
  echo "ok  an accepted factor's points never cover another factor"
fi
rm "$tmp/uncounted-accepted"

touch "$tmp/warn"
if run VISIBILITY=public; then
  echo "FAIL: publish succeeded with an unresolved review warning"; fail=1
elif pushed; then
  echo "FAIL: publish pushed with an unresolved review warning"; fail=1
elif ! grep -q "/repo/swamp-extension-review/_mesgme_demo-abc.json" "$tmp/out"; then
  echo "FAIL: publish did not name the review report to write"; cat "$tmp/out"; fail=1
else
  echo "ok  publish stops on a review warning and names the report"
fi
rm "$tmp/warn"

# A repo may accept a named warning on purpose (ACCEPTED_WARNINGS, ruleIds
# separated by spaces). Everything else still blocks.
touch "$tmp/warn-deno"
if run VISIBILITY=public DRY_RUN=1; then
  echo "FAIL: publish passed a warning nobody accepted"; fail=1
else
  echo "ok  publish still stops on a warning that is not accepted"
fi
if ! run VISIBILITY=public DRY_RUN=1 ACCEPTED_WARNINGS="deno-command"; then
  echo "FAIL: publish stopped on a warning the repo accepted"; cat "$tmp/out"; fail=1
else
  echo "ok  publish passes a warning the repo accepted"
fi
if run VISIBILITY=public DRY_RUN=1 ACCEPTED_WARNINGS="something-else"; then
  echo "FAIL: publish passed although a different warning was accepted"; fail=1
else
  echo "ok  accepting one warning does not hide another rule"
fi
rm "$tmp/warn-deno"
touch "$tmp/warn-both"
if run VISIBILITY=public DRY_RUN=1 ACCEPTED_WARNINGS="deno-command"; then
  echo "FAIL: an accepted warning hid a second, unaccepted warning"; fail=1
elif ! grep -q "adversarial-review-report" "$tmp/out" || grep -q "deno-command" "$tmp/out"; then
  echo "FAIL: publish did not list only the unaccepted warning"; cat "$tmp/out"; fail=1
else
  echo "ok  only the unaccepted warning is listed and blocks"
fi
rm "$tmp/warn-both"

if ! run VISIBILITY=public; then
  echo "FAIL: publish failed on a clean puddle"; cat "$tmp/out"; fail=1
elif [ ! -f "$tmp/tests-ran" ]; then
  echo "FAIL: publish did not run the tests"; fail=1
elif ! pushed; then
  echo "FAIL: publish did not push"; cat "$tmp/swamp-calls"; fail=1
elif grep '^extension push ' "$tmp/swamp-calls" | grep -qE -- ' (-y|--yes|-f|--force|--visibility)( |$)'; then
  echo "FAIL: publish pushed with a waiver or a visibility flag"; cat "$tmp/swamp-calls"; fail=1
elif grep '^extension push ' "$tmp/swamp-calls" | grep -qv "REVIEW_DIR=$tmp/repo$"; then
  echo "FAIL: publish did not read reviews from the repo root"; cat "$tmp/swamp-calls"; fail=1
else
  echo "ok  publish pushes a clean puddle once, without --yes"
fi
if ! grep -q "published @mesgme/demo@2026.10.08.1 (abc)" "$tmp/out"; then
  echo "FAIL: publish did not report what it published"; cat "$tmp/out"; fail=1
else
  echo "ok  publish reports the name, version and dry-run hash"
fi

if ! run VISIBILITY=public DRY_RUN=1; then
  echo "FAIL: a DRY_RUN=1 publish failed on a clean repo"; cat "$tmp/out"; fail=1
elif pushed; then
  echo "FAIL: a DRY_RUN=1 publish pushed"; fail=1
elif ! grep -q "dry run only" "$tmp/out"; then
  echo "FAIL: a DRY_RUN=1 publish did not say it stopped"; cat "$tmp/out"; fail=1
else
  echo "ok  DRY_RUN=1 stops after the dry run without pushing"
fi

# A version that is already in the registry: a dry run (CI on a PR that does
# not bump the version, or main after a publish) passes with a notice; a real
# push stops before pushing and says to bump.
touch "$tmp/published"
if ! run VISIBILITY=public DRY_RUN=1; then
  echo "FAIL: a dry run failed because the version is already published"; cat "$tmp/out"; fail=1
elif pushed; then
  echo "FAIL: a dry run of a published version pushed"; fail=1
elif ! grep -q "2026.10.08.1 is already published" "$tmp/out"; then
  echo "FAIL: a dry run did not say the version is already published"; cat "$tmp/out"; fail=1
else
  echo "ok  DRY_RUN=1 passes with a notice when the version is already published"
fi
if run VISIBILITY=public; then
  echo "FAIL: publish succeeded although the version is already published"; fail=1
elif pushed; then
  echo "FAIL: publish pushed a version that is already published"; fail=1
elif ! grep -q "bump version:" "$tmp/out"; then
  echo "FAIL: publish did not say to bump the version"; cat "$tmp/out"; fail=1
else
  echo "ok  publish of an already published version says to bump it"
fi
rm "$tmp/published"

# Any other failed registry check stops even a dry run.
touch "$tmp/not-member"
if run VISIBILITY=public DRY_RUN=1; then
  echo "FAIL: a dry run passed with a failed membership check"; fail=1
elif ! grep -q "not a member of @mesgme" "$tmp/out"; then
  echo "FAIL: a dry run did not name the failed registry check"; cat "$tmp/out"; fail=1
else
  echo "ok  DRY_RUN=1 stops on any other failed registry check"
fi
rm "$tmp/not-member"

touch "$tmp/drift"
if run VISIBILITY=public; then
  echo "FAIL: publish succeeded although the pushed hash differs"; fail=1
elif ! grep -q "differs from the dry run" "$tmp/out"; then
  echo "FAIL: publish did not report the hash difference"; cat "$tmp/out"; fail=1
else
  echo "ok  publish fails when the pushed hash differs"
fi
rm "$tmp/drift"

repo=$tmp/repo-default
refuses "private for a manifest with no visibility line" \
  "declares visibility 'public'" VISIBILITY=private
if ! run VISIBILITY=public; then
  echo "FAIL: publish refused public for a manifest with no visibility line"
  cat "$tmp/out"; fail=1
elif ! pushed; then
  echo "FAIL: publish did not push a manifest with no visibility line"; fail=1
elif grep '^extension push ' "$tmp/swamp-calls" | grep -q -- '--visibility'; then
  echo "FAIL: publish passed a visibility flag"; cat "$tmp/swamp-calls"; fail=1
else
  echo "ok  publish treats a missing visibility line as public"
fi
repo=$tmp/repo

# Without PUDDLE_TOOLING_DIR, puddle.mk fetches TOOLING_REF with git into
# TOOLING_CACHE and runs the script from there, never through curl and sh. A
# local repo stands in for puddle-tooling, and a curl stub records any call.
# The settings (DENO and PUBLISH_TESTS come from puddle.mk's defaults, which
# make does not export) must reach the script.
cat > "$tmp/stubs/curl" <<STUB
#!/bin/sh
echo "\$*" >> "$tmp/curl-calls"
exit 1
STUB
chmod +x "$tmp/stubs/curl"
mkdir -p "$tmp/tooling-remote/scripts"
cp "$root/scripts/publish.sh" "$tmp/tooling-remote/scripts/"
git -C "$tmp/tooling-remote" init -q
git -C "$tmp/tooling-remote" add -A
git -C "$tmp/tooling-remote" -c user.name=t -c user.email=t@example.com commit -q -m tooling
git -C "$tmp/tooling-remote" tag v9.9.9
# GitHub serves any commit by SHA; a local repo needs this to do the same.
git -C "$tmp/tooling-remote" config uploadpack.allowAnySHA1InWant true
commit=$(git -C "$tmp/tooling-remote" rev-parse HEAD)
# fetched <make args...>: make publish in $tmp/repo with no PUDDLE_TOOLING_DIR.
fetched() {
  rm -f "$tmp/swamp-calls" "$tmp/tests-ran" "$tmp/curl-calls"
  env -u MAKEFLAGS -u MFLAGS -u MAKELEVEL -u VISIBILITY -u DRY_RUN -u PUDDLE_TOOLING_DIR PATH="$tmp/stubs:$PATH" \
    $make -s -C "$tmp/repo" publish VISIBILITY=public DRY_RUN=1 \
    TOOLING_REPO="$tmp/tooling-remote" TOOLING_REF=v9.9.9 TOOLING_CACHE="$tmp/cache" "$@" >"$tmp/out" 2>&1
}
if ! fetched TOOLING_COMMIT="$commit"; then
  echo "FAIL: a publish using the fetched tooling failed"; cat "$tmp/out"; fail=1
elif ! grep -q "dry run only" "$tmp/out"; then
  echo "FAIL: a publish using the fetched tooling did not stop at the dry run"; cat "$tmp/out"; fail=1
elif [ ! -f "$tmp/tests-ran" ]; then
  echo "FAIL: a publish using the fetched tooling did not run make test"; fail=1
elif [ -f "$tmp/curl-calls" ]; then
  echo "FAIL: a publish using the fetched tooling called curl"; cat "$tmp/curl-calls"; fail=1
elif [ "$(git -C "$tmp/cache/$commit" rev-parse HEAD)" != "$commit" ]; then
  echo "FAIL: the cached tooling is not the pinned commit"; fail=1
else
  echo "ok  publish runs the pinned tooling from a git checkout, with its settings"
fi

# A second run uses the cache; a changed script in it stops the run.
echo "# changed" >> "$tmp/cache/$commit/scripts/publish.sh"
if fetched TOOLING_COMMIT="$commit"; then
  echo "FAIL: publish ran a cached tooling checkout with local changes"; fail=1
elif ! grep -q "has local changes; nothing was run" "$tmp/out" || [ -f "$tmp/tests-ran" ]; then
  echo "FAIL: publish with changed cached tooling did not stop first"; cat "$tmp/out"; fail=1
else
  echo "ok  publish refuses a cached tooling checkout with local changes"
fi
rm -rf "$tmp/cache"

# TOOLING_REF may be the commit itself, before a release is tagged.
if ! fetched TOOLING_COMMIT="$commit" TOOLING_REF="$commit"; then
  echo "FAIL: publish could not fetch the tooling by commit"; cat "$tmp/out"; fail=1
elif ! grep -q "dry run only" "$tmp/out" || [ -f "$tmp/curl-calls" ]; then
  echo "FAIL: publish by commit did not run the fetched tooling"; cat "$tmp/out"; fail=1
else
  echo "ok  publish fetches the tooling by commit SHA too"
fi
rm -rf "$tmp/cache"

# A tag that does not point at TOOLING_COMMIT runs nothing.
other=0123456789abcdef0123456789abcdef01234567
if fetched TOOLING_COMMIT=$other; then
  echo "FAIL: publish ran tooling whose tag is not the pinned commit"; fail=1
elif ! grep -q "not TOOLING_COMMIT $other; nothing was run" "$tmp/out" || [ -f "$tmp/tests-ran" ] || [ -f "$tmp/swamp-calls" ]; then
  echo "FAIL: publish with a moved tag did not stop before running anything"; cat "$tmp/out"; fail=1
elif [ -e "$tmp/cache/$other" ]; then
  echo "FAIL: publish kept tooling that is not the pinned commit"; fail=1
else
  echo "ok  publish refuses a tag that is not the pinned commit"
fi
exit "$fail"
