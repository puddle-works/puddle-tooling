# 0001: Run no downloaded script through a shell

## Status

Accepted, 18 December 2026. Approved as a narrow repair by Mark (portfolio
thread, answer "A" at 07:52 UTC).

## Context

Every puddle repo's CI calls this repo's publish workflow, and every puddle
repo's `make publish` uses `puddle.mk`. Up to v0.2.3 both piped downloaded
scripts straight into `sh`:

- the publish workflow ran `curl https://swamp-club.com/install.sh | sh`, then
  `curl .../scripts/publish.sh | sh` in the step that holds `SWAMP_API_KEY` and
  `SWAMP_SIGNIN_TOKEN`;
- `puddle.mk` piped the publish script into `sh` the same way;
- the contracts and guardrails workflows ran their checks from raw URLs.

Nothing checked what was downloaded before it ran, and Mark's rules forbid
piping remote content into a shell. This blocked creating any new puddle repo
from the template.

## Decision

- swamp is installed by `scripts/install_swamp.sh` from one named release
  binary, and only after its SHA-256 matches a pinned value. No installer
  script is fetched.
- The reusable workflows check out this repo at `tooling-ref` with
  `actions/checkout` and run its scripts from that checkout.
- `puddle.mk` fetches the `TOOLING_REF` tag with git and runs nothing unless
  the checkout is exactly `TOOLING_COMMIT` with no local changes.
- Only the Publish step receives the swamp secrets.

## Consequences

- Moving swamp to a newer release means changing `swamp-version` and
  `swamp-sha256` together, from that release's `checksums.txt`.
- Moving to a newer puddle-tooling release means changing `TOOLING_REF` and
  `TOOLING_COMMIT` together. A moved tag stops `make` instead of running
  unknown code.
- A tag passed as `tooling-ref` to the workflows is still trusted as named; a
  commit SHA pins it exactly.
- The `tooling-ref` default and `puddle.mk`'s `TOOLING_REF` can't name the
  commit they are in, so they name an earlier commit whose scripts match. Left
  at v0.2.3, the publish workflow ran `scripts/install_swamp.sh`, which that
  release doesn't have. `scripts/test_tooling_refs.sh` fails on any default
  that lacks a file its workflow or `puddle.mk` runs; a change to a script means
  moving the defaults in a later commit.
- The installer supports Linux x86_64 only, which is what CI runs on.
