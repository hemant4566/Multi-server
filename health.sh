#!/bin/bash
set -euo pipefail
if [[ "$WLS_ROLE" == admin ]]; then
  h=$ADMIN_HOST; p=$ADMIN_PORT
else
  h=$SERVER_HOST; p=$MS_ADMIN_PORT
fi
exec curl --fail --silent --show-error --connect-timeout 3 --max-time 8 \
  --cacert /run/secrets/ca.pem "https://$h:$p/weblogic/ready" -o /dev/null
