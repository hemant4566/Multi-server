#!/bin/bash
set -euo pipefail
umask 077
SECRETS=/run/secrets
PLATFORM=/opt/wls-platform
D=/u01/oracle/user_projects/domains/${DOMAIN_NAME}
export D
load_app_env() {
  local line key value
  while IFS= read -r line || [[ -n "$line" ]]; do
    line=${line%$'\r'}
    [[ -z "$line" || "$line" == \#* ]] && continue
    [[ "$line" == *=* ]] || { echo 'Invalid app.env entry'; return 1; }
    key=${line%%=*}; value=${line#*=}
    [[ "$key" =~ ^APP_[A-Za-z0-9_]+$ ]] || { echo 'app.env permits APP_ variables only'; return 1; }
    export "$key=$value"
  done < "$SECRETS/app_env"
}
prepare_boot() {
  load_app_env
  install -m 600 "$SECRETS/wls_admin" /run/wls/boot.properties
  export JAVA_OPTIONS="${JAVA_OPTIONS:-} -Dweblogic.system.BootIdentityFile=/run/wls/boot.properties"
}
prepare_curl() {
  local u p
  u=$(sed -n 's/^username=//p' "$SECRETS/wls_admin" | tr -d '\r')
  p=$(sed -n 's/^password=//p' "$SECRETS/wls_admin" | tr -d '\r')
  u=${u//\\/\\\\}; u=${u//\"/\\\"}
  p=${p//\\/\\\\}; p=${p//\"/\\\"}
  printf 'user = "%s:%s"\n' "$u" "$p" > /run/wls/curl.cfg
  chmod 600 /run/wls/curl.cfg
}
https() { curl --silent --show-error --connect-timeout 5 --max-time 30 --cacert "$SECRETS/ca.pem" "$@"; }
