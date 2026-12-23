# puddle-tooling

Shared checks, a publish script and reusable GitHub workflows for puddle repos.
Each puddle lives in its own repo ([ADR-004][adr]); this repo keeps the generic
parts identical across all of them. Repos use it by tagged release, never by
copying the code.

## What is in it

| Path | What it does |
|---|---|
| `contracts/check.ts` | Fails when a workflow reads `data.latest(...)` fields its extension does not write. Reads the repo's own `contracts.ts`. |
| `fingerprint/fingerprint.ts` | Hashes the inputs a `prepare` method saw and checks them again in `run`, so a gap between the two (a manual approval, say) cannot build output from stale input. |
| `guardrails/check.ts` | Fails when a workflow lacks the `maxReruns` (3 to 10) and `maxWallClock` (up to 24h) tags. |
| `scripts/publish.sh` | Tests, type-checks, quality-gates and dry-runs the extension, then pushes it. The quality gate needs no gate failure and every factor the CLI can score earned. Never uses `--yes`. |
| `scripts/install_swamp.sh` | Installs one pinned swamp release binary after checking its SHA-256. The publish workflow uses it instead of swamp's install script. |
| `puddle.mk` | Make targets that run the above from a git checkout of the tagged release, checked against a pinned commit. |
| `.github/workflows/` | Reusable `contracts-check`, `guardrails-check` and `publish` workflows. |

## Use it from a puddle repo

Copy `puddle.mk` into the repo and include it:

```make
include puddle.mk

test:
	$(DENO) test --allow-read extensions/models/
```

```sh
make contracts-check
make guardrails-check
make publish VISIBILITY=private DRY_RUN=1   # stop after the dry run
make publish VISIBILITY=private             # push
```

`VISIBILITY` must equal `visibility:` in the repo's `manifest.yaml`; a manifest
with no `visibility:` line is public. It is not
passed to swamp, because a `--visibility` flag changes the content hash and the
committed review report would no longer match.

A dry run of a version that is already in the registry passes with a note to
bump `version:`, so CI stays green on PRs that do not publish and on `main`
after a publish. A real push of that version stops and says to bump it. Any
other failed registry check stops both.

A dry-run warning blocks a publish. A repo that accepts one on purpose names its
`ruleId` in its Makefile, for example `ACCEPTED_WARNINGS = deno-command` for an
extension that reads the registry through the swamp CLI. Every other warning
still blocks, and an accepted one is not listed. In CI, set the `accepted-warnings`
input of the publish workflow to the same list: it runs the script directly,
not through `make`.

The quality gate needs every factor the CLI can score. A repo that cannot earn
one on purpose names its id the same way, for example
`ACCEPTED_FACTORS = repository-verified` for an extension whose repository is
on a host the registry does not verify (the `accepted-factors` input in CI).
Only the points of the named factors are excused; any other missing factor
still blocks.

The same checks run in CI by calling the reusable workflows:

```yaml
jobs:
  contracts:
    uses: puddle-works/puddle-tooling/.github/workflows/contracts-check.yml@ab7656544f26b568e00b2e505c1f009d569596bd
  guardrails:
    uses: puddle-works/puddle-tooling/.github/workflows/guardrails-check.yml@ab7656544f26b568e00b2e505c1f009d569596bd
  publish:
    uses: puddle-works/puddle-tooling/.github/workflows/publish.yml@ab7656544f26b568e00b2e505c1f009d569596bd
    with:
      visibility: private
      dry-run: true       # false pushes
      accepted-warnings: ""   # ruleIds accepted on purpose, e.g. deno-command
    secrets:
      SWAMP_API_KEY: ${{ secrets.SWAMP_API_KEY }}
      SWAMP_SIGNIN_TOKEN: ${{ secrets.SWAMP_SIGNIN_TOKEN }}
```

The publish workflow needs the `SWAMP_API_KEY` and `SWAMP_SIGNIN_TOKEN` secrets
even for a dry run, because every swamp command needs an account. Create them
for the collective with
`swamp auth token create --collective <collective> --scopes extensions:push`.
It prints both values once; store each as a repository secret.

Nothing downloaded is ever piped into a shell ([ADR 0001](docs/adr/0001-no-piped-remote-scripts.md)).
`make` fetches the `TOOLING_REF` tag with git into `TOOLING_CACHE` (default
`~/.cache/puddle-tooling`) and runs nothing unless the tag is `TOOLING_COMMIT`,
the commit `puddle.mk` pins, with no local changes. The reusable workflows check
out this repo at `tooling-ref` and run the scripts from that checkout. The
publish workflow installs swamp from the release named by its `swamp-version`
input and stops unless the binary matches `swamp-sha256`, taken from that
release's `checksums.txt`; the defaults are a release checked when the workflow
was last changed. Only the Publish step gets the secrets.

A workflow can't name the commit it is in, so the `tooling-ref` default and
`puddle.mk`'s `TOOLING_REF` name an earlier commit with the same scripts, and a
caller who leaves them out still gets every script the workflow runs.
`scripts/test_tooling_refs.sh` checks this, and fails if a default names a
commit or release that lacks one of those files.

Pin the workflow `@vX.Y.Z` (or a commit SHA) and, when you move to a newer release, change
`TOOLING_REF` and `TOOLING_COMMIT` in `puddle.mk` (or the `tooling-ref` input) with it. The two
defaults are the release they ship in.

## Contracts

A repo whose workflows read another model's data through `data.latest` adds a
`contracts.ts` that exports `CONTRACTS`, importing the types from this repo:

```ts
import type { Contracts } from "https://raw.githubusercontent.com/puddle-works/puddle-tooling/v0.2.3/contracts/check.ts";
import { model as thing } from "./extensions/models/thing.ts";

export const CONTRACTS: Contracts = {
  "thing-instance": { model: thing, data: { result: "result" } },
};
```

A repo with no `contracts.ts` has no contracts, so a workflow that reads
instance data fails the check until one is added.

## Fingerprint

An extension whose workflow has a `prepare` step and a later `run` step imports
the fingerprint helper by tagged URL. Swamp's bundler inlines it when it
bundles the extension, so the published package has no network import.

```ts
import { assertFresh, fingerprint } from "https://raw.githubusercontent.com/puddle-works/puddle-tooling/v0.2.3/fingerprint/fingerprint.ts";

// prepare: store the hash of what it read
const stored = await fingerprint(note, settings.outputFolder);
// run: read it again and stop if it changed
assertFresh(stored, await fingerprint(note, settings.outputFolder), "The daily note");
```

## Develop

```sh
deno fmt --check contracts guardrails fingerprint
deno test --allow-read --allow-write contracts guardrails fingerprint
sh scripts/test_publish.sh
sh scripts/test_install_swamp.sh
sh scripts/test_tooling_refs.sh
```

[adr]: https://github.com/puddle-works/puddleworks-apps/blob/main/docs/adr/ADR-004-one-repo-per-puddle.md
