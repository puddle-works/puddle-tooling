#!/bin/sh
# Publishes the repo's extension to the swamp registry. Run it through
# `make publish VISIBILITY=public|private` (see puddle.mk), from the repo root.
# DRY_RUN=1 stops after a clean dry run, before anything is pushed.
#
# VISIBILITY must match the manifest's `visibility:`; a manifest with no
# `visibility:` line is public, as in swamp (puddleworks-apps#93). It is not
# passed to swamp: a --visibility flag changes the content hash, so the review report
# written for the dry run would not match the real push (apps#49).
#
# The push is gated on a clean dry run instead of a prompt, so it never needs
# --yes. Review reports live in swamp-extension-review/ at the repo root and are
# committed with the version they review.
set -eu

die() { echo "publish: $*" >&2; exit 1; }
manifest=manifest.yaml
[ -f "$manifest" ] || die "no $manifest here; run this from the puddle repo's root"
case "${VISIBILITY:-}" in
  public | private) ;;
  *) die "set VISIBILITY=public or VISIBILITY=private" ;;
esac
declared=$(sed -n 's/^visibility: *"*\([a-z]*\)"*.*/\1/p' "$manifest")
declared=${declared:-public}
[ "$declared" = "$VISIBILITY" ] || die "$manifest declares visibility \
'$declared', not '$VISIBILITY'. Set 'visibility: $VISIBILITY' in the \
manifest and commit it; it is never passed as a flag."

echo "==> tests"
sh -c "${PUBLISH_TESTS:-make test}" || die "tests failed; nothing was pushed"

models=$(awk '/^models:/ { f = 1; next } /^[^ ]/ { f = 0 }
  f && /^ *- / { print "extensions/models/" $2 }' "$manifest")
if [ -n "$models" ]; then
  echo "==> deno check"
  # shellcheck disable=SC2086 # one path per word
  "$DENO" check $models
fi

echo "==> swamp extension fmt --check"
swamp extension fmt "$manifest" --check

out=$(mktemp)
trap 'rm -f "$out"' EXIT

echo "==> swamp extension quality"
swamp extension quality "$manifest" --json >"$out"
jq -r '"quality: \(.percentage)%"' "$out"
if [ "$(jq '.gateFailures | length' "$out")" != 0 ]; then
  jq -r '.gateFailures[] | "  - \(.)"' "$out" >&2
  die "quality gate failed; nothing was pushed"
fi
# Every factor the CLI can score must be earned. repository-verified stays
# provisional until the registry checks the repo, so a clean local score is
# B (87%), and A once the registry verifies a public repository. A repo may
# accept named factors as unearned on purpose (ACCEPTED_FACTORS, ids separated
# by spaces), such as repository-verified for a repository the registry cannot
# verify; the points they lack are not required. Every other factor still is.
factors=$(jq -nc --arg a "${ACCEPTED_FACTORS:-}" \
  '$a | split(" ") | map(select(length > 0))')
if ! jq -e --argjson accept "$factors" '([.factors[]
    | select((.status == "missing" or .status == "partial")
      and ((.id as $i | $accept | index($i)) == null))] | length == 0)
    and .earnedPoints + ([.factors[]
    | select((.status == "missing" or .status == "partial")
      and ((.id as $i | $accept | index($i)) != null))
    | .maxPoints - .earnedPoints] | add // 0) == .maxClientEarnablePoints' \
    "$out" >/dev/null; then
  jq -r --argjson accept "$factors" '.factors[] | select(.status == "missing" or .status == "partial") | select((.id as $i | $accept | index($i)) == null) | "  - \(.id): \(.label) (\(.earnedPoints)/\(.maxPoints))"' "$out" >&2
  die "quality: $(jq -r '"\(.earnedPoints)/\(.maxClientEarnablePoints)"' "$out") client points earned; earn the factors listed above. Nothing was pushed"
fi

# Review reports are bound to the content hash. Keeping them in the repo (swamp
# adds swamp-extension-review/) lets them be committed and reviewed with the
# code instead of living in a temp directory.
SWAMP_EXTENSION_REVIEW_DIR=$(pwd)
export SWAMP_EXTENSION_REVIEW_DIR

echo "==> swamp extension push --dry-run"
version=$(sed -n 's/^version: *"*\([^"]*\)"*.*/\1/p' "$manifest")
already_published=
if ! swamp extension push "$manifest" --dry-run --json >"$out"; then
  # A failed registry check exits 1 but still prints the dry run. A version
  # that is already in the registry is expected in CI on a PR that does not
  # bump it, and on main after a publish; any other failed check stops here.
  failed=$(jq -r '[.registryChecks // [] | .[] | select(.status == "failed")]
    | map(.name) | join(" ")' "$out" 2>/dev/null) || failed=
  if [ "$failed" != version-exists ]; then
    jq -r '.registryChecks // [] | .[] | select(.status == "failed")
      | "  - [\(.name)] \(.message)"' "$out" >&2 2>/dev/null || true
    die "the dry run failed; nothing was pushed"
  fi
  [ -n "${DRY_RUN:-}" ] || die "$version is already published; bump version: \
in $manifest (swamp extension version shows the next one) and run again"
  already_published=1
fi
# Version drift is informational, and a repo may accept a warning on purpose by
# naming its ruleId in ACCEPTED_WARNINGS (space separated). Every other warning
# blocks.
accept=$(jq -nc --arg a "${ACCEPTED_WARNINGS:-}" \
  '$a | split(" ") | map(select(length > 0))')
unresolved='[.warnings // {} | to_entries[] | select(.key != "versionDrift")
  | .value[] | select((.ruleId // "") as $r | ($accept | index($r)) == null)]'
if [ "$(jq --argjson accept "$accept" "$unresolved | length" "$out")" != 0 ]; then
  jq -r --argjson accept "$accept" "$unresolved[]
    | \"  - [\(.ruleId // .check // \"warning\")] \(.message // .output)\(if .file then \"\n    report: \(.file)\" else \"\" end)\"" "$out" >&2
  die "the dry run has unresolved warnings. Fix them (for a missing review, \
write the skeleton from 'swamp extension push $manifest --dry-run --json' to the \
report path with every verdict filled in) and run again. Never push with --yes."
fi
hash=$(jq -r .contentHash "$out")
echo "content hash: $hash"
if [ -n "$already_published" ]; then
  echo "note: $version is already published; bump version: in $manifest before the next publish"
fi
if [ -n "${DRY_RUN:-}" ]; then
  echo "dry run only; nothing was pushed"
  exit 0
fi

echo "==> swamp extension push"
# --json never prompts; the dry run above is the gate.
swamp extension push "$manifest" --json >"$out"
[ "$(jq -r .status "$out")" = pushed ] || { cat "$out" >&2; die "push did not succeed"; }
# The push output carries no contentHash today, so only compare one if it is
# there. The dry run's hash is what the review report was bound to.
pushed_hash=$(jq -r '.contentHash // empty' "$out")
[ -z "$pushed_hash" ] || [ "$pushed_hash" = "$hash" ] ||
  die "pushed content hash $pushed_hash differs from the dry run's $hash"
echo "published $(sed -n 's/^name: *"*\([^"]*\)"*.*/\1/p' "$manifest")@$version ($hash)"
