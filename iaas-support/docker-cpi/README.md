# Deploying Cloud Foundry against a Docker CPI Director

The [Docker CPI](https://github.com/cloudfoundry/bosh-docker-cpi-release) runs
BOSH VMs as Docker containers. It is the successor of the deprecated Warden CPI
(BOSH Lite). It is what the `docker-cpi-deploy-and-smoke-tests` job in
`ci/pipelines/docker-cpi-test.yml` uses to validate cf-deployment.

## Quick start

**Note:** this does not work (yet) on macOS with Docker Desktop on Apple Silicon.
The Director's container starts, but systemd inside the (x86_64, emulated)
stemcell container fails to start its services, so the BOSH agent never comes
up. Use a Linux x86_64 host instead. Also mount a volume at `/scratch` so the
inner Docker daemon does not run overlayfs on top of the container's overlayfs:
`docker run --privileged -v bosh-docker-scratch:/scratch ...`.

Start a privileged container from `ghcr.io/cloudfoundry/bosh/docker-cpi` with a
checkout of cf-deployment. See the
[image's README](https://github.com/cloudfoundry/bosh/blob/main/ci/dockerfiles/docker-cpi/README.md).
Then:

```bash
. start-bosh
source /tmp/local-bosh/director/bosh-env

bosh -n update-cloud-config cf-deployment/iaas-support/docker-cpi/cloud-config.yml \
  -v network="${DOCKER_NETWORK_NAME}"

# bosh-dns on the VMs; cf-deployment relies on it for *.service.cf.internal names.
bosh -n update-runtime-config --name=dns /usr/local/bosh-deployment/runtime-configs/dns.yml

# The Docker CPI uses the same stemcells as the Warden CPI.
bosh -n upload-stemcell \
  "https://bosh.io/d/stemcells/bosh-warden-boshlite-ubuntu-noble?v=${STEMCELL_VERSION}"

bosh -n -d cf deploy cf-deployment/cf-deployment.yml \
  -o cf-deployment/operations/scale-to-one-az.yml \
  -o cf-deployment/operations/docker-cpi.yml \
  -v system_domain=10.245.0.34.sslip.io
```

`operations/docker-cpi.yml` replaces `operations/bosh-lite.yml`.
The router gets the static IP `10.245.0.34`, so any wildcard DNS name that
resolves to it, like `10.245.0.34.sslip.io`, can be used as the system domain.

## Logging on to the Director of a running CI job

The Director only exists inside the task container of the
`docker-cpi-deploy-and-smoke-tests` job in `ci/pipelines/docker-cpi-test.yml`,
and is gone when the task ends. While it runs:

1. Hijack the task container:

   ```bash
   fly -t ard hijack -j docker-cpi-test/docker-cpi-deploy-and-smoke-tests \
     -s deploy-cf-and-run-smoke-tests bash
   ```

2. Source the environment file that `start-bosh` wrote:

   ```bash
   source /tmp/local-bosh/director/bosh-env
   bosh env
   bosh -d cf instances --ps
   ```

`bosh-env` sets the `BOSH_*` and `CREDHUB_*` variables and the Docker variables
for the inner daemon (`docker ps` lists the VMs). If `bosh` doesn't know the
`docker-director` alias, run `export BOSH_ENVIRONMENT=10.245.0.3`.

The VMs sit on a private Docker network, so the CF API
(`https://api.10.245.0.34.sslip.io`) is reachable from this shell only. The admin
password is in CredHub: `credhub get -n /docker/cf/cf_admin_password -q`.
