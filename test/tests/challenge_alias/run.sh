#!/bin/bash

## Test DNS-01 certificates in DNS alias mode (acme.sh --challenge-alias).
## _acme-challenge.<domain> is a CNAME (on pebble-challtestsrv) to a record in
## the alias zones acme-alias.wtf / acme-alias2.wtf, and the test DNS API hook
## only accepts records inside those zones.

if [[ -z ${GITHUB_ACTIONS} ]]; then
  le_container_name="$(basename "${0%/*}")_$(date "+%Y-%m-%d_%H.%M.%S")"
else
  le_container_name="$(basename "${0%/*}")"
fi
test_dir="${GITHUB_WORKSPACE}/test/tests/challenge_alias"
challtestsrv='http://pebble-challtestsrv:8055'
alias_zone='acme-alias.wtf'
alias_zone2='acme-alias2.wtf'

# Create the ${domains} array from comma separated domains in TEST_DOMAINS.
IFS=',' read -r -a domains <<< "${TEST_DOMAINS}"

# CNAME targets: le1 and le2 use aliases derived from a two entry ACME_CHALLENGE_ALIAS_ZONE
# list (a different alias zone for each name), le3 uses the explicit ACME_CHALLENGE_ALIAS.
declare -A cname_targets=(
  ["${domains[0]}"]="${domains[0]%%.*}.${alias_zone}"
  ["${domains[1]}"]="${domains[1]%%.*}.${alias_zone2}"
  ["${domains[2]}"]="explicit.${alias_zone}"
)

for domain in "${domains[@]:0:3}"; do
  curl --silent --show-error --fail \
    --data "{\"host\":\"_acme-challenge.${domain}.\",\"target\":\"_acme-challenge.${cname_targets[${domain}]}.\"}" \
    "${challtestsrv}/set-cname" > /dev/null \
    || echo "Could not set the _acme-challenge.${domain} CNAME on challtestsrv."
done

run_le_container "${1:?}" "${le_container_name}" \
  --cli-args "--volume ${test_dir}/dns_challtestsrv.sh:/app/dnsapi/dns_challtestsrv.sh:ro" \
  --cli-args "--env ACMESH_DNS_API_CONFIG={\"DNS_API\":\"dns_challtestsrv\",\"DNS_SLEEP\":1}"

# Cleanup function with EXIT trap
function cleanup {
  # Remove any remaining Nginx container(s) silently.
  docker rm --force "${domains[0]}" "${domains[2]}" &> /dev/null
  for domain in "${domains[@]:0:3}"; do
    curl --silent --data "{\"host\":\"_acme-challenge.${domain}.\"}" "${challtestsrv}/clear-cname" > /dev/null
  done
  # Cleanup the files created by this run of the test to avoid foiling following test(s).
  docker exec "${le_container_name}" cleanup_test_artifacts
  # Stop the LE container
  docker stop "${le_container_name}" > /dev/null
}
trap cleanup EXIT

# SAN certificate for le1 + le2, one alias zone per name (index-correlated with ACME_HOST).
run_nginx_container --hosts "${domains[0]},${domains[1]}" --name "${domains[0]}" \
  --cli-args "--env ACME_CHALLENGE=DNS-01" \
  --cli-args "--env ACME_CHALLENGE_ALIAS_ZONE=${alias_zone},${alias_zone2}"
# Single certificate for le3 with an explicit alias.
run_nginx_container --hosts "${domains[2]}" \
  --cli-args "--env ACME_CHALLENGE=DNS-01" \
  --cli-args "--env ACME_CHALLENGE_ALIAS=explicit.${alias_zone}"

declare -A expected_targets=(
  ["${domains[0]}"]="./${domains[0]}/fullchain.pem"
  ["${domains[1]}"]="./${domains[0]}/fullchain.pem"
  ["${domains[2]}"]="./${domains[2]}/fullchain.pem"
)

for domain in "${domains[@]:0:3}"; do
  if wait_for_symlink "${domain}" "${le_container_name}" "${expected_targets[${domain}]}"; then
    cert_dir="$(basename "$(dirname "${expected_targets[${domain}]}")")"
    created_cert="$(docker exec "${le_container_name}" \
      openssl x509 -in "/etc/nginx/certs/${cert_dir}/cert.pem" -text -noout)"
    if ! grep -q "${domain}" <<< "${created_cert}"; then
      echo "Domain ${domain} isn't on certificate."
    elif [[ "${DRY_RUN:-}" == 1 ]]; then
      echo "Domain ${domain} is on certificate."
    fi
  fi
done

le_logs="$(docker logs "${le_container_name}" 2>&1)"
for domain in "${domains[@]:0:3}"; do
  if ! grep -q -- "--domain ${domain} --challenge-alias ${cname_targets[${domain}]}" <<< "${le_logs}"; then
    echo "acme.sh was not called with --challenge-alias ${cname_targets[${domain}]} for ${domain}."
  elif [[ "${DRY_RUN:-}" == 1 ]]; then
    echo "acme.sh was called with --challenge-alias ${cname_targets[${domain}]} for ${domain}."
  fi
done

docker stop "${domains[0]}" "${domains[2]}" > /dev/null
