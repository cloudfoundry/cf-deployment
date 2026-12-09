#!/usr/bin/env bash
set -euo pipefail

# `start-bosh` and `start-docker` ship with the docker-cpi image. They have to
# be sourced so the docker daemon runs in this shell and is stopped on exit.

: "${OPS_FILES:?}"
: "${SYSTEM_DOMAIN:?}"
SMOKE_TESTS_INSTANCE="${SMOKE_TESTS_INSTANCE:-cc-worker/first}"
DEPLOYMENT_NAME="${DEPLOYMENT_NAME:-cf}"
ROUTER_IP="10.245.0.34"

root_dir="${PWD}"
cf_deployment_dir="${root_dir}/cf-deployment"

# --- 1. Director -------------------------------------------------------------
# shellcheck disable=SC1091
. start-bosh
# shellcheck disable=SC1091
source /tmp/local-bosh/director/bosh-env

function print_diagnostics() {
  set +e
  echo "--- bosh tasks ---"
  bosh tasks --recent=10
  echo "--- bosh instances ---"
  bosh -d "${DEPLOYMENT_NAME}" instances --ps
}
function on_exit() {
  local rc=$?
  if [[ ${rc} -ne 0 ]]; then
    print_diagnostics
  fi
  # Otherwise the Concourse task can hang on the still running docker daemon.
  service docker stop || true
  exit "${rc}"
}
trap on_exit EXIT

# --- 2. Cloud config ---------------------------------------------------------
# Replaces the minimal cloud config that start-bosh uploaded.
bosh -n update-cloud-config \
  "${cf_deployment_dir}/iaas-support/docker-cpi/cloud-config.yml" \
  -v network="${DOCKER_NETWORK_NAME}"

# --- 3. Stemcell -------------------------------------------------------------
# The Docker CPI uses the same stemcells as the Warden CPI.
stemcell_os="$(bosh int "${cf_deployment_dir}/cf-deployment.yml" --path /stemcells/alias=default/os)"
stemcell_version="$(bosh int "${cf_deployment_dir}/cf-deployment.yml" --path /stemcells/alias=default/version)"
stemcell_name="bosh-warden-boshlite-${stemcell_os}"
if [[ "${stemcell_os}" != "ubuntu-noble" ]]; then
  stemcell_name="${stemcell_name}-go_agent"
fi
bosh -n upload-stemcell "https://bosh.io/d/stemcells/${stemcell_name}?v=${stemcell_version}"

# --- 4. Deploy ---------------------------------------------------------------
ops_args=()
while IFS= read -r file; do
  [[ -z "${file// }" ]] && continue
  ops_args+=(-o "${cf_deployment_dir}/${file}")
done <<< "${OPS_FILES}"

while IFS= read -r file; do
  [[ -z "${file// }" ]] && continue
  ops_args+=(-o "${root_dir}/extra-ops-files/${file}")
done <<< "${EXTRA_OPS_FILES:-}"

# The Director has CredHub enabled, so ((variables)) are generated there.
bosh -n -d "${DEPLOYMENT_NAME}" deploy "${cf_deployment_dir}/cf-deployment.yml" \
  "${ops_args[@]}" \
  -v system_domain="${SYSTEM_DOMAIN}"

# --- 5. API health -----------------------------------------------------------
# Replaces runtime-ci's ensure-api-healthy: the router is only reachable from
# inside the Docker network, so resolve the API host to it explicitly.
for attempt in $(seq 1 30); do
  if curl --silent --fail --insecure \
      --resolve "api.${SYSTEM_DOMAIN}:443:${ROUTER_IP}" \
      "https://api.${SYSTEM_DOMAIN}/v3/info" > /dev/null; then
    echo "API is healthy"
    break
  fi
  if [[ "${attempt}" -eq 30 ]]; then
    echo "API did not become healthy" >&2
    exit 1
  fi
  sleep 10
done

# --- 6. Smoke tests ----------------------------------------------------------
bosh -d "${DEPLOYMENT_NAME}" run-errand smoke_tests --instance "${SMOKE_TESTS_INSTANCE}"
