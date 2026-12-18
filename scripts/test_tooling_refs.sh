#!/bin/sh
# Checks that a caller who leaves out tooling-ref (or TOOLING_REF) gets
# puddle-tooling source that has every file the workflow or puddle.mk runs.
# The default can't name the commit it is in, so it names an earlier one; this
# catches a default left at a release that lacks a script added since, such as
# scripts/install_swamp.sh. It also checks that puddle.mk's TOOLING_REF is its
# TOOLING_COMMIT. A ref missing from this clone is fetched from origin.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 1
fail=0

# commit_of <ref>: the commit a ref names, fetched from origin if need be.
commit_of() {
  git rev-parse -q --verify "$1^{commit}" 2>/dev/null && return
  git fetch -q --depth 1 origin "$1" 2>/dev/null &&
    git rev-parse -q --verify "FETCH_HEAD^{commit}"
}

# has <label> <ref> <files...>
has() {
  label=$1 ref=$2; shift 2
  if ! commit=$(commit_of "$ref"); then
    echo "FAIL: $label: default $ref does not resolve"; fail=1; return
  fi
  for f in "$@"; do
    if git cat-file -e "$commit:$f" 2>/dev/null; then
      echo "ok  $label: default $ref has $f"
    else
      echo "FAIL: $label: default $ref has no $f"; fail=1
    fi
  done
}

for wf in .github/workflows/*.yml; do
  ref=$(awk '/^      tooling-ref:/ { f = 1 } f && /^        default:/ { print $2; exit }' "$wf")
  [ -n "$ref" ] || continue
  files=$(grep -E '^ *(run:|sh |deno )' "$wf" |
    grep -oE '(\.\./)?tooling/[A-Za-z0-9_./-]+' | sed 's#^\.\./##; s#^tooling/##' | sort -u)
  # shellcheck disable=SC2086 # one path per word
  has "$wf" "$ref" $files
done

mk_ref=$(sed -n 's/^TOOLING_REF ?= *//p' puddle.mk)
mk_commit=$(sed -n 's/^TOOLING_COMMIT ?= *//p' puddle.mk)
mk_files=$(grep -oE '\$\(tooling_src\)/[A-Za-z0-9_./-]+' puddle.mk | sed 's#^\$(tooling_src)/##' | sort -u)
# shellcheck disable=SC2086 # one path per word
has puddle.mk "$mk_ref" $mk_files
if [ "$(commit_of "$mk_ref")" = "$mk_commit" ]; then
  echo "ok  puddle.mk: TOOLING_REF $mk_ref is TOOLING_COMMIT"
else
  echo "FAIL: puddle.mk: TOOLING_REF $mk_ref is not TOOLING_COMMIT $mk_commit"; fail=1
fi
exit "$fail"
