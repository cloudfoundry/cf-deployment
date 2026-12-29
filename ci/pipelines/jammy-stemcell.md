# jammy-stemcell

FIPS validation pipeline ensuring `cflinuxfs4` keeps working on the Ubuntu
**Jammy FIPS** stemcell. It deploys CF on the Jammy FIPS stemcell (consumed from
the private `bosh-core-stemcells-fips` bucket) and runs smoke tests + CATS.

The default stack is explicitly pinned to `cflinuxfs4` via
[`set-cflinuxfs4-default-stack.yml`](../../operations/set-cflinuxfs4-default-stack.yml),
and the stemcell is pinned to Jammy via
[`use-jammy-stemcell.yml`](../../operations/use-jammy-stemcell.yml), so the
pipeline stays meaningful after the base `cf-deployment.yml` default migrated to
Noble / `cflinuxfs5`.

> Previously this pipeline validated the regular (non-FIPS) Jammy stemcell. FIPS
> Jammy validation was moved here (from the `snape` env) so that `snape` can be
> repurposed for **Noble FIPS** validation without needing a new bbl environment.

## Stemcell source

Unlike public stemcells, the Jammy FIPS stemcell lives in the private
`bosh-core-stemcells-fips` GCS bucket and cannot be uploaded from a public URL.
The `deploy-cf` job therefore downloads the tarball via the `jammy-fips-stemcell`
resource and uploads it directly with a custom `upload-jammy-fips-stemcell` task
(`SKIP_STEMCELL_UPLOAD: true` on the deploy), rather than the standard
`bosh-upload-stemcell` task.

## Triggers

The pipeline is triggered **only** by the `daily` time resource (24h interval) —
the `jammy-fips-stemcell` and `cf-deployment` resources are plain inputs, not
triggers. Each daily run picks up whatever is **latest** at that moment: the
newest Jammy FIPS stemcell in the bucket and the current `release-candidate` of
`cf-deployment`. The version is pinned across the run (via `passed:` from
`stable-acquire-pool`), so deploy → smoke → CATS all use the same stemcell.

**Why daily rather than on every stemcell publish / commit:** a full CF deploy +
CATS run is expensive (a dedicated bbl environment held for the duration, ~hours
of compute). Validating on a daily timer gives regular coverage of the latest
FIPS stemcell at a predictable, bounded cost, instead of kicking off a full,
costly run on every new stemcell or `release-candidate` change. The trade-off is
latency, not correctness: a freshly published stemcell is still always tested —
just on the next daily tick (up to ~24h later) rather than immediately.

> If prompt validation ever becomes more important than cost, adding
> `trigger: true` to the `jammy-fips-stemcell` get in `stable-acquire-pool` would
> fire a run as soon as a new stemcell is published.

## Cleanup

If the pipeline succeeds, then it will clean up the CF BOSH deployment after itself.

## Pipeline Management

This pipeline is managed directly by the `ci/pipelines/jammy-stemcell.yml` file and the `ci/configure` script. To update the pipeline, run `ci/configure jammy-stemcell`.