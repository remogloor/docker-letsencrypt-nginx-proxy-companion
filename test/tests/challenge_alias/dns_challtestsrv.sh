#!/usr/bin/env sh

# acme.sh DNS API hook for the test suite: publishes the DNS-01 TXT records
# on pebble-challtestsrv through its management API.
# It refuses any record outside the alias zone, so a challenge that does not
# use the DNS alias fails instead of passing silently.

CHALLTESTSRV_URL="http://10.30.50.3:8055"
CHALLTESTSRV_ALIAS_ZONE="acme-alias.wtf"

dns_challtestsrv_add() {
  fulldomain="${1}"
  txtvalue="${2}"
  case "${fulldomain}" in
    *."${CHALLTESTSRV_ALIAS_ZONE}") ;;
    *)
      _err "challtestsrv hook: ${fulldomain} is not in the alias zone ${CHALLTESTSRV_ALIAS_ZONE}"
      return 1
      ;;
  esac
  _info "challtestsrv hook: adding TXT record ${fulldomain}"
  curl --silent --show-error --fail \
    --data "{\"host\":\"${fulldomain}.\",\"value\":\"${txtvalue}\"}" \
    "${CHALLTESTSRV_URL}/set-txt"
}

dns_challtestsrv_rm() {
  fulldomain="${1}"
  _info "challtestsrv hook: removing TXT record ${fulldomain}"
  curl --silent --show-error --fail \
    --data "{\"host\":\"${fulldomain}.\"}" \
    "${CHALLTESTSRV_URL}/clear-txt"
}
