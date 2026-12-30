#!/bin/bash

## Test the acme.sh --challenge-alias parameters (DNS alias mode) built by update_cert,
## with acme.sh replaced by a stub that records its arguments.

image="${1:?}"

docker run --rm --entrypoint /bin/bash "${image}" -c '
source /app/letsencrypt_service.sh --source-only

mkdir -p /etc/acme.sh/default/ca/acme-v02.api.letsencrypt.org/directory
echo "{}" > /etc/acme.sh/default/ca/acme-v02.api.letsencrypt.org/directory/account.json

# acme.sh stub: print the --domain / --challenge-alias pairs of --issue, then fail
# so that update_cert stops before touching certificates or nginx.
function acme.sh {
  [[ "$1" == "--issue" ]] || return 0
  shift
  local -a out=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --domain|--challenge-alias) out+=("$1 $2"); shift 2 ;;
      *) shift ;;
    esac
  done
  echo "${out[*]}"
  return 1
}

declare -A DEFAULT_ACMESH_DNS_API_CONFIG=(["DNS_API"]="dns_cf")

function check {
  local name="$1" expected="$2" got
  got="$(update_cert "${name}" 2>/dev/null | grep -e "^--domain" || true)"
  if [[ "${got}" != "${expected}" ]]; then
    echo "${name}: expected \"${expected}\" got \"${got}\""
  fi
}

# 1. DNS-01 without alias settings: no --challenge-alias (unchanged behaviour)
ACME_noalias_HOST=("a.example.com" "b.example.com")
ACME_noalias_CHALLENGE="DNS-01"
check noalias "--domain a.example.com --domain b.example.com"

# 2. explicit alias, same value for every domain, trailing dot stripped
ACME_explicit_HOST=("a.example.com" "b.example.org")
ACME_explicit_CHALLENGE="DNS-01"
ACME_explicit_CHALLENGE_ALIAS="validation.alias.tld."
check explicit "--domain a.example.com --challenge-alias validation.alias.tld --domain b.example.org --challenge-alias validation.alias.tld"

# 3. alias zone, derived per domain (<first label>.<zone>), wildcard and apex
ACME_zone_HOST=("app.example.com" "*.example.org" "example.net")
ACME_zone_CHALLENGE="DNS-01"
ACME_zone_CHALLENGE_ALIAS_ZONE="alias.tld"
check zone "--domain app.example.com --challenge-alias app.alias.tld --domain *.example.org --challenge-alias example.alias.tld --domain example.net --challenge-alias example.alias.tld"

# 4. explicit alias wins over the zone
ACME_both_HOST=("app.example.com")
ACME_both_CHALLENGE="DNS-01"
ACME_both_CHALLENGE_ALIAS="fixed.alias.tld"
ACME_both_CHALLENGE_ALIAS_ZONE="alias.tld"
check both "--domain app.example.com --challenge-alias fixed.alias.tld"

# 5. global zone (acme-companion container env) as fallback, per container zone wins
ACME_CHALLENGE_ALIAS_ZONE="global.tld"
ACME_global_HOST=("app.example.com")
ACME_global_CHALLENGE="DNS-01"
check global "--domain app.example.com --challenge-alias app.global.tld"
ACME_override_HOST=("app.example.com")
ACME_override_CHALLENGE="DNS-01"
ACME_override_CHALLENGE_ALIAS_ZONE="local.tld"
check override "--domain app.example.com --challenge-alias app.local.tld"

# 6. a domain without a derivable alias keeps the positions aligned with "no"
ACME_single_HOST=("app.example.com" "localhost")
ACME_single_CHALLENGE="DNS-01"
check single "--domain app.example.com --challenge-alias app.global.tld --domain localhost --challenge-alias no"

# 7. HTTP-01: alias settings are ignored
ACME_http_HOST=("app.example.com")
ACME_http_CHALLENGE="HTTP-01"
ACME_http_CHALLENGE_ALIAS="fixed.alias.tld"
check http "--domain app.example.com"
'
