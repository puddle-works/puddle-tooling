# 2. Repos may accept named quality factors as unearned

## Status

Accepted, 23 December 2026.

## Context

`scripts/publish.sh` refuses to publish unless every quality factor the swamp
CLI can score is earned. The `repository-verified` factor is only earned for a
`repository:` on github.com, gitlab.com, codeberg.org or bitbucket.org. Mark
decided that `@puddleworks/obs` keeps its Amp address
(`https://ampcode.com/@puddleworks/obs`) as its only repository and accepts a
score of 14 of 16 (decision Y107b). The gate could not publish it.

## Decision

Add `ACCEPTED_FACTORS`, a space-separated list of factor ids a repo accepts as
unearned, passed like `ACCEPTED_WARNINGS`: from the repo's Makefile through
`puddle.mk`, or the `accepted-factors` input of the publish workflow. The gate
excuses only the points the named factors lack, and any other missing or
partial factor still blocks. It is empty by default.

## Consequences

- Every repo that does not set it is gated exactly as before.
- A repo that sets it states the accepted shortfall in its own Makefile, where
  it is reviewed with the code.
- Any factor not named still blocks and is listed, as before.
